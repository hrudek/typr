#!/usr/bin/env bash
# Simulator unit tests. TESTS=typr runs only the Typr*Tests (decide-lanes.sh), anything else
# runs all tests minus test-skip.txt. ONLY_TESTING (manual dispatch) runs exactly what it names.
# The Typr lane skips upstream tests that reach Typr code through its hooks (KeyboardLayoutTests,
# FullKeyboardEngineTests, ...); those run in the next full run: a push touching upstream iOS
# inputs (e.g. a sync bringing iOS changes) or a dispatch.
set -euo pipefail
: "${APP_CONFIG:?}" "${RUNNER_TEMP:?}"
ONLY_TESTING=${ONLY_TESTING:-}
TESTS=${TESTS:-full}
[[ "$ONLY_TESTING" =~ ^[A-Za-z0-9_/,]*$ ]] || { echo 'only_testing: letters, digits, _ / and , only'; exit 1; }
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
scheme=$(python3 -c 'import json,os; print(json.loads(os.environ["APP_CONFIG"])["scheme"])')
project=$(python3 -c 'import json,os; print(json.loads(os.environ["APP_CONFIG"])["project"])')
summary=${GITHUB_STEP_SUMMARY:-/dev/null}
start=$SECONDS
mark() { echo "::notice::$1 after $(( SECONDS - start )) s"; echo "- $1 after $(( SECONDS - start )) s" >> "$summary"; }
bash "$here/prepare.sh"
source "$here/cache-args.sh"
cd "$root/ios"

udid=$(xcrun simctl list devices available -j | python3 -c '
import json, re, sys
devices = json.load(sys.stdin)["devices"]
def version(runtime):
    match = re.search(r"iOS-(\d+)-(\d+)", runtime)
    return tuple(map(int, match.groups())) if match else None
runtimes = sorted((r for r in devices if version(r)), key=version, reverse=True)
for runtime in runtimes:
    for device in devices[runtime]:
        if device["name"].startswith("iPhone"):
            print(device["udid"]); raise SystemExit
raise SystemExit("no available iPhone simulator")
')
echo "Simulator: $udid"
echo "$udid" > "$RUNNER_TEMP/simulator-udid"

selection=()
if [[ -n "$ONLY_TESTING" ]]; then
  IFS=',' read -r -a selected <<< "$ONLY_TESTING"
  for test in "${selected[@]}"; do
    if [[ -n "$test" ]]; then selection+=("-only-testing:$test"); fi
  done
else
  if [[ "$TESTS" == typr ]]; then
    while read -r class; do selection+=("-only-testing:HEXMobileTests/$class"); done \
      < <(grep -ohE '^(final )?class Typr[A-Za-z0-9_]*Tests\b' HEXMobileTests/*.swift | awk '{print $NF}' | sort -u)
    (( ${#selection[@]} )) || TESTS=full
  fi
  while read -r test _; do
    IFS=/ read -r _ class method <<< "$test"
    if ! grep -qE "class $class\b" HEXMobileTests/*.swift \
       || { [[ -n "$method" ]] && ! grep -qE "func $method\(" HEXMobileTests/*.swift; }; then
      echo "::warning::test-skip.txt: $test no longer exists (renamed or deleted upstream?); drop the entry"
    fi
    selection+=("-skip-testing:$test")
  done < <(grep -vE '^\s*(#|$)' "$here/test-skip.txt")
fi
echo "Tests: ${ONLY_TESTING:-$TESTS} (${#selection[@]} filters)"
printf '  %s\n' ${selection[@]+"${selection[@]}"}

common=(-project "$project" -scheme "$scheme" -destination "id=$udid"
  -derivedDataPath "$RUNNER_TEMP/DerivedData" -onlyUsePackageVersionsFromResolvedFile)
mkdir -p "$RUNNER_TEMP/test-output"
log=$RUNNER_TEMP/test-output/xcodebuild-test.log
rm -rf "$RUNNER_TEMP/test-output/Tests.xcresult"
set +e
xcodebuild build-for-testing "${common[@]}" \
  ${cache_args[@]+"${cache_args[@]}"} \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY='' \
  2>&1 | tee "$log"
status=${PIPESTATUS[0]}
set -e
cache_report
mark 'Built'
if [[ "$status" == 0 ]]; then
  # Boot after the build, not during it: a first boot takes 5-7 min and stalls everything else
  # on the runner (prepare.sh took as long as the boot, the build twice as long).
  xcrun simctl boot "$udid" || true
  xcrun simctl bootstatus "$udid" -b > /dev/null
  mark 'Simulator booted'
  set +e
  # One booted simulator, one pass: no parallel clones, no diagnostics collection. Package path
  # only, no compilation cache: a run that opened it here saved a corrupt cache.
  xcodebuild test-without-building "${common[@]}" ${package_args[@]+"${package_args[@]}"} \
    -resultBundlePath "$RUNNER_TEMP/test-output/Tests.xcresult" \
    -parallel-testing-enabled NO -collect-test-diagnostics never \
    ${selection[@]+"${selection[@]}"} \
    2>&1 | tee -a "$log"
  status=${PIPESTATUS[0]}
  set -e
  mark 'Tested'
fi
grep -E "Test Case .*(passed|failed)|error:|Executed [0-9]+ tests" "$log" | tail -200 >> "$summary" || true
exit "$status"
