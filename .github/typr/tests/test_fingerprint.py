from pathlib import Path
import re
import subprocess
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / 'fingerprint.sh'
REPO = SCRIPT.parents[2]

NO_BUILD = ('src/main.rs', 'Cargo.toml', 'Cargo.lock', 'android/app/build.gradle', 'site/index.html',
            'app/AppIcon.icon/icon.json', 'app/Info.plist', 'docs/cli.md', 'README.md', 'AGENTS.md',
            '.github/workflows/typr-ci.yml', '.github/workflows/release.yml', '.github/typr/build.sh',
            '.github/typr/sign.sh', '.github/typr/tests/test_x.py', '.github/typr/README.md',
            'ios/README.md', 'ios/docs/keyboard.md', 'ios/benchmark/typing-replay/run.py',
            'ios/ci_scripts/ci_post_clone.sh', 'ios/scripts/build-typing-model.py',
            'ios/appstoreconnect.json', 'ios/ExportOptions.plist',
            'tests/fixtures/meetings/a.json')
BUILD = ('ios/HEXMobile/App.swift', 'ios/project.yml', 'ios/Package.resolved',
         'ios/HEXKeyboard/Info.plist', 'ios/HEXShared/Words.bin', 'ios/HEXWidgets/W.swift',
         'ios/HEXActivity/A.swift', 'ios/HEXMobile/Typr/TyprSettings.swift',
         'ios/scripts/fetch-cleanup-model.sh', 'ios/unknown.xcconfig',
         '.github/typr/app.json', '.github/typr/overlay.py', '.github/typr/rebrand.py',
         '.github/typr/wordmark.py', '.github/typr/wordmark/TyprWordmark.imageset/Contents.json',
         '.github/typr/mark.py', '.github/typr/mark/TyprMark.swift',
         '.github/typr/prepare.sh', '.github/typr/AppIcon.icon/icon.json')
TEST_ONLY = ('ios/HEXMobileTests/T.swift', 'tests/fixtures/vocabulary/audio/term-hex-1.wav',
             'tests/fixtures/hex-words/a.hexwords', 'src/dictation/cleanup/v2/fixtures/a.json')
TEST_FIXTURES = ('tests/fixtures/vocabulary/audio', 'tests/fixtures/hex-words', 'src/dictation/cleanup/v2/fixtures')


class FingerprintTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.git('init', '-q')
        self.git('config', 'user.name', 'Test')
        self.git('config', 'user.email', 'test@example.invalid')
        self.change('ios/HEXMobile/App.swift', 'app')
        self.change('.github/typr/app.json', 'identity')
        self.commit()
        self.base = self.fingerprint()

    def git(self, *args):
        return subprocess.check_output(['git', '-C', str(self.root), *args], text=True).strip()

    def change(self, path, content):
        target = self.root / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(content)

    def commit(self):
        self.git('add', '-A')
        self.git('commit', '-qm', 'change')

    def fingerprint(self):
        return subprocess.check_output(['bash', str(SCRIPT), str(self.root), 'HEAD'], text=True)

    def test_upstream_docs_and_pipeline_changes_do_not_build(self):
        for path in NO_BUILD:
            self.change(path, 'changed')
            self.commit()
            with self.subTest(path=path):
                self.assertEqual(self.base, self.fingerprint())

    def test_ios_sources_project_and_overlay_do_build(self):
        for path in BUILD:
            before = self.fingerprint()
            self.change(path, 'new content')
            self.commit()
            with self.subTest(path=path):
                self.assertNotEqual(before, self.fingerprint())

    def test_tests_and_fixtures_do_not_build(self):
        for path in TEST_ONLY:
            for operation in ('add', 'edit', 'rename', 'delete'):
                if operation in ('add', 'edit'):
                    self.change(path, operation)
                elif operation == 'rename':
                    self.git('mv', path, path + '.renamed')
                else:
                    self.git('rm', '-q', path + '.renamed')
                self.commit()
                with self.subTest(path=path, operation=operation):
                    self.assertEqual(self.base, self.fingerprint())

    def test_deletion_and_rename_change_fingerprint(self):
        self.git('mv', 'ios/HEXMobile/App.swift', 'ios/HEXMobile/Renamed.swift')
        self.commit()
        renamed = self.fingerprint()
        self.assertNotEqual(self.base, renamed)
        self.git('rm', '-q', 'ios/HEXMobile/Renamed.swift')
        self.commit()
        self.assertNotEqual(renamed, self.fingerprint())


class ProjectReferencesTests(unittest.TestCase):
    def test_every_file_project_yml_reads_outside_ios_is_a_known_test_fixture_or_overlaid(self):
        project = (REPO / 'ios/project.yml').read_text()
        outside = re.findall(r'^\s+(?:- )?(?:path: )?\.\./(\S+)$', project, re.MULTILINE)
        self.assertIn('app/AppIcon.icon', outside)
        for path in outside:
            with self.subTest(path=path):
                if path == 'app/AppIcon.icon':
                    self.assertIn('UPSTREAM_ICON = \'../app/AppIcon.icon\'',
                                  (SCRIPT.parent / 'overlay.py').read_text())
                else:
                    self.assertTrue(any(path.startswith(p + '/') or path == p for p in TEST_FIXTURES), path)


class SparseCheckoutTests(unittest.TestCase):
    def test_the_build_checks_out_every_file_the_project_needs(self):
        text = (REPO / '.github/workflows/typr-ci.yml').read_text()
        block = re.search(r'sparse-checkout: \|\n((?:\s+\S+\n)+)', text).group(1).split()
        for path in ('ios', '.github/typr') + TEST_FIXTURES:
            with self.subTest(path=path):
                self.assertTrue(any(path == c or path.startswith(c + '/') for c in block), path)


if __name__ == '__main__':
    unittest.main()
