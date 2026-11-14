#!/usr/bin/env python3
"""Read-only installation summary. Never reads Keychain or prints account names."""
import importlib.util
import json
from pathlib import Path
import plistlib
import sys

sys.dont_write_bytecode = True


def main():
    home = Path.home()
    skill = Path(__file__).resolve().parent.parent
    app = home / 'Applications/Microsoft Office From Windows.app'
    support = home / 'Library/Application Support/Fusion Office'
    report = {
        'applicationExists': app.is_dir(),
        'fusionExists': Path('/Applications/VMware Fusion.app').is_dir(),
        'vmrunExists': Path('/Applications/VMware Fusion.app/Contents/Library/vmrun').is_file(),
        'configurationExists': (support / 'config.json').is_file(),
        'signingMetadataExists': (support / 'signing/identity.json').is_file(),
        'keychainRead': False,
    }
    info_file = app / 'Contents/Info.plist'
    if info_file.is_file():
        try:
            info = plistlib.loads(info_file.read_bytes())
            report.update(version=info.get('CFBundleShortVersionString'),
                          bundleIdentifier=info.get('CFBundleIdentifier'),
                          declaredExtensionCount=sum(len(item.get('CFBundleTypeExtensions', []))
                                                     for item in info.get('CFBundleDocumentTypes', [])))
        except (ValueError, OSError, plistlib.InvalidFileException):
            report['applicationMetadataReadable'] = False
    spec = importlib.util.spec_from_file_location('fusion_office_bridge', skill / 'assets/fusion-office/bridge.py')
    bridge = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(bridge)
    try:
        report['homeShareReady'] = bridge.share_exists(home)
    except Exception:
        report['homeShareReady'] = False
        report['shareInspectionFailed'] = True
    if report['configurationExists']:
        try:
            config = json.loads((support / 'config.json').read_text())
            report['previouslyVerified'] = config.get('verified') is True
            report['powerpointPreviouslyDetected'] = config.get('powerpointAvailable') is True
            vm = Path(config.get('vmPath', ''))
            report['configuredVmExists'] = vm.is_file()
            if vm.is_file():
                try:
                    report['currentNatHostAddress'] = bridge.host_address(vm)
                except Exception:
                    report['natAddressAvailable'] = False
        except (ValueError, TypeError, OSError):
            report['configurationReadable'] = False
    print(json.dumps(report, ensure_ascii=False, indent=2))


if __name__ == '__main__':
    main()
