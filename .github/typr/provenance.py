#!/usr/bin/env python3
import json
import os
from pathlib import Path
import subprocess
from archive import validate

config = json.loads(os.environ['APP_CONFIG'])
output = Path(os.environ['RUNNER_TEMP']) / 'output'
validate(output / 'App.xcarchive', config['bundle_ids'], config['display_name'])
metadata = {
    'app': config,
    'source_sha': os.environ['SOURCE_SHA'],
    'workflow_sha': os.environ.get('GITHUB_SHA'),
    'run': os.environ.get('GITHUB_RUN_ID'),
    'xcode': subprocess.check_output(['xcodebuild', '-version'], text=True).strip(),
    'distribution': 'age-encrypted signed IPA',
}
(output / 'build.json').write_text(json.dumps(metadata, indent=2))
