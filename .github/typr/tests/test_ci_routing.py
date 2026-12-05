import os
from pathlib import Path
import subprocess
import tempfile
import unittest

import test_fingerprint
from test_ci_fast_lane import DECIDE, condition


class RoutingTests(unittest.TestCase):
    setUp = test_fingerprint.FingerprintTests.setUp
    git = test_fingerprint.FingerprintTests.git
    change = test_fingerprint.FingerprintTests.change
    commit = test_fingerprint.FingerprintTests.commit
    fingerprint = test_fingerprint.FingerprintTests.fingerprint

    def decide(self, base, event='push', distribution=''):
        script = DECIDE
        with tempfile.TemporaryDirectory() as tmp:
            output = Path(tmp) / 'output'
            env = dict(os.environ, EVENT=event, REF='refs/heads/dev', BEFORE=base,
                       AFTER=self.git('rev-parse', 'HEAD'), DISTRIBUTION=distribution, REPO=str(self.root),
                       RUNNER_TEMP=tmp, GITHUB_OUTPUT=str(output),
                       GITHUB_STEP_SUMMARY=str(Path(tmp) / 'summary'))
            result = subprocess.run(['bash', '-c', script], env=env,
                                    capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            return dict(line.split('=', 1) for line in output.read_text().splitlines())

    def test_routing_matrix(self):
        for path, tests, build, lane in (
            ('ios/HEXMobileTests/Example.swift', True, False, 'full'),
            ('ios/HEXMobileTests/TyprExampleTests.swift', True, False, 'typr'),
            ('ios/HEXShared/Typr/TyprExample.swift', True, True, 'typr'),
            ('ios/HEXMobile/TyprExample.swift', True, True, 'typr'),
            ('tests/fixtures/vocabulary/audio/term-hex-1.wav', True, False, 'full'),
            ('tests/fixtures/hex-words/a.hexwords', True, False, 'full'),
            ('ios/HEXMobile/App.swift', True, True, 'full'),
            ('ios/project.yml', True, True, 'full'),
            ('ios/unknown-config.xcconfig', True, True, 'full'),
            ('.github/typr/app.json', True, True, 'full'),
            ('README.md', False, False, 'full'),
            ('ios/docs/keyboard.md', False, False, 'full'),
            ('src/main.rs', False, False, 'full'),
            ('android/app/src/Main.kt', False, False, 'full'),
            ('site/index.html', False, False, 'full'),
            ('.github/typr/build.sh', False, False, 'full'),
        ):
            base = self.git('rev-parse', 'HEAD')
            self.change(path, 'routing change')
            self.commit()
            with self.subTest(path=path):
                outputs = self.decide(base)
                self.assertEqual(outputs, {'test': str(tests).lower(),
                                          'build': str(build).lower(),
                                          'sign': 'testflight' if build else '',
                                          'tests': lane})
                self.assertEqual(condition('test', changed=outputs['build'],
                                           test_changed=outputs['test']), tests)
                self.assertEqual(condition('build', changed=outputs['build']), build)

    def test_typr_lane_needs_every_test_input_to_be_typr_named(self):
        base = self.git('rev-parse', 'HEAD')
        self.change('ios/HEXShared/Typr/TyprExample.swift', 'feature')
        self.change('ios/HEXShared/FullKeyboard/Hook.swift', 'one-line hook in upstream code')
        self.commit()
        self.assertEqual(self.decide(base)['tests'], 'full')
        base = self.git('rev-parse', 'HEAD')
        self.change('ios/HEXShared/Typr/TyprExample.swift', 'feature 2')
        self.change('.github/typr/build.sh', 'pipeline only')
        self.change('docs/x.md', 'docs')
        self.commit()
        self.assertEqual(self.decide(base)['tests'], 'typr')

    def test_unfetchable_baseline_builds_and_tests_everything(self):
        self.change('README.md', 'docs only')
        self.commit()
        outputs = self.decide('0123456789abcdef0123456789abcdef01234567')
        self.assertEqual(outputs, {'test': 'true', 'build': 'true', 'sign': 'testflight',
                                   'tests': 'full'})

    def test_explicit_distributions_ignore_unchanged_baseline(self):
        base = self.git('rev-parse', 'HEAD')
        for distribution, sign in (('simulator', ''), ('testflight', 'testflight'),
                                   ('signed-only', 'signed-only')):
            with self.subTest(distribution=distribution):
                self.assertEqual(self.decide(base, 'workflow_dispatch', distribution),
                                 {'test': 'true', 'build': 'true', 'sign': sign, 'tests': 'full'})


class SignedOnlyTests(unittest.TestCase):
    def run_decide(self, ref, distribution):
        with tempfile.TemporaryDirectory() as tmp:
            env = dict(os.environ, EVENT='workflow_dispatch', REF=ref, BEFORE='', AFTER='a' * 40,
                       DISTRIBUTION=distribution, REPO='', RUNNER_TEMP=tmp,
                       GITHUB_OUTPUT=str(Path(tmp) / 'out'), GITHUB_STEP_SUMMARY=str(Path(tmp) / 's'))
            return subprocess.run(['bash', '-c', DECIDE], env=env, capture_output=True, text=True)

    def test_pushes_outside_dev_never_upload(self):
        with tempfile.TemporaryDirectory() as tmp:
            env = dict(os.environ, EVENT='push', REF='refs/heads/proof', BEFORE='0' * 40,
                       AFTER='a' * 40, DISTRIBUTION='testflight', REPO='', RUNNER_TEMP=tmp,
                       GITHUB_OUTPUT=str(Path(tmp) / 'out'), GITHUB_STEP_SUMMARY=str(Path(tmp) / 's'))
            subprocess.run(['bash', '-c', DECIDE], env=env, check=True, capture_output=True)
            self.assertIn('sign=signed-only', (Path(tmp) / 'out').read_text())

    def test_branches_sign_without_upload_but_only_dev_uploads(self):
        self.assertEqual(self.run_decide('refs/heads/feature/x', 'signed-only').returncode, 0)
        self.assertNotEqual(self.run_decide('refs/heads/feature/x', 'testflight').returncode, 0)
        self.assertNotEqual(self.run_decide('refs/heads/dev', 'bogus').returncode, 0)


if __name__ == '__main__':
    unittest.main()
