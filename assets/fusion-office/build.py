#!/usr/bin/python3
"""Build using the SAME local signing identity so Keychain approvals survive updates.

Run: python3 build.py --output '/absolute/path/Microsoft Office From Windows.app' --version 1.4.0 --build 8
The source package contains public icons and metadata, never a signing private key.
"""
import argparse
import json
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys

source = Path(__file__).resolve().parent
parser = argparse.ArgumentParser()
parser.add_argument('--output', required=True)
parser.add_argument('--version', default='1.4.0')
parser.add_argument('--build', default='8')
args = parser.parse_args()
app = Path(args.output).expanduser().resolve()
for directory in ['MacOS', 'Resources']:
    (app / 'Contents' / directory).mkdir(parents=True, exist_ok=True)
info = plistlib.loads((source / 'Info.template.plist').read_bytes())
info['CFBundleShortVersionString'] = args.version
info['CFBundleVersion'] = args.build
catalog = json.loads((source / 'office-formats.json').read_text())
# Ask macOS for known identifiers; provide stable imported identifiers for
# Office extensions that macOS has not seen yet.
script = '''import Foundation
import UniformTypeIdentifiers
let extensions = try JSONDecoder().decode([String].self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
var result: [String: String] = [:]
for ext in extensions {
    let identifier = UTType(filenameExtension: ext)?.identifier ?? ""
    result[ext] = identifier.isEmpty || identifier.hasPrefix("dyn.") ? "local.ymli.fusion-office." + ext : identifier
}
print(String(decoding: try JSONSerialization.data(withJSONObject: result), as: UTF8.self))
'''
import tempfile
with tempfile.TemporaryDirectory(prefix='fusion-office-types-') as temporary:
    temporary = Path(temporary)
    (temporary / 'types.swift').write_text(script)
    (temporary / 'extensions.json').write_text(json.dumps([ext for family in catalog.values() for ext in family['extensions']]))
    result = subprocess.run(['xcrun', 'swift', str(temporary / 'types.swift'), str(temporary / 'extensions.json')], check=True, capture_output=True, text=True)
    identifiers = json.loads(result.stdout)
documents, imports = [], []
seen = set()
for family in catalog.values():
    for ext in family['extensions']:
        identifier = identifiers[ext]
        documents.append({'CFBundleTypeExtensions': [ext], 'CFBundleTypeName': family['label'],
                          'CFBundleTypeRole': 'Editor', 'LSHandlerRank': 'Default',
                          'CFBundleTypeIconFile': family['icon'], 'LSItemContentTypes': [identifier]})
        if identifier not in seen:
            imports.append({'UTTypeIdentifier': identifier, 'UTTypeDescription': family['label'],
                            'UTTypeConformsTo': ['public.data', 'public.content'],
                            'UTTypeIconFile': family['icon'], 'UTTypeTagSpecification': {'public.filename-extension': [ext]}})
            seen.add(identifier)
info['CFBundleDocumentTypes'] = documents
info['UTImportedTypeDeclarations'] = imports
(app / 'Contents/Info.plist').write_bytes(plistlib.dumps(info))
for name in ['bridge.py', 'guest.ps1', 'office-formats.json']:
    shutil.copy2(source / name, app / 'Contents/Resources' / name)
for name in ['WordDocument.icns', 'ExcelDocument.icns', 'PowerPointDocument.icns', 'Office.icns']:
    shutil.copy2(source / 'icons' / name, app / 'Contents/Resources' / name)
subprocess.run(['xcrun', 'swiftc', '-O', '-framework', 'Cocoa', '-framework', 'Security',
                '-framework', 'CoreServices', '-framework', 'UniformTypeIdentifiers',
                str(source / 'Launcher.swift'), '-o', str(app / 'Contents/MacOS/FusionOffice')], check=True)
identity = Path.home() / 'Library/Application Support/Fusion Office/signing/identity.json'
if not identity.exists():
    subprocess.run([sys.executable, str(source / 'prepare_signer.py')], check=True)
signer = json.loads(identity.read_text())
requirement = '=designated => identifier "local.ymli.fusion-office" and anchor H"' + signer['sha1'] + '"'
subprocess.run(['codesign', '--force', '--sign', signer['sha1'], '--keychain', signer['keychain'],
                '--timestamp=none', '--identifier', 'local.ymli.fusion-office', '--requirements',
                requirement, str(app)], check=True)
subprocess.run(['codesign', '--verify', '--deep', '--strict', str(app)], check=True)
subprocess.run([str(app / 'Contents/MacOS/FusionOffice'), '--self-check'], check=True)
print('Built with persistent local identity:', app)
