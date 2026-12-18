"""Verify the packaged display name, Chinese alias, intent metadata and search engine."""
import json
import os
import plistlib
import sys
from pathlib import Path
from zipfile import ZipFile


def check(path):
    with ZipFile(path) as package:
        root = 'Payload/EchoMemo.app/'
        info = plistlib.loads(package.read(root + 'Info.plist'))
        assert info['CFBundleDisplayName'] == 'EchoMemo', 'Unexpected display name'
        version = info['CFBundleShortVersionString']
        build = info['CFBundleVersion']
        assert version and build, 'Missing version or build number'
        if os.environ.get('GITHUB_RUN_NUMBER'):
            assert build == os.environ['GITHUB_RUN_NUMBER'], 'Unexpected build number'
        print(f'EchoMemo 版本 {version}（构建 {build}）')
        aliases = [entry['INAlternativeAppName'] for entry in info.get('INAlternativeAppNames', [])]
        assert '随声记' in aliases, 'Missing Chinese Siri alias'
        metadata = root + 'Metadata.appintents/'
        actions = json.loads(package.read(metadata + 'extract.actionsdata'))['actions']
        assert {'RememberIntent', 'RecallIntent'} <= actions.keys(), 'Missing Siri actions'
        # Print the actual compiled phrases for diagnosing Siri recognition on device.
        if metadata + 'root.ssu.yaml' in package.namelist():
            phrases = package.read(metadata + 'root.ssu.yaml').decode()
            print(phrases)
            if '随声记' not in phrases:
                print('::warning::Chinese alias not found in generated phrases. Test personal shortcuts.')
        source = Path(__file__).resolve().parents[1] / 'EchoMemo' / 'Recall.js'
        assert package.read(root + 'Recall.js') == source.read_bytes(), 'Stale search engine'
        print('Verified', info['CFBundleDisplayName'], info['CFBundleIdentifier'], aliases)


if __name__ == '__main__':
    check(sys.argv[1])
