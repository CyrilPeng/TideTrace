import hashlib
import json
import os
import plistlib
import re
import shutil
import subprocess
import sys
import tarfile
import zipfile
from pathlib import Path

APP = Path('apps/tidetrace')
LAB_ID = 'dev.cyrilpeng.lab.tidetrace'
SAMPLE = 'assets/sample/edition.json'


def require(condition, message):
    if not condition:
        raise ValueError(message)


def command(*args):
    return subprocess.check_output(args, text=True, encoding='utf-8').strip()


def digest(path):
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def verify_sample(data):
    require(data == (APP / SAMPLE).read_bytes(), 'Embedded sample differs from the client fixture')


def check_arm64(archive, member):
    with archive.open(member) as library:
        header = library.read(20)
    require(header.startswith(b'\x7fELF\x02\x01') and header[18:20] == b'\xb7\x00',
            f'Expected an AArch64 library at {member}')


def android(build, output, version):
    apk = build / 'app/outputs/flutter-apk/app-debug.apk'
    tools = Path(os.environ['ANDROID_HOME']) / 'build-tools/36.0.0'
    metadata = command(tools / 'aapt', 'dump', 'badging', apk)
    require(f"package: name='{LAB_ID}'" in metadata, 'Wrong Android application ID')
    name, number = version.split('+')
    require(f"versionName='{name}'" in metadata and f"versionCode='{number}'" in metadata,
            'Android package version does not match pubspec.yaml')
    certificate = command(tools / 'apksigner', 'verify', '--print-certs', apk)
    require('CN=Android Debug' in certificate, 'Expected a disposable debug certificate')
    with zipfile.ZipFile(apk) as archive:
        check_arm64(archive, 'lib/arm64-v8a/libflutter.so')
        verify_sample(archive.read(f'assets/flutter_assets/{SAMPLE}'))
    shutil.copyfile(apk, output / 'tidetrace-android-arm64-debug.apk')
    return {'arch': 'arm64', 'signing': 'debug', 'application_id': LAB_ID}


def harmony(build, output, version):
    haps = list((build / 'ohos/hap').glob('*.hap'))
    require(len(haps) == 1 and haps[0].name.endswith('-unsigned.hap'), 'Expected one unsigned HAP')
    with zipfile.ZipFile(haps[0]) as archive:
        require(len(set(archive.namelist())) == len(archive.filelist), 'Duplicate HAP entries')
        require(archive.testzip() is None, 'Corrupt HAP')
        app = json.loads(archive.read('module.json'))['app']
        require(app['bundleName'] == LAB_ID, 'Wrong HAP bundle name')
        require(f"{app['versionName']}+{app['versionCode']}" == version, 'Wrong sample version')
        require(app['minAPIVersion'] == app['targetAPIVersion'] == 260000026, 'Expected API 26')
        check_arm64(archive, 'libs/arm64-v8a/libflutter.so')
        check_arm64(archive, 'libs/arm64-v8a/libapp.so')
        verify_sample(archive.read(f'resources/rawfile/flutter_assets/{SAMPLE}'))
    shutil.copyfile(haps[0], output / 'tidetrace-sample-arm64-unsigned.hap')
    return {
        'arch': 'arm64', 'signing': 'unsigned', 'application_id': LAB_ID,
        'experiment': 'sample-only', 'api': 26, 'cli': os.environ['CLI_VERSION'],
        'cli_sha256': os.environ['CLI_SHA256'], 'flutter_tag': os.environ['OH_TAG'],
    }


def save_bundle(bundle, destination):
    with tarfile.open(destination, 'w:gz', compresslevel=6) as archive:
        archive.add(bundle, arcname=bundle.name)


def desktop(platform, build, output):
    if platform == 'windows':
        bundle = build / 'windows/x64/runner/Release'
        files = ['tidetrace.exe', 'flutter_windows.dll', 'data/app.so']
        with (bundle / 'tidetrace.exe').open('rb') as binary:
            binary.seek(60)
            binary.seek(int.from_bytes(binary.read(4), 'little'))
            require(binary.read(6) == b'PE\0\0\x64\x86', 'Expected an x64 Windows executable')
    else:
        bundle = build / 'linux/x64/release/bundle'
        files = ['tidetrace', 'lib/libflutter_linux_gtk.so', 'lib/libapp.so']
        with (bundle / 'tidetrace').open('rb') as binary:
            header = binary.read(20)
            require(header.startswith(b'\x7fELF\x02\x01') and header[18:20] == b'\x3e\x00',
                    'Expected an x64 Linux executable')
        libraries = command('ldd', bundle / 'tidetrace')
        require('not found' not in libraries, libraries)
    for name in files:
        require((bundle / name).stat().st_size > 0, f'Empty desktop component: {name}')
    require((bundle / 'data/icudtl.dat').stat().st_size > 0, 'Missing ICU data')
    verify_sample((bundle / 'data/flutter_assets' / SAMPLE).read_bytes())
    if platform == 'windows':
        shutil.make_archive(str(output / 'tidetrace-windows-x64'), 'zip', bundle)
    else:
        save_bundle(bundle, output / 'tidetrace-linux-x64.tar.gz')
    return {'arch': 'x64', 'signing': 'not-requested'}


