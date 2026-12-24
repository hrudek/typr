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


def step(name):
    return re.search(rf'^      - name: {re.escape(name)}\n(?:(?!      - ).*\n?)*', job('build'), re.M).group(0)


def condition(name, changed='true', superseded='', cancelled=False):
    expression = re.search(r'^    if: (.+)$', job(name), re.M).group(1)
    expression = re.sub(r'^\$\{\{(.+)\}\}$', r'\1', expression)
    values = {
        'needs.decide.outputs.build': changed,
        'needs.changelog.outputs.superseded': superseded,
        'cancelled()': cancelled,
    }
    for key, value in values.items():
        expression = expression.replace(key, repr(value))
    expression = expression.replace('&&', ' and ').replace('||', ' or ')
    expression = re.sub(r'!(?!=)', ' not ', expression)
    return eval(expression.strip(), {'__builtins__': {}}, {})


class FastLaneContracts(unittest.TestCase):
    def test_all_workflows_together_have_exactly_one_macos_job(self):
        runners = [(name, runner) for name, text in sorted(WORKFLOWS.items())
                   for runner in re.findall(r'^\s+runs-on:(.*)$', text, re.M)]
        self.assertEqual([entry for entry in runners if entry[1].strip() != 'ubuntu-latest'],
                         [('typr-ci.yml', " ${{ vars.MACOS_BUILD_RUNNER || 'xcode-27' }}")])
        self.assertIn("runs-on: ${{ vars.MACOS_BUILD_RUNNER || 'xcode-27' }}", job('build'))
        for name, text in WORKFLOWS.items():
            self.assertNotIn('matrix:', text, name)
            self.assertNotRegex(text, r'(?m)^    uses:', name)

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
        for key, expected in (('decide', 'Decide'), ('build', 'Build, sign and upload')):
            self.assertEqual(re.search(r'^    name: (.+)$', job(key), re.M).group(1), expected)
        checks_linux = CHECKS.split('\n  linux:\n')[1].split('\n  labels:')[0]
        self.assertIn('    name: Linux checks\n', checks_linux)
        self.assertNotRegex(checks_linux, re.compile(r'^    if:', re.M))
        self.assertIn('run: bash .github/typr/checks.sh', checks_linux)
        self.assertIn('python3 -m unittest discover -s .github/typr/tests -v', (ROOT / '.github/typr/checks.sh').read_text())

    def test_running_builds_finish_and_only_testflight_builds_replace_waiting_ones(self):
        self.assertNotRegex(SOURCE, re.compile(r'^concurrency:', re.M))
        self.assertEqual(SOURCE.count('concurrency:'), 1)
        self.assertIn("group: typr-ci-build-${{ needs.decide.outputs.sign == 'testflight' && 'testflight' || github.ref }}\n"
                      '      cancel-in-progress: false\n', job('build'))
        self.assertIn('needs: [decide, changelog]\n', job('build'))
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
                      step('Upload to App Store Connect for TestFlight processing'))
        self.assertIn('sparse-checkout: |\n            ios\n            .github/typr\n', job('build'))

    def test_signing_secrets_reach_only_the_steps_that_use_them(self):
        build = job('build')
        self.assertIn('    environment: typr-testflight\n', build)
        expected = {
            'Sign and export IPA': {'IOS_CERTIFICATE_P12_BASE64', 'IOS_CERTIFICATE_PASSWORD', 'IOS_PROFILES_ZIP_BASE64'},
            'Upload to App Store Connect for TestFlight processing': {'ASC_KEY_ID', 'ASC_ISSUER_ID', 'ASC_PRIVATE_KEY_BASE64'},
        }
        for name, secrets in expected.items():
            self.assertEqual(set(re.findall(r'secrets\.(\w+)', step(name))), secrets)
        self.assertEqual(build.count('secrets.'), sum(map(len, expected.values())))

    def test_the_build_job_saves_caches_before_signing_and_always_cleans_up(self):
        steps = ['Build unsigned device archive (app, keyboard and widgets)', 'Save Swift package checkouts',
                 'Save compilation cache', 'Sign and export IPA', 'Encrypt installable IPA',
                 'Upload encrypted IPA and public provenance',
                 'Upload to App Store Connect for TestFlight processing', 'Encrypt signing diagnostics',
                 'Upload encrypted signing diagnostics', 'Remove signing material']
        names = re.findall(r'^      - name: (.+)$', job('build'), re.M)
        self.assertEqual(names[names.index(steps[0]):], steps)
        for name in steps[1:3]:
            self.assertIn("!cancelled() && steps.archive.outcome != 'skipped'", step(name))
        for name in steps[-3:]:
            self.assertIn('if: always()', step(name))


if __name__ == '__main__':
    unittest.main()
