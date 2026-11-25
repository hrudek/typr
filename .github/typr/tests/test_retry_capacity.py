import os
from pathlib import Path
import re
import sys
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
from test_typr import module, REPO as ROOT

capacity = module('typr_capacity', 'retry-capacity.py')
REPO = 'hrudek/typr'
BOT = 'github-actions[bot]'
TESTFLIGHT = (ROOT / '.github/workflows/typr-ci.yml').read_text()
RETRY = (ROOT / '.github/workflows/typr-retry.yml').read_text()


def evaluate(expression, values):
    for key, value in values.items():
        expression = expression.replace(key, repr(value))
    expression = expression.replace('&&', ' and ').replace('||', ' or ')
    return eval(expression, {'__builtins__': {}},
                {'always': lambda: True, 'contains': lambda items, item: item in items})


def requested_by_run(actor, results):
    notifier = TESTFLIGHT.split('\n  retry:\n')[1]
    return evaluate(re.search(r'^    if: (.+)$', notifier, re.M).group(1),
                    {'github.actor': actor, 'needs.*.result': results})


def retry_starts(event_name, actor='', conclusion='failure', path='.github/workflows/typr-ci.yml'):
    condition = re.search(r'^    if: >-\n(.*?)^    runs-on:', RETRY, re.M | re.S).group(1)
    return evaluate(' '.join(condition.split()), {
        'github.event_name': event_name,
        'github.event.workflow_run.conclusion': conclusion,
        'github.event.workflow_run.actor.login': actor,
        'github.event.workflow_run.repository.full_name': REPO,
        'github.event.workflow_run.head_repository.full_name': REPO,
        'github.event.workflow_run.path': path,
        'github.repository': REPO,
    })


