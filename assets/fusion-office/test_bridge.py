import importlib.util
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location('bridge', Path(__file__).with_name('bridge.py'))
b = importlib.util.module_from_spec(spec)
spec.loader.exec_module(b)


class BridgeTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.home = self.root / 'home'
        self.home.mkdir()

    def tearDown(self):
        self.temp.cleanup()

    def test_unicode_and_shell_characters_are_path_data(self):
        f = self.home / "预算 $() & '测试.xlsx"
        f.write_text('test')
        self.assertEqual(b.windows_path(f, self.home, '172.16.47.1'), "\\\\172.16.47.1\\FusionMacHome\\预算 $() & '测试.xlsx")

    def test_symlink_cannot_escape_shared_home(self):
        outside = self.root / 'outside.docx'
        outside.write_text('test')
        link = self.home / 'link.docx'
        link.symlink_to(outside)
        with self.assertRaises(b.BridgeError): b.windows_path(link, self.home, '172.16.47.1')

    def test_unrepresentable_windows_filename_rejected(self):
        f = self.home / 'bad:name.xlsx'
        f.touch()
        with self.assertRaises(b.BridgeError): b.windows_path(f, self.home, '172.16.47.1')

    def test_address_is_reread_after_fusion_subnet_change(self):
        vmx = self.root / 'test.vmx'
        vmx.write_text('ethernet0.present = "TRUE"\nethernet0.connectionType = "nat"\n')
        prefs = self.root / 'prefs'
        nat = prefs / 'vmnet8/nat.conf'
        nat.parent.mkdir(parents=True)
        nat.write_text('[host]\nhostIp = 172.16.47.1\n')
        self.assertEqual(b.host_address(vmx, prefs), '172.16.47.1')
        nat.write_text('[host]\nhostIp = 172.29.8.1\n')
        self.assertEqual(b.host_address(vmx, prefs), '172.29.8.1')

    def test_loopback_host_is_rejected(self):
        vmx = self.root / 'test.vmx'
        vmx.write_text('ethernet0.present = "TRUE"\nethernet0.connectionType = "nat"\n')
        prefs = self.root / 'prefs'
        nat = prefs / 'vmnet8/nat.conf'
        nat.parent.mkdir(parents=True)
        nat.write_text('hostIp = 127.0.0.1\n')
        with self.assertRaises(b.BridgeError): b.host_address(vmx, prefs)

    def test_bridged_network_is_not_mistaken_for_nat(self):
        vmx = self.root / 'test.vmx'
        vmx.write_text('ethernet0.present = "TRUE"\nethernet0.connectionType = "bridged"\n')
        with self.assertRaises(b.BridgeError): b.host_address(vmx, self.root)

    def test_actual_sharing_json_schema_and_guest_access(self):
        import subprocess
        for guest in [0, 1]:
            data = {'record': {'path': str(self.home), 'smb_name': b.SHARE, 'smb_shared': 1, 'smb_guest_access': guest}}
            output = subprocess.CompletedProcess([], 0, json.dumps(data), '')
            with patch.object(b.subprocess, 'run', return_value=output):
                self.assertEqual(b.share_exists(self.home), guest == 0)

    def test_guest_errors_redact_all_passwords(self):
        guest = b.Guest({'vmPath': 'test.vmx', 'vmPassword': 'vm-secret', 'guestPassword': 'win-secret', 'macPassword': 'mac-secret'})
        text = guest.clean('vm-secret / win-secret / mac-secret')
        for secret in guest.secrets: self.assertNotIn(secret, text)

    def test_auth_failure_identifies_guest_login_stage(self):
        import subprocess
        request = {'vmPath': 'test.vmx', 'guestUser': 'machine\\actual_user', 'guestPassword': 'secret'}
        guest = b.Guest(request)
        output = subprocess.CompletedProcess([], 1, 'Error: Invalid user name or password for the guest OS', '')
        with patch.object(b.subprocess, 'run', return_value=output):
            with self.assertRaises(b.BridgeError) as caught: guest.call('CreateTempfileInGuest')
        self.assertIn('machine\\actual_user', str(caught.exception))
        self.assertIn('PIN', str(caught.exception))
        self.assertIn('共享读写尚未验证', str(caught.exception))

    def test_missing_keychain_password_does_not_reach_fusion(self):
        with patch.object(b.subprocess, 'run') as call:
            with self.assertRaises(b.BridgeError): b.Guest({'vmPath': 'test.vmx', 'guestUser': 'user', 'guestPassword': ''})
            call.assert_not_called()

    def test_mixed_office_documents_route_to_their_own_applications(self):
        files = []
        for name in ['报告.docx', '数据.xlsx', '讲稿.PPTX', '旧版.ppt', '宏.pptm', '放映.ppsx']:
            path = self.home / name
            path.touch()
            files.append(str(path))
        with patch.object(b.Path, 'home', return_value=self.home), \
             patch.object(b, 'share_exists', return_value=True), \
             patch.object(b, 'host_address', return_value='172.16.47.1'), \
             patch.object(b.socket, 'create_connection'), \
             patch.object(b.Guest, 'run', return_value={'ok': True}) as run:
            b.main({'action': 'open', 'vmPath': 'test.vmx', 'guestPassword': 'secret', 'macPassword': 'secret', 'files': files})
        routed = run.call_args.args[0]['files']
        self.assertEqual([f['kind'] for f in routed], ['word', 'excel', 'powerpoint', 'powerpoint', 'powerpoint', 'powerpoint'])
        self.assertTrue(all(f['path'].startswith('\\\\172.16.47.1\\FusionMacHome\\') for f in routed))

    def test_all_native_office_extensions_route_including_uppercase(self):
        expected = {
            'word': 'doc docx docm dot dotx dotm'.split(),
            'excel': 'xls xlsx xlsm xlsb xlt xltx xltm xla xlam xlw'.split(),
            'powerpoint': 'ppt pptx pptm pot potx potm pps ppsx ppsm ppa ppam sldx sldm'.split(),
        }
        files, kinds = [], []
        for kind, extensions in expected.items():
            for extension in extensions:
                path = self.home / ('测试.' + extension.upper())
                path.touch()
                files.append(str(path))
                kinds.append(kind)
        with patch.object(b.Path, 'home', return_value=self.home), \
             patch.object(b, 'share_exists', return_value=True), \
             patch.object(b, 'host_address', return_value='172.16.47.1'), \
             patch.object(b.socket, 'create_connection'), \
             patch.object(b.Guest, 'run', return_value={'ok': True}) as run:
            b.main({'action': 'open', 'vmPath': 'test.vmx', 'guestPassword': 'secret', 'macPassword': 'secret', 'files': files})
        self.assertEqual([item['kind'] for item in run.call_args.args[0]['files']], kinds)


if __name__ == '__main__': unittest.main()
