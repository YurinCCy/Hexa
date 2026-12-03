"""Stage the pinned Microsoft ONNX Runtime iOS XCFramework from its NuGet package."""

import argparse
import hashlib
import io
from pathlib import Path
import plistlib
from zipfile import ZipFile


PACKAGE_SHA256 = 'd571e63a2329baacb713f441e65ad75284de354db6e1ac435fe4bebbb417986a'
FRAMEWORK = 'onnxruntime.xcframework'
SLICES = {'ios-arm64', 'ios-arm64_x86_64-simulator'}


def stage(package, destination):
    contents = package.read_bytes()
    if hashlib.sha256(contents).hexdigest() != PACKAGE_SHA256:
        raise ValueError('Expected the official Microsoft.ML.OnnxRuntime 1.22.0 package.')
    with ZipFile(io.BytesIO(contents)) as release:
        asset = release.read(f'runtimes/ios/native/{FRAMEWORK}.zip')
        with ZipFile(io.BytesIO(asset)) as archive:
            metadata = plistlib.loads(archive.read(f'{FRAMEWORK}/Info.plist'))
            metadata['AvailableLibraries'] = [
                library for library in metadata['AvailableLibraries']
                if library['LibraryIdentifier'] in SLICES
            ]
            if {library['LibraryIdentifier'] for library in metadata['AvailableLibraries']} != SLICES:
                raise ValueError('Expected an iOS device slice and an iOS simulator slice.')
            for member in archive.infolist():
                if not member.is_dir() and any(
                    member.filename.startswith(f'{FRAMEWORK}/{slice_name}/')
                    for slice_name in SLICES
                ):
                    archive.extract(member, destination)
            (destination / FRAMEWORK / 'Info.plist').write_bytes(plistlib.dumps(metadata))
        notices = destination / 'onnxruntime-licenses'
        notices.mkdir(parents=True, exist_ok=True)
        for name in ('LICENSE', 'ThirdPartyNotices.txt'):
            (notices / name).write_bytes(release.read(name))
    print(f'Staged ONNX Runtime 1.22.0 in {destination}')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('package', type=Path)
    parser.add_argument('destination', type=Path)
    args = parser.parse_args()
    stage(args.package, args.destination)
