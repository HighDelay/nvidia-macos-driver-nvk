#!/usr/bin/env python3
"""Release base preparation and the local build host, with only Apple's tools simulated."""
import plistlib
from pathlib import Path
import subprocess
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'build'))
import prepare_release_base as release
import stage_package as integrity


class ReleaseBase(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix='release base ')
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name).resolve()
        self.base = self.root / 'previous/pkgroot'
        self.output = self.root / 'next/pkgroot'
        self.renderer = self.put(self.root / 'built/libvulkan_nouveau.dylib', b'new renderer')
        self.put(self.base / 'VERSION', b'3.4.1\n')
        self.put(self.base / 'install.sh', b'installer')
        self.put(self.base / release.RENDERER, b'old renderer')
        self.put(self.base / release.SYMBOLS, b'_old\n')
        for kext in release.KEXTS:
            self.put(self.base / kext / 'Contents/Info.plist', plistlib.dumps(
                {'CFBundleIdentifier': 'test.' + kext.stem, **dict.fromkeys(release.VERSION_KEYS, '3.4.1')}))
            self.put(self.base / kext / 'Contents/MacOS' / kext.stem, b'kernel code')
        self.seal()
        self.signed = []
        patcher = mock.patch.object(integrity, 'run', self.fake_run)
        patcher.start()
        self.addCleanup(patcher.stop)

    def put(self, path, data):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
        return path

    def seal(self):
        for kext in integrity.ACCEL.values():
            integrity.write_manifest(self.base / kext.parent)
        integrity.write_manifest(self.base)

    def fake_run(self, *command, **_):
        if command[0] == 'nm':
            return SimpleNamespace(stdout='_vkB\n_vkA\n_vkB\n')
        if command[0] == 'codesign' and '--force' in command:
            self.signed.append(Path(command[-1]).name)
        return SimpleNamespace(stdout='')

    def prepare(self, version='3.4.2'):
        return release.prepare(self.base, self.output, version, self.renderer)

    def test_versions_renderer_symbols_and_manifests_are_updated(self):
        before = (self.base / 'SHA256SUMS').read_bytes()
        record = self.prepare()
        self.assertEqual((record['base_version'], record['version']), ('3.4.1', '3.4.2'))
        self.assertEqual((self.output / 'VERSION').read_text(), '3.4.2\n')
        self.assertEqual((self.output / release.RENDERER).read_bytes(), b'new renderer')
        self.assertEqual((self.output / release.SYMBOLS).read_text(), '_vkA\n_vkB\n')
        for kext in release.KEXTS:
            info = plistlib.loads((self.output / kext / 'Contents/Info.plist').read_bytes())
            self.assertEqual({info[key] for key in release.VERSION_KEYS}, {'3.4.2'})
        self.assertEqual(len(self.signed), len(release.KEXTS))
        integrity.verify_manifest(self.output)
        self.assertEqual((self.base / 'SHA256SUMS').read_bytes(), before)

    def test_same_or_older_version_is_refused(self):
        for version in ('3.4.1', '3.4', '2.9.9', '3.4.2-nvk'):
            with self.subTest(version=version), self.assertRaises(ValueError):
                self.prepare(version)
        self.assertFalse(self.output.exists())

    def test_changed_base_is_refused(self):
        self.put(self.base / 'install.sh', b'changed')
        with self.assertRaises(ValueError):
            self.prepare()
        self.assertFalse(self.output.exists())

    def test_kext_with_another_version_is_refused(self):
        plist = self.base / integrity.NVRM / 'Contents/Info.plist'
        plist.write_bytes(plistlib.dumps(dict.fromkeys(release.VERSION_KEYS, '3.4')))
        self.seal()
        with self.assertRaises(ValueError):
            self.prepare()
        self.assertFalse(self.output.exists())


class LocalHost(unittest.TestCase):
    def test_remote_commands_run_locally(self):
        with tempfile.TemporaryDirectory(prefix='localhost-') as temporary:
            script = '. "$1/build/local_host.sh"; cd "$2"; echo data > a; ' \
                     'ssh local "mkdir -p sub && cat a > sub/b"; scp -q local:"$2/sub/b" c; cat c; ssh local "exit 7"'
            result = subprocess.run(['bash', '-c', script, 'test', str(ROOT), temporary], capture_output=True, text=True)
            self.assertEqual((result.stdout, result.returncode), ('data\n', 7), result.stderr)


if __name__ == '__main__':
    unittest.main()