class CapacityTests(unittest.TestCase):
    def setUp(self):
        self.run = {
            'id': 42, 'repository': {'full_name': REPO},
            'head_repository': {'full_name': REPO},
            'path': '.github/workflows/typr-ci.yml', 'event': 'push',
            'status': 'completed', 'conclusion': 'failure', 'run_attempt': 1,
            'head_sha': 'a' * 40, 'head_branch': 'dev', 'html_url': 'https://example/run/42',
        }
        self.job = {'id': 9, 'name': 'Unsigned archive', 'runner_id': 0,
                    'steps': [], 'labels': ['xcode-27'], 'conclusion': 'cancelled'}
        self.annotations = [{'annotation_level': 'failure', 'message': capacity.CAPACITY_ERROR}]

    def test_only_failed_same_repo_allowlisted_runs_with_budget(self):
        self.assertTrue(capacity.eligible_run(self.run, REPO))
        self.assertFalse(capacity.eligible_run(
            {**self.run, 'path': '.github/workflows/typr-checks.yml'}, REPO))
        for change in (
            {'repository': {'full_name': 'other/repo'}}, {'head_repository': None},
            {'path': '.github/workflows/typr-retry.yml'}, {'event': 'workflow_run'},
            {'event': 'pull_request'},
            {'status': 'in_progress'}, {'conclusion': 'success'}, {'conclusion': 'cancelled'},
            {'run_attempt': 0}, {'run_attempt': 4},
        ):
            with self.subTest(change=change):
                self.assertFalse(capacity.eligible_run({**self.run, **change}, REPO))

    def test_requires_exact_failure_and_no_runner_or_executed_steps(self):
        self.assertTrue(capacity.eligible_job(self.job, self.annotations))
        self.assertTrue(capacity.eligible_job({**self.job, 'labels': ['macos-26']}, self.annotations))
        for change in ({'runner_id': 123}, {'steps': [{'name': 'Sign and export IPA'}]},
                       {'labels': ['self-hosted', 'macOS']}, {'labels': ['ubuntu-latest']},
                       {'conclusion': 'success'}):
            with self.subTest(change=change):
                self.assertFalse(capacity.eligible_job({**self.job, **change}, self.annotations))
        for annotations in ([], [{'message': 'Test assertion failed', 'annotation_level': 'failure'}],
                            [{'message': capacity.CAPACITY_ERROR, 'annotation_level': 'notice'}]):
            self.assertFalse(capacity.eligible_job(self.job, annotations))

    def test_three_backoffs_and_only_selected_job_is_rerun(self):
        for attempt, delay in enumerate((300, 600, 1200), 1):
            run = {**self.run, 'run_attempt': attempt}
            with self.subTest(attempt=attempt), \
                    patch.object(capacity, 'api', side_effect=[run, run, None]) as api, \
                    patch.object(capacity, 'pages', side_effect=[[self.job], self.annotations]), \
                    patch.object(capacity, 'current_source', return_value=True), \
                    patch.object(capacity.time, 'sleep') as sleep, \
                    patch.object(capacity, 'report'):
                capacity.retry(REPO, '42')
                sleep.assert_called_once_with(delay)
                self.assertEqual(api.call_args.args, (REPO, 'actions/jobs/9/rerun'))
                self.assertEqual(api.call_args.kwargs, {'method': 'POST'})

    def test_a_sign_job_without_runner_is_rerun_without_the_finished_archive(self):
        archive = {**self.job, 'id': 8, 'runner_id': 1, 'steps': [{'name': 'Archive'}], 'conclusion': 'success'}
        sign = {**self.job, 'name': 'Sign (testflight)'}
        with patch.object(capacity, 'api', side_effect=[self.run, self.run, None]) as api, \
                patch.object(capacity, 'pages', side_effect=[[archive, sign], self.annotations]), \
                patch.object(capacity, 'current_source', return_value=True), \
                patch.object(capacity.time, 'sleep'), patch.object(capacity, 'report'):
            capacity.retry(REPO, '42')
            self.assertEqual(api.call_args.args, (REPO, 'actions/jobs/9/rerun'))

    def test_retry_picks_the_archive_not_the_skipped_later_jobs(self):
        skipped = [dict(self.job, id=10, name='Sign (testflight)', conclusion='skipped'),
                   dict(self.job, id=11, name='Record build for the next changelog', conclusion='skipped')]
        with patch.object(capacity, 'api', side_effect=[self.run, self.run, None]) as api, \
                patch.object(capacity, 'pages', side_effect=[skipped + [self.job], [], [], self.annotations]), \
                patch.object(capacity, 'current_source', return_value=True), \
                patch.object(capacity.time, 'sleep'), patch.object(capacity, 'report'):
            capacity.retry(REPO, '42')
            self.assertEqual(api.call_args.args, (REPO, 'actions/jobs/9/rerun'))
            self.assertEqual(api.call_args.kwargs, {'method': 'POST'})

    def test_never_reruns_a_job_that_ran(self):
        job = {**self.job, 'runner_id': 1, 'steps': [{'name': 'Upload to App Store Connect for TestFlight processing'}], 'conclusion': 'failure'}
        with patch.object(capacity, 'api', return_value=self.run) as api, \
                patch.object(capacity, 'pages', return_value=[job]) as pages, \
                patch.object(capacity, 'current_source', return_value=True), \
                patch.object(capacity.time, 'sleep') as sleep, patch.object(capacity, 'report'):
            capacity.retry(REPO, '42')
            sleep.assert_not_called()
            self.assertEqual(api.call_count, 1)
            self.assertEqual(pages.call_count, 1)

    def test_source_or_attempt_changes_during_wait_prevent_rerun(self):
        for updated in ({**self.run, 'run_attempt': 2}, {**self.run, 'status': 'in_progress'},
                        {**self.run, 'conclusion': 'cancelled'}, self.run):
            with self.subTest(updated=updated), \
                    patch.object(capacity, 'api', side_effect=[self.run, updated]) as api, \
                    patch.object(capacity, 'pages', side_effect=[[self.job], self.annotations]), \
                    patch.object(capacity, 'current_source', side_effect=[True, False]), \
                    patch.object(capacity.time, 'sleep'), patch.object(capacity, 'report'):
                capacity.retry(REPO, '42')
                self.assertEqual(api.call_count, 2)

    def test_exhausted_budget_never_fetches_jobs_or_waits(self):
        with patch.object(capacity, 'api', return_value={**self.run, 'run_attempt': 4}), \
                patch.object(capacity, 'pages') as pages, \
                patch.object(capacity.time, 'sleep') as sleep, patch.object(capacity, 'report'):
            capacity.retry(REPO, '42')
            pages.assert_not_called()
            sleep.assert_not_called()

    def test_a_moved_branch_is_current_only_on_dev_with_the_same_app_inputs(self):
        with patch.object(capacity, 'api', return_value={'commit': {'sha': 'b' * 40}}), \
                patch.object(capacity, 'same_app_inputs') as same:
            for result in (True, False):
                same.return_value = result
                self.assertEqual(capacity.current_source(REPO, self.run), result)
            same.side_effect = capacity.subprocess.CalledProcessError(1, 'git')
            self.assertFalse(capacity.current_source(REPO, self.run))
            same.reset_mock(side_effect=True)
            self.assertFalse(capacity.current_source(REPO, {**self.run, 'head_branch': 'topic'}))
            same.assert_not_called()
        with patch.object(capacity, 'api', return_value={'commit': {'sha': self.run['head_sha']}}):
            self.assertTrue(capacity.current_source(REPO, self.run))

    def test_dispatched_run_is_retried_once_it_completes(self):
        run = {**self.run, 'event': 'workflow_dispatch'}
        running = {**run, 'status': 'in_progress', 'conclusion': None}
        with patch.dict(os.environ, {'GITHUB_REPOSITORY': REPO, 'SOURCE_RUN_ID': '42'}), \
                patch.object(capacity, 'api', side_effect=[running, running, run, run, None]) as api, \
                patch.object(capacity, 'pages', side_effect=[[self.job], self.annotations]), \
                patch.object(capacity, 'current_source', return_value=True), \
                patch.object(capacity.time, 'sleep') as sleep, patch.object(capacity, 'report'):
            capacity.main()
            self.assertEqual([call.args[0] for call in sleep.call_args_list],
                             [capacity.COMPLETION_INTERVAL] * 2 + [300])
            self.assertEqual(api.call_args.args, (REPO, 'actions/jobs/9/rerun'))

    def test_run_that_never_completes_is_not_retried(self):
        with patch.object(capacity, 'api', return_value={**self.run, 'status': 'in_progress'}), \
                patch.object(capacity, 'pages') as pages, \
                patch.object(capacity.time, 'sleep') as sleep, patch.object(capacity, 'report'):
            capacity.retry(REPO, '42')
            pages.assert_not_called()
            self.assertEqual(sleep.call_count, capacity.COMPLETION_POLLS)

    def test_completion_wait_and_longest_backoff_fit_the_job_timeout(self):
        timeout = int(re.search(r'timeout-minutes: (\d+)', RETRY).group(1)) * 60
        self.assertLess(capacity.COMPLETION_POLLS * capacity.COMPLETION_INTERVAL
                        + max(capacity.DELAYS), timeout)

    def test_invalid_dispatched_run_id_is_rejected(self):
        for run_id in ('', '0', '42/cancel', '42 '):
            with self.subTest(run_id=run_id), patch.object(capacity, 'api') as api, \
                    patch.dict(os.environ, {'GITHUB_REPOSITORY': REPO, 'SOURCE_RUN_ID': run_id}):
                self.assertRaises(ValueError, capacity.main)
                api.assert_not_called()

    def test_each_failed_run_reaches_the_retry_exactly_once(self):
        for actor in (BOT, 'hrudek'):
            for result in ('cancelled', 'failure'):
                with self.subTest(actor=actor, result=result):
                    requested = requested_by_run(actor, ['success', result, 'skipped'])
                    self.assertEqual(requested, actor == BOT)
                    self.assertNotEqual(requested, retry_starts('workflow_run', actor))
        self.assertFalse(requested_by_run(BOT, ['success', 'skipped']))
        self.assertTrue(retry_starts('workflow_dispatch'))
        self.assertFalse(retry_starts('workflow_run', 'hrudek', conclusion='success'))
        self.assertFalse(retry_starts('workflow_run', 'hrudek', path='.github/workflows/typr-sync.yml'))

    def test_testflight_requests_the_retry_from_linux_after_every_job(self):
        jobs = TESTFLIGHT.split('\njobs:\n')[1]
        notifier = jobs.split('\n  retry:\n')[1]
        needs = re.search(r'^    needs: \[(.+)\]$', notifier, re.M).group(1).split(', ')
        self.assertEqual(needs + ['retry'], re.findall(r'^  ([\w-]+):$', jobs, re.M))
        self.assertIn('    runs-on: ubuntu-latest\n', notifier)
        self.assertIn('      actions: write\n', notifier)
        self.assertIn('gh workflow run typr-retry.yml --ref dev -f run_id="$GITHUB_RUN_ID"', notifier)
        self.assertIn('SOURCE_RUN_ID: ${{ inputs.run_id || github.event.workflow_run.id }}', RETRY)
        self.assertIn('group: typr-runner-retry-${{ inputs.run_id || github.event.workflow_run.id }}', RETRY)

    def test_pagination(self):
        with patch.object(capacity, 'api', side_effect=[{'jobs': list(range(100))}, {'jobs': [100]}]):
            self.assertEqual(len(capacity.pages(REPO, 'actions/runs/42/jobs', 'jobs')), 101)

    def test_workflow_uses_trusted_code_and_bounded_linux_wait(self):
        source = (ROOT / '.github/workflows/typr-retry.yml').read_text()
        self.assertIn('workflows: ["TestFlight"]', source)
        self.assertIn('ref: dev', source)
        self.assertIn('runs-on: ubuntu-latest', source)
        self.assertIn('timeout-minutes: 25', source)
        self.assertIn('cancel-in-progress: false', source)
        self.assertNotIn('secrets.', source)
        self.assertNotIn('github.event.workflow_run.head_sha }}', source)


if __name__ == '__main__':
    unittest.main()
