#!/usr/bin/env bash
#
# issues.sh — GitHub Issues interface for the agent task bus.
#
#   pull                 Snapshot issues to the local cache.
#   list [--label L]...  List cached issues (refresh with pull).
#        [--state S]
#   view <n>             Show a cached issue: body, labels, comments.
#   comment <n> -b TEXT  Post a comment directly to GitHub.
#           <n> -F FILE
#   relabel <n> --add L --remove L     Change labels on GitHub.
#   state <n> open|closed              Open or close an issue on GitHub.
#   create -F FILE --title T --label L Create an issue on GitHub.
#   status               Cache freshness summary.
#
# Reads are served from the local cache (refresh with pull).
# Writes go directly to GitHub via gh — no offline queuing.
#
# Storage lives under .opencode/cache/ and is gitignored (per-machine).
#
# Dependencies: gh (authenticated), jq.

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

CACHE=".opencode/cache"
ISSUES_DIR="$CACHE/issues"
INDEX="$ISSUES_DIR/index.json"
META="$CACHE/meta.json"

ISSUE_FIELDS="number,title,body,state,labels,author,createdAt,updatedAt,comments"

die()  { echo "issues: $*" >&2; exit 1; }
now()  { date -u +%Y-%m-%dT%H:%M:%SZ; }
command -v jq >/dev/null 2>&1 || die "jq is required"
command -v gh >/dev/null 2>&1 || die "gh is required (run: gh auth login)"

ensure_dirs() { mkdir -p "$ISSUES_DIR"; }

cached_repo() { [ -f "$META" ] && jq -r '.repo // empty' "$META" || true; }
live_repo()   {
  local r; r="$(cached_repo)"
  [ -n "$r" ] && echo "$r" && return
  gh repo view --json nameWithOwner -q .nameWithOwner 2>/dev/null \
    || die "could not determine repo (is gh authenticated?)"
}

issue_file() { echo "$ISSUES_DIR/$1.json"; }

