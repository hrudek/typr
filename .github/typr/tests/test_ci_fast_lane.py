from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[3]
WORKFLOWS = {path.name: path.read_text() for path in (ROOT / '.github/workflows').glob('typr-*.yml')}
SOURCE = WORKFLOWS['typr-ci.yml']
CHECKS = WORKFLOWS['typr-checks.yml']
DECIDE = (ROOT / '.github/typr/decide-lanes.sh').read_text()


def job(name):
    return re.split(r'\n  \S', SOURCE.split(f'\n  {name}:\n', 1)[1], maxsplit=1)[0]


def step(job_name, name):
    return re.search(rf'^      - name: {re.escape(name)}\n(?:(?!      - ).*\n?)*', job(job_name), re.M).group(0)


def condition(name, changed='true', superseded='', cancelled=False, build_result='success'):
    expression = re.search(r'^    if: (.+)$', job(name), re.M).group(1)
    expression = re.sub(r'^\$\{\{(.+)\}\}$', r'\1', expression)
    values = {
        'needs.decide.outputs.build': changed,
        'needs.changelog.outputs.superseded': superseded,
        'needs.decide.outputs.sign': 'testflight',
        'needs.build.result': build_result,
        'cancelled()': cancelled,
    }
    for key, value in values.items():
        expression = expression.replace(key, repr(value))
    expression = expression.replace('&&', ' and ').replace('||', ' or ')
    expression = re.sub(r'!(?!=)', ' not ', expression)
    return eval(expression.strip(), {'__builtins__': {}}, {})


