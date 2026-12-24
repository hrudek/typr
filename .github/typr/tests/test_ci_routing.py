import os
from pathlib import Path
import subprocess
import tempfile
import unittest

import test_fingerprint
from test_ci_fast_lane import DECIDE, condition

SCRIPTS = Path(__file__).resolve().parents[1]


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
        for path, build in (
            ('ios/HEXMobileTests/Example.swift', False),
            ('ios/HEXMobileTests/TyprExampleTests.swift', False),
            ('ios/HEXShared/Typr/TyprExample.swift', True),
            ('ios/HEXMobile/TyprExample.swift', True),
            ('tests/fixtures/vocabulary/audio/term-hex-1.wav', False),
            ('tests/fixtures/hex-words/a.hexwords', False),
            ('src/dictation/cleanup/v2/fixtures/a.json', False),
            ('ios/HEXMobile/App.swift', True),
            ('ios/project.yml', True),
            ('ios/unknown-config.xcconfig', True),
            ('.github/typr/app.json', True),
            ('README.md', False),
            ('ios/docs/keyboard.md', False),
            ('src/main.rs', False),
            ('android/app/src/Main.kt', False),
            ('site/index.html', False),
            ('.github/typr/build.sh', False),
        ):
            base = self.git('rev-parse', 'HEAD')
            self.change(path, 'routing change')
            self.commit()
            with self.subTest(path=path):
                outputs = self.decide(base)
                self.assertEqual(outputs, {'build': str(build).lower(),
                                           'sign': 'testflight' if build else ''})
                self.assertEqual(condition('build', changed=outputs['build']), build)

    def test_unfetchable_baseline_builds(self):
        self.change('README.md', 'docs only')
        self.commit()
        outputs = self.decide('0123456789abcdef0123456789abcdef01234567')
        self.assertEqual(outputs, {'build': 'true', 'sign': 'testflight'})

    def test_explicit_distributions_ignore_unchanged_baseline(self):
        base = self.git('rev-parse', 'HEAD')
        for distribution in ('testflight', 'signed-only'):
            with self.subTest(distribution=distribution):
                self.assertEqual(self.decide(base, 'workflow_dispatch', distribution),
                                 {'build': 'true', 'sign': distribution})


class SupersededTests(unittest.TestCase):
    setUp = test_fingerprint.FingerprintTests.setUp
    git = test_fingerprint.FingerprintTests.git
    change = test_fingerprint.FingerprintTests.change
    commit = test_fingerprint.FingerprintTests.commit
    fingerprint = test_fingerprint.FingerprintTests.fingerprint

    def superseded(self, path=None, remote=None, fingerprint=None):
        self.git('checkout', '-qB', 'dev')
        self.change('.github/typr/superseded.sh', (SCRIPTS / 'superseded.sh').read_text())
        self.change('.github/typr/fingerprint.sh', fingerprint or (SCRIPTS / 'fingerprint.sh').read_text())
        self.git('add', '-A')
        self.git('commit', '-q', '--allow-empty', '-m', 'scripts')
        self.git('checkout', '-q', '--detach')
        if path:
            self.git('checkout', '-q', 'dev')
            self.change(path, f'newer push {self.git("rev-parse", "HEAD")}')
            self.commit()
            self.git('checkout', '-q', '--detach', 'HEAD~1')
        with tempfile.TemporaryDirectory() as tmp:
            output = Path(tmp) / 'output'
            output.touch()
            run = subprocess.run(['bash', '.github/typr/superseded.sh', remote or str(self.root)], cwd=self.root,
                                 env=dict(os.environ, GITHUB_OUTPUT=str(output),
                                          GITHUB_STEP_SUMMARY=str(Path(tmp) / 'summary')),
                                 capture_output=True, text=True)
            return run.returncode, output.read_text()

    def test_a_newer_push_with_app_changes_replaces_this_build(self):
        self.assertEqual(self.superseded('ios/HEXMobile/App.swift'), (0, 'superseded=true\n'))

    def test_the_newest_push_builds(self):
        self.assertEqual(self.superseded(), (0, ''))

    def test_a_newer_push_that_builds_nothing_keeps_this_build(self):
        self.assertEqual(self.superseded('ios/HEXMobileTests/Example.swift'), (0, ''))

    def test_an_unreachable_remote_never_drops_the_build(self):
        status, output = self.superseded(remote=str(self.root / 'missing'))
        self.assertNotEqual(status, 0)
        self.assertEqual(output, '')

    def test_a_failing_fingerprint_never_drops_the_build(self):
        fingerprint = (SCRIPTS / 'fingerprint.sh').read_text()
        for failing in ('HEAD', 'FETCH_HEAD'):
            broken = fingerprint.replace('set -euo pipefail\n', f'set -euo pipefail\n[[ "$2" != {failing} ]]\n')
            with self.subTest(failing=failing):
                status, output = self.superseded('ios/HEXMobile/App.swift', fingerprint=broken)
                self.assertNotEqual(status, 0)
                self.assertEqual(output, '')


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
        self.assertNotEqual(self.run_decide('refs/heads/dev', 'simulator').returncode, 0)


if __name__ == '__main__':
    unittest.main()
