"""Compares a finished APK with the spec block in its IPO file. The document is the rule.

    python check_apk.py <ipo.md> <apk> [<apk> ...]
"""
import os, re, subprocess, sys, zipfile
from pathlib import Path

TOOLS = Path(os.environ['ANDROID_HOME']) / 'build-tools'


def newest(name):
    return str(sorted(TOOLS.glob(f'*/{name}'), key=lambda p: [int(x) for x in p.parent.name.split('.')])[-1])


def spec_of(path):
    block = re.search(r'```spec\n(.*?)```', Path(path).read_text('utf-8'), re.S)[1]
    return dict(line.split(': ', 1) for line in block.strip().splitlines())


def run(*command):
    done = subprocess.run(command, capture_output=True, text=True, encoding='utf-8', errors='replace')
    return done.stdout + done.stderr


def main(ipo, *apks):
    spec, failed, checks = spec_of(ipo), 0, 0
    for apk in apks:
        badging = run(newest('aapt2.exe'), 'dump', 'badging', apk)
        manifest = run(newest('aapt2.exe'), 'dump', 'xmltree', '--file', 'AndroidManifest.xml', apk)
        package = re.search(r"package: name='([^']+)' versionCode='(\d+)' versionName='([^']+)'", badging)
        names = {n.replace('android.permission.', '') for n in re.findall(r"uses-permission(?:-sdk-23)?: name='([^']+)'", badging)}
        own = {n for n in names if n.startswith(spec['package'])}
        sdk = re.search(r"(?:sdkVersion|minSdkVersion):'(\d+)'", badging)
        backup = re.search(r'allowBackup\(0x[0-9a-f]+\)=(\w+)', manifest)
        abis = re.findall(r"native-code: (.*)", badging)
        with zipfile.ZipFile(apk) as z:
            libs = sorted({Path(n).name for n in z.namelist() if n.endswith('.so')})
        signer = re.search(r'Signer #1 certificate DN: (.*)', run('cmd', '/c', newest('apksigner.bat'), 'verify', '--print-certs', apk))
        results = [
            ('package', package and package[1], spec['package']),
            ('minimum Android', sdk and sdk[1], spec['min_sdk']),
            ('permissions', ' '.join(sorted(names - own)), ' '.join(sorted(spec['allowed_permissions'].split()))),
            ('cloud backup', backup and backup[1], spec['allow_backup']),
        ]
        print(f'{Path(apk).name}  {Path(apk).stat().st_size / 1e6:.1f} MB  version {package and package[3]}  {abis}  signed by {signer and signer[1]}')
        for name, got, wanted in results:
            checks += 1
            good = got == wanted
            failed += not good
            print(f"  {'ok  ' if good else 'FAIL'} {name}: {got}" + ('' if good else f'   wanted: {wanted}'))
        print('  native parts:', ', '.join(libs))
    print(f'{checks} checks, {failed} failed')
    return 1 if failed or not checks else 0


if __name__ == '__main__':
    sys.stdout.reconfigure(encoding='utf-8')
    sys.exit(main(*sys.argv[1:]))
