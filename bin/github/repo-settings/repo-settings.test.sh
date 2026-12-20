#!/usr/bin/env bash
# Self-check for ./repo-settings.sh, with gh stubbed. What it would get wrong
# silently: closing pull requests on a library, taking the write token a publish
# needs, a second ruleset on every run, or a dry run that writes.
set -eu

script="$(cd "$(dirname "$0")" && pwd)/repo-settings.sh"
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
fails=0

check() { # check <behaviour> <command...>
  local name=$1; shift
  if "$@"; then echo "ok   $name"; else echo "FAIL $name"; fails=$((fails + 1)); fi
}

mkdir "$t/bin"
cat >"$t/bin/gh" <<'STUB'
#!/usr/bin/env bash
case "$*" in
  *" -X "*) echo "$*" >>"$LOG" ;;
  *"--jq .private"*) echo "${PRIVATE:-false}" ;;
  *deployment-branch-policies*) echo "${POLICY_ID:-}" ;;
  */rulesets*) echo "${RULESET_ID:-}" ;;
esac
STUB
chmod +x "$t/bin/gh"
export PATH="$t/bin:$PATH" LOG="$t/log"

run() { : >"$LOG"; "$script" "$@" >"$t/out" 2>&1; }
wrote() { grep -q -- "$1" "$LOG"; }
silent() { ! grep -q . "$LOG"; }

run --only pulls landsman/homelab
check "a normal repo takes pull requests from collaborators only" wrote 'pull_request_creation_policy=collaborators_only'
run --only pulls landsman/fio-api-java
check "a library stays open to anyone" wrote 'pull_request_creation_policy=all'
run --only token landsman/typeid-hibernate
check "the repo that publishes keeps its write token" silent
run --only rules landsman/homelab
check "a missing ruleset is created" wrote '-X POST repos/landsman/homelab/rulesets'
RULESET_ID=7 run --only rules landsman/homelab
check "an existing ruleset is updated, not added again" wrote '-X PUT repos/landsman/homelab/rulesets/7'
PRIVATE=true run --only rules landsman/x
check "a private repo gets no ruleset" silent
POLICY_ID=3 run environment landsman/homelab production branch main
check "an existing branch policy is not posted again" eval '! wrote "-X POST"'
run --dry-run landsman/homelab
check "a dry run writes nothing" silent

[ "$fails" = 0 ]
