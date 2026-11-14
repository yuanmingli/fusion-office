#!/usr/bin/python3
"""Fusion Office bridge. Requests (including credentials) arrive on stdin only."""
import ipaddress
import getpass
import json
import os
from pathlib import Path
import re
import socket
import subprocess
import sys
import tempfile
import uuid

VMRUN = '/Applications/VMware Fusion.app/Contents/Library/vmrun'
PREFS = Path('/Library/Preferences/VMware Fusion')
SHARE = 'FusionMacHome'


class BridgeError(Exception):
    pass


def read_pairs(path, vmx=False):
    pairs = {}
    for line in Path(path).read_text().splitlines():
        if vmx:
            m = re.match(r'^\s*([^#\s=]+)\s*=\s*"([^"]*)"\s*$', line)
        else:
            m = re.match(r'^\s*([^#\s=]+)\s*=\s*([^#]+?)\s*$', line)
        if m:
            pairs[m[1]] = m[2]
    return pairs


def host_address(vmx_path, prefs=PREFS):
    vm = read_pairs(vmx_path, vmx=True)
    indexes = sorted({k.split('.')[0] for k in vm if re.match(r'ethernet\d+\.present$', k)})
    for index in indexes:
        if vm.get(index + '.present', '').lower() != 'true':
            continue
        kind = vm.get(index + '.connectionType')
        network = 'vmnet8' if kind == 'nat' else vm.get(index + '.vnet', '')
        if kind not in ('nat', 'custom') or not re.fullmatch(r'vmnet\d+', network):
            continue
        nat = prefs / network / 'nat.conf'
        if not nat.exists():
            continue
        address = read_pairs(nat).get('hostIp')
        if address:
            ip = ipaddress.ip_address(address)
            if ip.version == 4 and ip.is_private and not ip.is_loopback and not ip.is_unspecified:
                return str(ip)
    raise BridgeError('没有找到 Fusion NAT 网络的宿主机地址。请将虚拟机网卡设为“与我的 Mac 共享”（NAT）。')


def windows_path(file_path, home, host):
    # Resolve symlinks on both sides: paths that escape the shared home are rejected.
    root = Path(home).resolve(strict=True)
    path = Path(file_path).resolve(strict=True)
    try:
        relative = path.relative_to(root)
    except ValueError:
        raise BridgeError('文件实际位于个人文件夹之外，当前共享无法访问它。')
    if not path.is_file():
        raise BridgeError('请选择实际的 Word 或 Excel 文件。')
    for part in relative.parts:
        if any(ord(c) < 32 or c in '<>:"\\|?*' for c in part) or part.endswith((' ', '.')):
            raise BridgeError('文件路径含有 Windows 不支持的字符或结尾，请先重命名对应文件或文件夹。')
    return '\\\\' + host + '\\' + SHARE + '\\' + '\\'.join(relative.parts)


def share_exists(home):
    result = subprocess.run(['/usr/sbin/sharing', '-l', '-f', 'json'], capture_output=True, text=True)
    if result.returncode:
        raise BridgeError('无法读取 Mac 文件共享配置：' + result.stderr.strip())
    data = json.loads(result.stdout)
    records = data.values() if isinstance(data, dict) else data
    for record in records:
        if not isinstance(record, dict):
            continue
        smb = record.get('smb', {})
        name = record.get('smb_name', smb.get('name'))
        if name == SHARE:
            if Path(record.get('path', '')).resolve() != Path(home).resolve():
                raise BridgeError('名称 FusionMacHome 已用于另一个共享目录，请在文件共享设置中核对。')
            shared = record.get('smb_shared', smb.get('shared', 0))
            guest = record.get('smb_guest_access', smb.get('guest access', smb.get('guest_access', 0)))
            return bool(int(shared)) and not bool(int(guest))
    return False


