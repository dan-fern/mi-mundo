#!/usr/bin/env bash
# Runs locally what CI runs on a pull request (.github/workflows/ci.yml).
#
# Usage: scripts/check.sh [--rust] [--no-ui] [--sim UDID]
#   --rust      only the "Rust checks" job
#   --no-ui     everything but the UI smoke tests
#   --sim UDID  simulator to test on (or set SIM=UDID). Default: an iPad mini
#               on the newest iOS, as CI uses, else any iPad.
#
# The Rust commands, data checks and UI test list are read out of ci.yml by
# step name, so they can't drift from it. A new CI step must be added here.
# The one value copied by hand is PROPTEST_CASES=64, the PR value in the
# "Rust tests" step's env.
#
# Stricter than CI in one way: slow-to-type-check Swift warnings fail it.
# CI's Xcode is older than most local ones and gives up on such expressions.
# (Its other differences, e.g. main-actor checking, only show up on CI.)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CI="$ROOT/.github/workflows/ci.yml"
STEP="starting up"
TMP="$(mktemp -d -t mimundo-check)"
trap 'status=$?; rm -rf "$TMP"; [[ $status == 0 ]] || echo "check.sh: FAILED at: $STEP" >&2' EXIT

fail() { echo "error: $*" >&2; exit 1; }
step() { STEP="$1"; echo "==> $STEP"; }

RUST_ONLY=0
UI=1
SIM="${SIM:-}"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --rust) RUST_ONLY=1 ;;
    --no-ui) UI=0 ;;
    --sim) [[ $# -gt 1 ]] || fail "--sim needs a simulator UDID"; SIM="$2"; shift ;;
    *) fail "unknown option $1 (usage: $0 [--rust] [--no-ui] [--sim UDID])" ;;
  esac
  shift
done

export PATH="$HOME/.cargo/bin:$(brew --prefix rustup)/bin:/opt/homebrew/bin:$PATH"

# Prints the `run:` script of the ci.yml step with this name.
ci_script() {
  local script
  script="$(awk -v name="$1" '
    index($0, "- name: " name) && substr($0, index($0, "- name: ") + 8) == name { found = 1; next }
    found && !inside && /^ *- / { exit }
    found && !inside && /^ *run: \|$/ { indent = index($0, "r"); inside = 1; next }
    found && !inside && /^ *run: / { sub(/^ *run: /, ""); print; exit }
    inside && NF && match($0, /[^ ]/) <= indent { exit }
    inside { print }
  ' "$CI")"
  [[ -n "$script" ]] || fail "no step \"$1\" with a run: in ci.yml (renamed? update $0)"
  printf '%s\n' "$script"
}

# Runs that script in directory $2, the way GitHub would.
ci_step() {
  step "$1"
  ci_script "$1" > "$TMP/step.sh"
  (cd "$2" && RUNNER_TEMP="$TMP" GITHUB_WORKSPACE="$ROOT" bash -eo pipefail "$TMP/step.sh")
}

# --- CI job "Rust checks" ---
ci_step "Format" "$ROOT/core"
ci_step "Clippy" "$ROOT/core"
PROPTEST_CASES=64 ci_step "Rust tests" "$ROOT/core"
ci_step "Committed map data matches the tools" "$ROOT"

if [[ $RUST_ONLY == 1 ]]; then
  echo "check.sh: Rust checks passed"
  exit 0
fi

# --- CI job "iPad app + Swift tests" ---
ci_step "Flag layouts match the pictures" "$ROOT"
ci_step "Build Rust core" "$ROOT"

step "Pick iPad simulator"
if [[ -z "$SIM" ]]; then
  SIM="$(xcrun simctl list devices available -j | python3 -I -c '
import json, re, sys
data = json.load(sys.stdin)["devices"]
ios = re.compile(r"SimRuntime\.iOS-(\d+)-(\d+)$")
runtimes = sorted((r for r in data if ios.search(r)), reverse=True,
                  key=lambda r: tuple(map(int, ios.search(r).groups())))
ipads = [d for r in runtimes for d in data[r] if d["name"].startswith("iPad")]
ipads.sort(key=lambda d: not d["name"].startswith("iPad mini"))  # stable
print(ipads[0]["udid"] if ipads else "")
')"
  [[ -n "$SIM" ]] || fail "no iPad simulator found; add one in Xcode or pass --sim"
fi
echo "    $SIM"

DERIVED="$ROOT/apple/MiMundo/build/check"
XCODE=(-quiet -project "$ROOT/apple/MiMundo/MiMundo.xcodeproj" -scheme MiMundo
  -destination "platform=iOS Simulator,id=$SIM" -derivedDataPath "$DERIVED"
  CODE_SIGNING_ALLOWED=NO)

step "Build app and tests"
# Recompile the app and tests from scratch, as CI does: an incremental build
# doesn't repeat warnings for files it skips.
rm -rf "$DERIVED/Build/Intermediates.noindex/MiMundo.build"
xcodebuild build-for-testing "${XCODE[@]}" 2>&1 | tee "$TMP/build.log"

step "Slow type-checking"
if grep -E 'to type-check \(limit' "$TMP/build.log" | grep '^/' | sort -u > "$TMP/slow.log"; then
  cat "$TMP/slow.log" >&2
  fail "split these expressions into smaller views or functions"
fi

step "Swift unit tests"
xcodebuild test-without-building "${XCODE[@]}" -only-testing:MiMundoTests

if [[ $UI == 1 ]]; then
  step "UI smoke tests"
  SMOKE="UI smoke tests on iPad simulator (flag pad)"
  ONLY=($(ci_script "$SMOKE" | grep -o -- '-only-testing:[^ ]*'))
  printf '    %s\n' "${ONLY[@]##*/}"
  xcodebuild test-without-building "${XCODE[@]}" "${ONLY[@]}" \
    -retry-tests-on-failure -test-iterations 2 \
    -test-timeouts-enabled YES -maximum-test-execution-time-allowance 240
  echo "check.sh: all PR checks passed (${#ONLY[@]} UI tests)"
else
  echo "check.sh: PR checks passed, UI tests skipped (--no-ui)"
fi