class FastLaneContracts(unittest.TestCase):
    def test_all_workflows_together_have_exactly_the_archive_and_sign_macos_jobs(self):
        macos = []
        for name, text in sorted(WORKFLOWS.items()):
            self.assertNotIn('matrix:', text, name)
            self.assertNotRegex(text, r'(?m)^    uses:', name)
            current = None
            for line in text.split('\njobs:\n', 1)[1].splitlines():
                if match := re.match(r'  (\S+):$', line):
                    current = match.group(1)
                if (match := re.match(r'\s+runs-on:(.*)$', line)) and match.group(1).strip() != 'ubuntu-latest':
                    macos.append((name, current, match.group(1).strip()))
        runner = "${{ vars.MACOS_BUILD_RUNNER || 'xcode-27' }}"
        self.assertEqual(macos, [('typr-ci.yml', 'build', runner), ('typr-ci.yml', 'sign', runner)])

    def test_the_archive_job_that_runs_upstream_code_has_no_environment_and_no_secrets(self):
        self.assertIn('run: bash .github/typr/build.sh', job('build'))
        self.assertNotRegex(job('build'), r'environment|secrets')
        self.assertNotIn('secrets', SOURCE.split('\njobs:')[0])
        self.assertNotIn('build.sh', job('sign'))
        self.assertIn('sparse-checkout: .github/typr\n', job('sign'))

    def test_distinct_workflow_results(self):
        for source, name in ((CHECKS, 'Checks'), (SOURCE, 'TestFlight')):
            self.assertRegex(source, f'^name: {name}\\n')
            self.assertIn('branches: [dev]', source)

    def test_nothing_is_scheduled(self):
        for name, text in WORKFLOWS.items():
            self.assertNotRegex(text, re.compile(r'^  schedule:', re.M), name)

    def test_only_dev_pushes_and_required_job_names_stay_stable(self):
        push = re.search(r'^  push:\n(.*?)(?=^  \S)', SOURCE, re.M | re.S).group(1)
        self.assertEqual(push.strip(), 'branches: [dev]')
        for key, expected in (('decide', 'Decide'), ('build', 'Unsigned archive')):
            self.assertEqual(re.search(r'^    name: (.+)$', job(key), re.M).group(1), expected)
        checks_linux = CHECKS.split('\n  linux:\n')[1].split('\n  labels:')[0]
        self.assertIn('    name: Linux checks\n', checks_linux)
        self.assertNotRegex(checks_linux, re.compile(r'^    if:', re.M))
        self.assertIn('run: bash .github/typr/checks.sh', checks_linux)
        self.assertIn('python3 -m unittest discover -s .github/typr/tests -v', (ROOT / '.github/typr/checks.sh').read_text())

    def test_running_jobs_finish_and_only_testflight_builds_replace_waiting_ones(self):
        self.assertNotRegex(SOURCE, re.compile(r'^concurrency:', re.M))
        self.assertEqual(SOURCE.count('concurrency:'), 2)
        self.assertIn("group: typr-ci-build-${{ needs.decide.outputs.sign == 'testflight' && 'testflight' || github.ref }}\n"
                      '      cancel-in-progress: false\n', job('build'))
        self.assertIn('group: typr-ci-sign-${{ needs.decide.outputs.sign }}\n      cancel-in-progress: false\n', job('sign'))
        self.assertIn('needs: [decide, changelog]\n', job('build'))
        self.assertTrue(condition('sign'))
        for result in ('failure', 'cancelled', 'skipped'):
            self.assertFalse(condition('sign', build_result=result))
        self.assertTrue(condition('build'))
        self.assertFalse(condition('build', superseded='true'))
        self.assertFalse(condition('build', cancelled=True))
        self.assertIn('superseded: ${{ steps.superseded.outputs.superseded }}', job('changelog'))
        self.assertIn("if: ${{ !cancelled() && needs.decide.outputs.sign == 'testflight' }}\n"
                      '        run: bash .github/typr/superseded.sh', job('changelog'))

    def test_push_and_upload_choose_testflight(self):
        self.assertIn("DISTRIBUTION: ${{ (github.event_name == 'push' || inputs.upload) && 'testflight' || 'signed-only' }}", job('decide'))
        self.assertIn('run: bash .github/typr/decide-lanes.sh', job('decide'))
        self.assertNotIn('  pull_request:', SOURCE)
        self.assertNotIn('contents: write', SOURCE)

    def test_upload_only_for_testflight_and_builds_check_out_ios_only(self):
        self.assertIn("if: needs.decide.outputs.sign == 'testflight'",
                      step('sign', 'Upload to App Store Connect for TestFlight processing'))
        self.assertIn('sparse-checkout: |\n            ios\n            .github/typr\n', job('build'))

    def test_signing_secrets_reach_only_the_steps_that_use_them(self):
        sign = job('sign')
        self.assertIn('    environment: typr-testflight\n', sign)
        expected = {
            'Decrypt archive with environment-protected identity': {'ARTIFACT_AGE_IDENTITY'},
            'Sign and export IPA': {'IOS_CERTIFICATE_P12_BASE64', 'IOS_CERTIFICATE_PASSWORD', 'IOS_PROFILES_ZIP_BASE64'},
            'Upload to App Store Connect for TestFlight processing': {'ASC_KEY_ID', 'ASC_ISSUER_ID', 'ASC_PRIVATE_KEY_BASE64'},
        }
        for name, secrets in expected.items():
            self.assertEqual(set(re.findall(r'secrets\.(\w+)', step('sign', name))), secrets)
        self.assertEqual(sign.count('secrets.'), sum(map(len, expected.values())))

    def test_the_archive_is_handed_over_encrypted(self):
        upload = step('build', 'Upload encrypted archive and public provenance')
        self.assertIn('output/archive.zip.age\n', upload)
        self.assertNotRegex(upload, r'archive\.zip\n|xcarchive')
        for name in ('build', 'sign'):
            self.assertIn('name: typr-unsigned-${{ github.run_id }}', job(name))

    def test_caches_are_saved_after_a_failed_archive_and_signing_always_cleans_up(self):
        for name in ('Save Swift package checkouts', 'Save compilation cache'):
            self.assertIn("!cancelled() && steps.archive.outcome != 'skipped'", step('build', name))
        for name in ('Encrypt signing diagnostics', 'Upload encrypted signing diagnostics', 'Remove signing material'):
            self.assertIn('if: always()', step('sign', name))


if __name__ == '__main__':
    unittest.main()