class Guest:
    def __init__(self, request):
        if not isinstance(request.get('guestPassword'), str) or not request['guestPassword']:
            raise BridgeError('没有读取到 Windows 账户密码，因此尚未向 Fusion 发起账户认证。请在本机窗口重新输入账户密码，并允许本应用访问自己的钥匙串记录。')
        self.request = request
        self.vmx = request['vmPath']
        self.secrets = [request.get(k, '') for k in ('vmPassword', 'guestPassword', 'macPassword')]

    def clean(self, value):
        for secret in sorted(filter(None, self.secrets), key=len, reverse=True):
            value = value.replace(secret, '••••••')
        return value[:5000]

    def call(self, command, *args, guest=True, timeout=90, check=True):
        auth = ['-T', 'fusion']
        if self.request.get('vmPassword'):
            auth += ['-vp', self.request['vmPassword']]
        if guest:
            auth += ['-gu', self.request['guestUser'], '-gp', self.request['guestPassword']]
        try:
            result = subprocess.run([VMRUN, *auth, command, self.vmx, *args],
                                    capture_output=True, text=True, timeout=timeout)
        except subprocess.TimeoutExpired:
            raise BridgeError('等待 Fusion 接口超时。请确认 Windows 已启动、已登录，VMware Tools 正在运行。')
        if check and result.returncode:
            detail = self.clean((result.stdout + '\n' + result.stderr).strip())
            if 'Invalid user name or password for the guest OS' in detail:
                raise BridgeError('Windows 账户认证未通过。当前账号：' + self.request.get('guestUser', '')
                                  + '\n\n请使用当前 Windows 账户的真实密码，不能填写 PIN、Mac 密码或虚拟机加密密码。'
                                  + '\n若平时使用 PIN，请先确认 Windows 能用“登录选项 → 密码”登录，再重新验证。'
                                  + '\n若使用 Microsoft 账户，可能需要 MicrosoftAccount\\邮箱地址 形式的用户名。'
                                  + '\n此错误发生在 Windows 账户认证阶段，共享读写尚未验证。')
            raise BridgeError('Fusion 接口返回错误：\n' + detail)
        return result.stdout.strip()

    def ensure_running(self):
        result = subprocess.run([VMRUN, 'list'], capture_output=True, text=True)
        paths = result.stdout.splitlines()[1:]
        if self.vmx not in paths:
            self.call('start', 'gui', guest=False, timeout=90)
        import time
        deadline = time.monotonic() + 90
        while True:
            state = self.call('checkToolsState', guest=False, timeout=15)
            if state.lower().strip() == 'running':
                break
            if time.monotonic() >= deadline:
                raise BridgeError('Windows 尚未就绪。请登录 Windows，等待 VMware Tools 启动后，再次打开文档。')
            time.sleep(2)

    def run(self, payload):
        self.ensure_running()
        remote = []
        try:
            # vmrun selects a temporary directory belonging to the authenticated Windows user.
            for _ in range(3):
                name = self.call('CreateTempfileInGuest')
                if not re.match(r'^[A-Za-z]:\\', name) or '\n' in name or '\r' in name:
                    raise BridgeError('Fusion 没有返回有效的 Windows 临时文件路径。')
                remote.append(name)
            with tempfile.TemporaryDirectory(prefix='fusion-office-') as tmp:
                local_request = Path(tmp) / 'request.json'
                local_response = Path(tmp) / 'response.json'
                fd = os.open(local_request, os.O_CREAT | os.O_WRONLY | os.O_EXCL, 0o600)
                with os.fdopen(fd, 'w') as f:
                    json.dump(payload, f, ensure_ascii=False)
                # A .tmp script is loaded with ScriptBlock.Create, not treated as an executable.
                self.call('CopyFileFromHostToGuest', str(Path(__file__).with_name('guest.ps1')), remote[0])
                self.call('CopyFileFromHostToGuest', str(local_request), remote[1])
                ps = ("& ([ScriptBlock]::Create([IO.File]::ReadAllText('" + remote[0].replace("'", "''") + "'))) "
                      "-RequestFile '" + remote[1].replace("'", "''") + "' -ResponseFile '" + remote[2].replace("'", "''") + "'")
                import base64
                encoded = base64.b64encode(ps.encode('utf-16le')).decode('ascii')
                self.call('runProgramInGuest', '-interactive',
                          'C:\\Windows\\System32\\WindowsPowerShell\\v1.0\\powershell.exe',
                          '-NoLogo', '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass',
                          '-EncodedCommand', encoded, timeout=100)
                self.call('CopyFileFromGuestToHost', remote[2], str(local_response))
                try:
                    result = json.loads(local_response.read_text(encoding='utf-8-sig'))
                except (ValueError, UnicodeError):
                    raise BridgeError('没有收到 Windows 执行结果。请确认当前 Windows 用户已经登录桌面。')
                if not result.get('ok'):
                    raise BridgeError(self.clean(result.get('error', 'Windows 未能打开文件。')))
                return result
        finally:
            for name in reversed(remote):
                try:
                    self.call('deleteFileInGuest', name, check=False, timeout=10)
                except Exception:
                    pass


def main(request):
    home = str(Path.home())
    if request.get('action') == 'preflight':
        return {'ok': True, 'shareReady': share_exists(home), 'host': host_address(request['vmPath']), 'home': home}
    if not share_exists(home):
        raise BridgeError('尚未创建个人文件夹共享 FusionMacHome，或该共享仍允许访客访问。请重新运行设置。')
    host = host_address(request['vmPath'])
    try:
        with socket.create_connection((host, 445), timeout=4):
            pass
    except OSError:
        raise BridgeError('Mac 文件共享服务尚未开启。请在系统设置 → 通用 → 共享中开启“文件共享”。')
    payload = {'action': request['action'], 'host': host, 'share': SHARE,
               'macUser': getpass.getuser(), 'macPassword': request['macPassword']}
    if request['action'] == 'verify':
        token = uuid.uuid4().hex
        folder = Path(home) / 'Public'
        marker = folder / ('.fusion-office-test-' + token + '.txt')
        marker.write_text(token, encoding='utf-8')
        try:
            payload.update(path=windows_path(marker, home, host), token=token)
            result = Guest(request).run(payload)
            if marker.read_text(encoding='utf-8-sig') != token + ':windows-write-ok':
                raise BridgeError('Windows 可以读文件，但写回 Mac 的验证没有通过。')
            result['host'] = host
            return result
        finally:
            marker.unlink(missing_ok=True)
    paths = request.get('files', [])
    if not paths:
        raise BridgeError('没有收到需要打开的文件。')
    catalog = json.loads(Path(__file__).with_name('office-formats.json').read_text())
    formats = {extension: kind for kind, spec in catalog.items() for extension in spec['extensions']}
    files = []
    for path in paths:
        ext = Path(path).suffix.lower().lstrip('.')
        if ext not in formats:
            raise BridgeError('当前入口只处理 Word、Excel 和 PowerPoint 文档。')
        files.append({'path': windows_path(path, home, host), 'kind': formats[ext]})
    payload['files'] = files
    return Guest(request).run(payload)


if __name__ == '__main__':
    request = {}
    try:
        request = json.load(sys.stdin)
        print(json.dumps(main(request), ensure_ascii=False))
    except Exception as exc:
        message = str(exc)
        for key in ('vmPassword', 'guestPassword', 'macPassword'):
            secret = request.get(key, '')
            if secret:
                message = message.replace(secret, '••••••')
        print(json.dumps({'ok': False, 'error': message[:6000]}, ensure_ascii=False))
        sys.exit(1)
