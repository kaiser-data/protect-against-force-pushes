#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage:
  ./protect-repos.sh [--dry-run] [--update] [--audit] [--format table|csv] <github-user-or-org>

Examples:
  ./protect-repos.sh my-org
  ./protect-repos.sh --dry-run my-org
  ./protect-repos.sh --update my-org   # also repair outdated rulesets
  ./protect-repos.sh --audit my-org
  ./protect-repos.sh --audit --format csv my-org

Requirements:
  - gh CLI installed and authenticated
  - Permission to administer the target repositories
EOF
}

DRY_RUN=0
UPDATE=0
MODE="enforce"
OUTPUT_FORMAT="table"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    --update)
      UPDATE=1
      shift
      ;;
    --audit)
      MODE="audit"
      shift
      ;;
    --format)
      OUTPUT_FORMAT="${2:-}"
      if [[ -z "$OUTPUT_FORMAT" ]]; then
        echo "Error: --format requires a value." >&2
        exit 1
      fi
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    --)
      shift
      break
      ;;
    -*)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
    *)
      break
      ;;
  esac
done

OWNER="${1:-}"
if [[ -z "$OWNER" ]]; then
  usage >&2
  exit 1
fi

if ! command -v gh >/dev/null 2>&1; then
  echo "Error: gh CLI is not installed." >&2
  exit 1
fi

if ! command -v jq >/dev/null 2>&1; then
  echo "Error: jq is not installed." >&2
  exit 1
fi

if ! gh auth status >/dev/null 2>&1; then
  echo "Error: gh CLI is not authenticated. Run: gh auth login" >&2
  exit 1
fi

if [[ "$OUTPUT_FORMAT" != "table" && "$OUTPUT_FORMAT" != "csv" ]]; then
  echo "Error: --format must be 'table' or 'csv'." >&2
  exit 1
fi

API_VERSION="2026-03-10"

# A ruleset has one branch pattern for all its rules, so each policy needs its
# own. "deletion" comes first: --update then protects the default branch before
# it drops the old deletion rule that covered every branch.
POLICIES=(deletion force_push)

ruleset_name() {
  case "$1" in
    force_push) echo "Block force pushes on all branches" ;;
    deletion) echo "Block deletion of the default branch" ;;
  esac
}

build_payload() {
  local policy="$1"
  local include="~ALL"
  local rule="non_fast_forward"

  if [[ "$policy" == "deletion" ]]; then
    include="~DEFAULT_BRANCH"
    rule="deletion"
  fi

  jq -n --arg name "$(ruleset_name "$policy")" --arg include "$include" --arg rule "$rule" '{
    name: $name,
    target: "branch",
    enforcement: "active",
    bypass_actors: [],
    conditions: {
      ref_name: {
        include: [$include],
        exclude: []
      }
    },
    rules: [
      { type: $rule }
    ]
  }'
}

# Creates the ruleset, or replaces it when an id is given.
write_ruleset() {
  local repo_owner="$1"
  local repo="$2"
  local policy="$3"
  local id="${4:-}"
  local method="POST"
  local path="repos/$repo_owner/$repo/rulesets"
  local verb="create"
  local payload
  local created_id

  if [[ -n "$id" ]]; then
    method="PUT"
    path="$path/$id"
    verb="update"
  fi

  payload="$(build_payload "$policy")"

  if [[ "$DRY_RUN" -eq 1 ]]; then
    echo "  DRY RUN: would $verb ruleset with payload:"
    printf '%s\n' "$payload" | sed 's/^/    /'
    return 0
  fi

  created_id="$(
    printf '%s' "$payload" | gh api -X "$method" "$path" \
      -H "Accept: application/vnd.github+json" \
      -H "Content-Type: application/json" \
      -H "X-GitHub-Api-Version: $API_VERSION" \
      --input - \
      --jq '.id'
  )" || {
    echo "  ERROR: failed to $verb ruleset for $repo_owner/$repo" >&2
    return 1
  }

  if [[ -n "$created_id" ]]; then
    echo "  OK: ruleset ${verb}d: $created_id"
  else
    echo "  OK: ruleset ${verb}d"
  fi
}

