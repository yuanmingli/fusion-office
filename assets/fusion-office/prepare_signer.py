import json,os,secrets,subprocess,tempfile
from pathlib import Path

support=Path.home()/'Library/Application Support/Fusion Office/signing'
support.mkdir(parents=True,exist_ok=True,mode=0o700)
metadata=support/'identity.json'
if metadata.exists():
 print('Existing persistent signing identity is available.')
 raise SystemExit(0)
label='Fusion Office Local Signing ('+str(os.getuid())+')'
r=subprocess.run(['security','default-keychain','-d','user'],text=True,capture_output=True,check=True)
keychain=r.stdout.strip().strip('"')
with tempfile.TemporaryDirectory(prefix='fusion-office-signing-') as tmp:
 root=Path(tmp)
 config=root/'openssl.conf'
 config.write_text('[req]\nprompt=no\ndistinguished_name=dn\nx509_extensions=extensions\n[dn]\nCN='+label+'\n[extensions]\nbasicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=critical,codeSigning\nsubjectKeyIdentifier=hash\n')
 key=root/'private.pem';cert=root/'certificate.pem';p12=root/'identity.p12';password_file=root/'p12-password'
 password=secrets.token_urlsafe(32)
 password_file.write_text(password);password_file.chmod(0o600)
 subprocess.run(['openssl','req','-new','-x509','-newkey','rsa:3072','-nodes','-days','3650','-config',str(config),'-keyout',str(key),'-out',str(cert)],check=True,capture_output=True)
 key.chmod(0o600)
 subprocess.run(['openssl','pkcs12','-export','-inkey',str(key),'-in',str(cert),'-name',label,'-out',str(p12),'-passout','file:'+str(password_file)],check=True,capture_output=True)
 p12.chmod(0o600)
 r=subprocess.run(['security','import',str(p12),'-k',keychain,'-P',password,'-T','/usr/bin/codesign'],text=True,capture_output=True)
 if r.returncode:raise SystemExit('Could not import local signing identity: '+r.stderr.replace(password,'[redacted]'))
 fingerprint=subprocess.run(['openssl','x509','-in',str(cert),'-noout','-fingerprint','-sha1'],text=True,capture_output=True,check=True).stdout.split('=')[1].strip().replace(':','')
 (support/'certificate.pem').write_bytes(cert.read_bytes())
 metadata.write_text(json.dumps({'label':label,'sha1':fingerprint,'keychain':keychain},indent=2));metadata.chmod(0o600)
 print('Persistent local signing identity imported; private key retained only in the login keychain.')