index_rebuild() {
  local files=() f
  for f in "$ISSUES_DIR"/*.json; do
    [ -e "$f" ] || continue
    [ "$f" = "$INDEX" ] && continue
    files+=("$f")
  done
  if [ ${#files[@]} -gt 0 ]; then
    jq -s 'map({number,title,state,labels,updatedAt})' "${files[@]}" > "$INDEX"
  else
    echo '[]' > "$INDEX"
  fi
}

require_cached() {
  [ -f "$(issue_file "$1")" ] || die "issue $1 not in cache — run 'issues.sh pull'"
}

read_body() {
  if   [ "$1" = "-b" ]; then printf '%s' "$2"
  elif [ "$1" = "-F" ]; then [ -f "$2" ] || die "no such file: $2"; cat "$2"
  else die "expected -b TEXT or -F FILE"
  fi
}

# --- pull --------------------------------------------------------------------
cmd_pull() {
  ensure_dirs
  local repo limit="${1:-500}"
  repo="$(gh repo view --json nameWithOwner -q .nameWithOwner 2>/dev/null)" \
    || die "could not determine repo (is gh authenticated, in a repo?)"

  echo "Pulling issues for $repo ..." >&2
  local numbers
  numbers="$(gh issue list --repo "$repo" --state all --limit "$limit" \
    --json number -q '.[].number')" || die "gh issue list failed"

  local n
  for n in $numbers; do
    gh issue view "$n" --repo "$repo" --json "$ISSUE_FIELDS" >"$(issue_file "$n")" \
      || echo "issues: warning: failed to fetch #$n" >&2
  done

  index_rebuild

  jq -n --arg repo "$repo" --arg t "$(now)" \
    --argjson count "$(echo "$numbers" | grep -c . || echo 0)" \
    '{repo:$repo, pulled_at:$t, count:$count}' > "$META"
  echo "Cached $(echo "$numbers" | grep -c . || echo 0) issues at $(now)." >&2
}

# --- list / view -------------------------------------------------------------
cmd_list() {
  local want_label=() want_state=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --label) want_label+=("$2"); shift 2 ;;
      --state) want_state="$2"; shift 2 ;;
      *) die "list: unknown arg '$1'" ;;
    esac
  done
  [ -f "$INDEX" ] || die "no cache — run 'issues.sh pull'"

  local filter='.'
  local l
  for l in "${want_label[@]:-}"; do
    [ -z "$l" ] && continue
    filter="$filter | map(select(.labels // [] | map(.name) | index(\"$l\")))"
  done
  if [ -n "$want_state" ]; then
    local up; up="$(echo "$want_state" | tr '[:lower:]' '[:upper:]')"
    filter="$filter | map(select((.state // \"\") == \"$up\"))"
  fi

  jq -r "$filter"' | sort_by(.number)[] |
    ["#\(.number)", "[\(.state)]", ((.labels//[]|map(.name)|join(","))), .title] | @tsv' "$INDEX" \
    | awk -F'\t' '{printf "%-8s %-9s %-32s %s\n", $1, $2, $3, $4}'
}

cmd_view() {
  local n="${1:-}"; [ -n "$n" ] || die "view: need an issue number"
  require_cached "$n"
  jq -r '
    "#\(.number)  \(.title)",
    "state: \(.state)   labels: \((.labels//[]|map(.name)|join(", ")))",
    "author: \(.author.login // "?")   updated: \(.updatedAt // "?")",
    "",
    (.body // "(no body)"),
    "",
    "── comments (\((.comments//[])|length)) ──",
    ((.comments//[])[] |
      "\n[\(.author.login // .author // "?")] \(.createdAt // "")\n\(.body)")
  ' "$(issue_file "$n")"
}

# --- comment -----------------------------------------------------------------
cmd_comment() {
  local n="${1:-}"; shift || true
  [ -n "$n" ] || die "comment: need an issue number"
  local body; body="$(read_body "${1:-}" "${2:-}")"
  [ -n "$body" ] || die "comment: empty body"
  local repo; repo="$(live_repo)"
  printf '%s' "$body" | gh issue comment "$n" --repo "$repo" --body-file - \
    && echo "Commented on #$n." >&2 || die "gh issue comment failed"
}

# --- relabel -----------------------------------------------------------------
cmd_relabel() {
  local n="${1:-}"; shift || true
  [ -n "$n" ] || die "relabel: need an issue number"
  local add=() rem=()
  while [ $# -gt 0 ]; do
    case "$1" in
      --add)    add+=("$2"); shift 2 ;;
      --remove) rem+=("$2"); shift 2 ;;
      *) die "relabel: unknown arg '$1'" ;;
    esac
  done
  [ ${#add[@]} -eq 0 ] && [ ${#rem[@]} -eq 0 ] && die "relabel: nothing to do"
  local repo; repo="$(live_repo)"
  local args=()
  [ ${#add[@]} -gt 0 ] && args+=(--add-label    "$(IFS=,; echo "${add[*]}")")
  [ ${#rem[@]} -gt 0 ] && args+=(--remove-label "$(IFS=,; echo "${rem[*]}")")
  gh issue edit "$n" --repo "$repo" "${args[@]}" >/dev/null \
    && echo "Relabelled #$n." >&2 || die "gh issue edit failed"
}

# --- state -------------------------------------------------------------------
cmd_state() {
  local n="${1:-}" s="${2:-}"
  [ -n "$n" ] || die "state: need an issue number"
  case "$s" in open|closed) ;; *) die "state: expected 'open' or 'closed'" ;; esac
  local repo; repo="$(live_repo)"
  if [ "$s" = closed ]; then gh issue close  "$n" --repo "$repo" >/dev/null
  else                        gh issue reopen "$n" --repo "$repo" >/dev/null
  fi && echo "Set #$n to $s." >&2 || die "gh state change failed"
}

# --- create ------------------------------------------------------------------
cmd_create() {
  local title="" bodyfile="" labels=()
  while [ $# -gt 0 ]; do
    case "$1" in
      --title) title="$2";    shift 2 ;;
      -F)      bodyfile="$2"; shift 2 ;;
      --label) labels+=("$2"); shift 2 ;;
      *) die "create: unknown arg '$1'" ;;
    esac
  done
  [ -n "$title"    ] || die "create: --title is required"
  [ -n "$bodyfile" ] && [ -f "$bodyfile" ] || die "create: -F FILE (body) is required"
  local repo; repo="$(live_repo)"
  local args=() l
  for l in "${labels[@]:-}"; do [ -n "$l" ] && args+=(--label "$l"); done
  local url; url="$(gh issue create --repo "$repo" --title "$title" --body-file "$bodyfile" "${args[@]}")" \
    || die "gh issue create failed"
  echo "Created ${url##*/}: $url" >&2
}

# --- status ------------------------------------------------------------------
cmd_status() {
  echo "Issue cache status:"
  if [ -f "$META" ]; then
    printf "  repo:   %s\n" "$(jq -r '.repo // "?"' "$META")"
    printf "  pulled: %s (%s cached)\n" \
      "$(jq -r '.pulled_at // "never"' "$META")" \
      "$(jq -r '.count // 0' "$META")"
  else
    printf "  (no cache yet — run 'make issues-pull')\n"
  fi
}

# --- dispatch ----------------------------------------------------------------
cmd="${1:-}"; shift || true
case "$cmd" in
  pull)    cmd_pull    "$@" ;;
  list)    cmd_list    "$@" ;;
  view)    cmd_view    "$@" ;;
  comment) cmd_comment "$@" ;;
  relabel) cmd_relabel "$@" ;;
  state)   cmd_state   "$@" ;;
  create)  cmd_create  "$@" ;;
  status)  cmd_status  "$@" ;;
  ""|-h|--help|help)
    sed -n '3,19p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' ;;
  *) die "unknown command '$cmd' (try: pull list view comment relabel state create status)" ;;
esac