# shellcheck disable=SC2016 # $include and $rules are jq variables.
get_ruleset_status() {
  local full="$1"
  local policy="$2"
  local name
  local policy_check
  local local_existing_id=""
  local stderr_file
  local repo_owner
  local repo
  local gh_output
  local gh_status=0

  [[ -z "$full" ]] && return 0

  repo_owner="${full%%/*}"
  repo="${full#*/}"

  name="$(ruleset_name "$policy")"

  if [[ "$policy" == "deletion" ]]; then
    policy_check='any($include[]; . == "~DEFAULT_BRANCH" or . == "~ALL")
      and any($rules[]; . == "deletion")'
  else
    # A deletion rule here would apply to every branch and block routine cleanup.
    policy_check='any($include[]; . == "~ALL")
      and any($rules[]; . == "non_fast_forward")
      and all($rules[]; . != "deletion")'
  fi

  stderr_file="$(mktemp)"

  gh_output="$(
    gh api --paginate "repos/$repo_owner/$repo/rulesets?includes_parents=false" \
      -H "Accept: application/vnd.github+json" \
      -H "X-GitHub-Api-Version: $API_VERSION" \
      --jq ".[] | select(.name == \"$name\") | .id" \
      2>"$stderr_file"
  )" || gh_status=$?

  if (( gh_status != 0 )); then
    if grep -q "Upgrade to GitHub Pro or make this repository public" "$stderr_file"; then
      rm -f "$stderr_file"
      printf 'blocked_by_plan\t-\n'
      return 0
    fi

    cat "$stderr_file" >&2
    rm -f "$stderr_file"
    printf 'error\t-\n'
    return 1
  fi

  rm -f "$stderr_file"
  local_existing_id="$gh_output"

  if [[ -n "$local_existing_id" ]]; then
    local_existing_id="${local_existing_id%%$'\n'*}"

    # A matching name is not enough: the ruleset may be disabled, weakened, or
    # written by an older version of this script.
    if ! gh_output="$(
      gh api "repos/$repo_owner/$repo/rulesets/$local_existing_id" \
        -H "Accept: application/vnd.github+json" \
        -H "X-GitHub-Api-Version: $API_VERSION" \
        --jq '(.conditions.ref_name.include // []) as $include
          | [(.rules // [])[].type] as $rules
          | .enforcement == "active"
          and .target == "branch"
          and ((.conditions.ref_name.exclude // []) == [])
          and ((.bypass_actors // []) == [])
          and '"$policy_check"
    )"; then
      printf 'error\t-\n'
      return 1
    fi

    if [[ "$gh_output" == "true" ]]; then
      printf 'protected\t%s\n' "$local_existing_id"
    else
      printf 'outdated\t%s\n' "$local_existing_id"
    fi
    return 0
  fi

  printf 'missing\t-\n'
}

print_audit_row() {
  local repo="$1"
  local status="$2"
  local detail="$3"

  if [[ "$OUTPUT_FORMAT" == "csv" ]]; then
    printf '"%s","%s","%s"\n' "$repo" "$status" "$detail"
  else
    printf '%-55s %-18s %s\n' "$repo" "$status" "$detail"
  fi
}

process_policy() {
  local full="$1"
  local policy="$2"
  local repo_owner="${full%%/*}"
  local repo="${full#*/}"
  local name
  local status_detail
  local status
  local detail

  name="$(ruleset_name "$policy")"
  echo "  $name"

  status_detail="$(get_ruleset_status "$full" "$policy")" || {
    echo "  ERROR: failed to read rulesets for $full" >&2
    return 1
  }

  status="${status_detail%%$'\t'*}"
  detail="${status_detail#*$'\t'}"

  case "$status" in
    protected)
      echo "  OK: ruleset already exists: $detail"
      ;;
    missing)
      write_ruleset "$repo_owner" "$repo" "$policy"
      ;;
    outdated)
      if [[ "$UPDATE" -eq 1 ]]; then
        write_ruleset "$repo_owner" "$repo" "$policy" "$detail"
      else
        echo "  OUTDATED: ruleset $detail does not match the current policy. Rerun with --update to replace it." >&2
        return 1
      fi
      ;;
    blocked_by_plan)
      echo "  ERROR: rulesets unavailable for this repository plan" >&2
      return 1
      ;;
    *)
      echo "  ERROR: unexpected status '$status' for $full" >&2
      return 1
      ;;
  esac
}

process_repo() {
  local full="$1"
  local policy

  echo "Repo: $full"

  # Stop at the first failure, so the old all-branch deletion rule is never
  # removed while the default branch still lacks its own.
  for policy in "${POLICIES[@]}"; do
    process_policy "$full" "$policy" || return 1
  done
}

audit_repo() {
  local full="$1"
  local policy
  local status_detail
  local status
  local combined=""
  local details=""

  for policy in "${POLICIES[@]}"; do
    status_detail="$(get_ruleset_status "$full" "$policy")" || true
    status="${status_detail%%$'\t'*}"
    details="${details:+$details/}${status_detail#*$'\t'}"

    if [[ "$status" == "error" || "$status" == "blocked_by_plan" ]]; then
      combined="$status"
      details="-"
      break
    elif [[ -z "$combined" || "$combined" == "$status" ]]; then
      combined="$status"
    else
      # One ruleset is fine and the other is not.
      combined="outdated"
    fi
  done

  print_audit_row "$full" "$combined" "$details"

  if [[ "$combined" == "error" ]]; then
    return 1
  fi
}

list_repos() {
  gh repo list "$OWNER" \
    --limit 1000 \
    --no-archived \
    --json nameWithOwner,viewerCanAdminister \
    --jq '.[] | select(.viewerCanAdminister == true) | .nameWithOwner'
}

failures=0

if [[ "$MODE" == "audit" ]]; then
  if [[ "$OUTPUT_FORMAT" == "csv" ]]; then
    printf '"repo","status","detail"\n'
  else
    printf '%-55s %-18s %s\n' "REPOSITORY" "STATUS" "DETAIL"
  fi
fi

while IFS= read -r full; do
  [[ -z "$full" ]] && continue

  if [[ "$MODE" == "audit" ]]; then
    if ! audit_repo "$full"; then
      failures=$((failures + 1))
    fi
  else
    if ! process_repo "$full"; then
      failures=$((failures + 1))
    fi
  fi
done < <(list_repos)

if (( failures > 0 )); then
  echo "Completed with $failures failure(s)." >&2
  exit 1
fi
