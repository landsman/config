#!/usr/bin/env bash
# Applies the repository settings on GitHub that no file in a repo can express,
# and that the Terraform provider cannot set yet either.
#
#   repo-settings.sh [--dry-run] [--only <step>] <owner/repo>...
#   repo-settings.sh [--dry-run] [--only <step>] --all <owner>   every non-archived, non-fork repo
#   repo-settings.sh [--dry-run] environment <owner/repo> <name> <branch|tag> <pattern>
#
# Steps, all of them without --only:
#
#   alerts  Dependabot alerts and security updates. Alerts list a known
#           vulnerability whether or not CI reads the lockfile; security updates
#           open the fix and skip the version cooldown.
#   forks   A first contribution waits for approval before any workflow runs.
#   token   GITHUB_TOKEN is read-only unless a workflow asks for more, and it
#           cannot approve a pull request.
#   pulls   Only collaborators open pull requests, except in the repos listed
#           in OPEN_TO_ALL, where an outside contribution makes sense.
#   rules   The default branch takes changes through a pull request and cannot
#           be force-pushed or deleted; a pushed v* tag cannot move or go.
#           Public repos only, rulesets on a private one need a paid plan.
#
# `environment` limits an environment to one branch or tag pattern, so a
# workflow pushed on any other ref cannot read its secrets. It is not a step of
# --all: run it only after the secrets live in the environment and no job on
# another ref (a pull request preview) still needs them.
#
# None of this stops a stolen owner token, which can undo every setting here.
#
# Safe to run again: each call sets the state, it does not toggle it. Needs a
# gh login with admin on the repositories.
set -euo pipefail

OPEN_TO_ALL="landsman/fio-api-java landsman/creditas-api-java landsman/moneta-api-java
landsman/ares-api-java landsman/bank-java landsman/eet-client landsman/typeid-hibernate
landsman/adminer-desktop"
# Publishes packages without a permissions block of its own; drop it from the
# list once maven-publish.yml says `packages: write`.
KEEP_WRITE_TOKEN="landsman/typeid-hibernate"

usage() { sed -n '5,7p' "$0" >&2; exit 2; }

listed() { # listed <repo> <list>
  local r
  for r in $2; do [ "$r" = "$1" ] && return 0; done
  return 1
}

dry=
only=
while :; do
  case ${1:-} in
    --dry-run) dry=1; shift ;;
    --only) only=${2:?usage: --only <step>}; shift 2 ;;
    *) break ;;
  esac
done

# write <what it does> <gh api arguments>
write() {
  local what=$1; shift
  if [ -n "$dry" ]; then
    echo "would $what"
  else
    gh api --silent "$@"
    echo "done: $what"
  fi
}

environment() { # environment <owner/repo> <name> <branch|tag> <pattern>
  [ $# -eq 4 ] || usage
  local repo=$1 name=$2 type=$3 pattern=$4 found
  case $type in branch | tag) ;; *) usage ;; esac
  write "limit $repo environment $name to chosen refs" \
    -X PUT "repos/$repo/environments/$name" --input - <<<'{"deployment_branch_policy":{"protected_branches":false,"custom_branch_policies":true}}'
  # POSTing a policy that exists is an error, so look first. A missing
  # environment (dry run) has none.
  found=$(gh api "repos/$repo/environments/$name/deployment-branch-policies" \
    --jq ".branch_policies[] | select(.name == \"$pattern\" and .type == \"$type\") | .id" 2>/dev/null) || found=
  [ -n "$found" ] || write "allow $type $pattern in $repo environment $name" \
    -X POST "repos/$repo/environments/$name/deployment-branch-policies" -f "name=$pattern" -f "type=$type"
}

ruleset() { # ruleset <repo> <name> <json>
  local repo=$1 name=$2 body=$3 id
  id=$(gh api "repos/$repo/rulesets" --jq ".[] | select(.name == \"$name\") | .id")
  if [ -n "$id" ]; then
    write "update ruleset $name on $repo" -X PUT "repos/$repo/rulesets/$id" --input - <<<"$body"
  else
    write "create ruleset $name on $repo" -X POST "repos/$repo/rulesets" --input - <<<"$body"
  fi
}

step_alerts() {
  write "enable vulnerability-alerts on $1" -X PUT "repos/$1/vulnerability-alerts"
  write "enable automated-security-fixes on $1" -X PUT "repos/$1/automated-security-fixes"
}

step_forks() {
  write "require approval for first-time contributors on $1" \
    -X PUT "repos/$1/actions/permissions/fork-pr-contributor-approval" -f approval_policy=first_time_contributors
}

step_token() {
  if listed "$1" "$KEEP_WRITE_TOKEN"; then
    echo "kept the write token on $1"
    return
  fi
  write "make GITHUB_TOKEN read-only on $1" -X PUT "repos/$1/actions/permissions/workflow" \
    -f default_workflow_permissions=read -F can_approve_pull_request_reviews=false
}

step_pulls() {
  local policy=collaborators_only
  if listed "$1" "$OPEN_TO_ALL"; then policy=all; fi
  write "set pull request creation to $policy on $1" -X PATCH "repos/$1" -f "pull_request_creation_policy=$policy"
}

step_rules() {
  if [ "$(gh api "repos/$1" --jq .private)" = true ]; then
    echo "skipped rulesets on private $1"
    return
  fi
  ruleset "$1" protect-default-branch '{"name":"protect-default-branch","target":"branch","enforcement":"active",
    "conditions":{"ref_name":{"include":["~DEFAULT_BRANCH"],"exclude":[]}},
    "rules":[{"type":"deletion"},{"type":"non_fast_forward"},{"type":"pull_request","parameters":{
      "required_approving_review_count":0,"dismiss_stale_reviews_on_push":false,"require_code_owner_review":false,
      "require_last_push_approval":false,"required_review_thread_resolution":false}}]}'
  ruleset "$1" protect-version-tags '{"name":"protect-version-tags","target":"tag","enforcement":"active",
    "conditions":{"ref_name":{"include":["refs/tags/v*"],"exclude":[]}},
    "rules":[{"type":"deletion"},{"type":"update"}]}'
}

if [ "${1:-}" = environment ]; then
  shift
  environment "$@"
  exit
fi

case $only in '' | alerts | forks | token | pulls | rules) ;; *) usage ;; esac

if [ "${1:-}" = --all ]; then
  owner=${2:?usage: --all <owner>}
  repos=()
  # A read loop rather than mapfile, which the bash 3.2 on macOS does not have.
  while IFS= read -r r; do repos+=("$r"); done < <(gh repo list "$owner" --no-archived --source --limit 1000 --json nameWithOwner --jq '.[].nameWithOwner')
else
  [ $# -gt 0 ] || usage
  repos=("$@")
fi

for repo in "${repos[@]}"; do
  for step in ${only:-alerts forks token pulls rules}; do "step_$step" "$repo"; done
done