def apple(platform, build, output, version):
    if platform == 'ios':
        bundle = build / 'ios/iphoneos/Runner.app'
        contents = bundle
        executable = contents / 'Runner'
        assets = contents / 'Frameworks/App.framework/flutter_assets'
    else:
        bundle = build / 'macos/Build/Products/Release/tidetrace.app'
        contents = bundle / 'Contents'
        executable = contents / 'MacOS/tidetrace'
        assets = contents / 'Frameworks/App.framework/Versions/A/Resources/flutter_assets'
    info = plistlib.loads((contents / 'Info.plist').read_bytes())
    require(info['CFBundleIdentifier'] == LAB_ID, 'Wrong Apple bundle identifier')
    require(info['CFBundleExecutable'] == executable.name, 'Wrong application executable')
    name, number = version.split('+')
    require(info['CFBundleShortVersionString'] == name.split('-')[0] and info['CFBundleVersion'] == number,
            'Apple bundle version does not match pubspec.yaml')
    if platform == 'ios':
        require(info['DTPlatformName'] == 'iphoneos', 'Expected a device build')
        require(not (bundle / 'embedded.mobileprovision').exists(), 'Unexpected provisioning profile')
    arch = command('lipo', '-archs', executable)
    require('arm64' in arch.split(), 'Missing ARM64 application slice')
    verify_sample((assets / SAMPLE).read_bytes())
    signature = subprocess.run(['codesign', '-dvv', bundle], capture_output=True, text=True, check=False)
    if signature.returncode == 0:
        require('Signature=adhoc' in signature.stderr, 'Unexpected signing identity')
        signing = 'ad-hoc'
    else:
        require('not signed at all' in signature.stderr, signature.stderr)
        signing = 'unsigned'
    save_bundle(bundle, output / f'tidetrace-{platform}-{signing}.app.tar.gz')
    return {
        'arch': arch, 'signing': signing, 'application_id': LAB_ID,
        'bundle_version': info['CFBundleShortVersionString'], 'xcode': command('xcodebuild', '-version'),
    }


def main(platform):
    require(os.environ.get('GITHUB_ACTIONS') == 'true', 'Only package on GitHub Actions')
    commit = command('git', 'rev-parse', 'HEAD')
    require(commit == os.environ['GITHUB_SHA'], 'Checkout does not match the workflow commit')
    temp = Path(os.environ['RUNNER_TEMP'])
    output = temp / 'tidetrace-artifact'
    output.mkdir()
    project = temp / 'sample' if platform == 'harmony' else APP
    pubspec = (project / 'pubspec.yaml').read_text(encoding='utf-8')
    version = re.search(r'^version:\s*(\S+)', pubspec, re.MULTILINE).group(1)
    subprocess.run(['git', 'diff', '--exit-code', 'HEAD', '--', 'pubspec.lock',
                    APP / 'pubspec.yaml', APP / SAMPLE], check=True)
    sdk = json.loads(command(shutil.which('flutter'), '--version', '--machine'))
    if platform == 'harmony':
        require(sdk['frameworkRevision'] == os.environ['OH_REVISION'], 'Wrong Flutter OH revision')
    else:
        require(sdk['frameworkVersion'] == os.environ['FLUTTER_VERSION'], 'Wrong Flutter version')
        require(sdk['frameworkRevision'] == 'db50e20168db8fee486b9abf32fc912de3bc5b6a',
                'Unexpected official Flutter revision')
    build = project / 'build'
    if platform == 'android':
        details = android(build, output, version)
    elif platform == 'harmony':
        details = harmony(build, output, version)
    elif platform in ('ios', 'macos'):
        details = apple(platform, build, output, version)
    elif platform in ('linux', 'windows'):
        details = desktop(platform, build, output)
    else:
        raise ValueError(f'Unexpected platform: {platform}')

    [payload] = output.iterdir()
    lock = project / 'pubspec.lock' if platform == 'harmony' else Path('pubspec.lock')
    run = f"{os.environ['GITHUB_SERVER_URL']}/{os.environ['GITHUB_REPOSITORY']}/actions/runs"
    manifest = {
        'platform': platform, 'version': version, 'commit': commit,
        'run': f"{run}/{os.environ['GITHUB_RUN_ID']}/attempts/{os.environ['GITHUB_RUN_ATTEMPT']}",
        'flutter': sdk['frameworkVersion'], 'revision': sdk['frameworkRevision'],
        'dart': sdk['dartSdkVersion'], 'lock_sha256': digest(lock),
        'sample_sha256': digest(APP / SAMPLE), 'device_verified': False,
        'file': payload.name, 'sha256': digest(payload), **details,
    }
    report = output / 'manifest.json'
    report.write_text(json.dumps(manifest, indent=2) + '\n', encoding='utf-8')
    checksums = f"{manifest['sha256']}  {payload.name}\n{digest(report)}  manifest.json\n"
    (output / 'SHA256SUMS').write_text(checksums, encoding='ascii', newline='\n')
    print(checksums)


if __name__ == '__main__':
    main(sys.argv[1])
