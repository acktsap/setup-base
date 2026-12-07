#!/usr/bin/env bash

set -euo pipefail

CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/tmux-ai-usage"
CLAUDE_REFRESH_SECONDS=300

read_codex_response() {
  local id="$1" deadline="$2" message response
  while (( SECONDS < deadline )); do
    IFS= read -r -t "$((deadline - SECONDS))" message || return 1
    response=$(jq -ce --argjson id "$id" 'select(.id == $id)' <<< "$message" 2>/dev/null) || continue
    printf '%s\n' "$response"
    return
  done
  return 1
}

read_codex_limits() (
  local codex rpc_dir server_pid="" deadline
  codex=$(command -v codex) || codex="$HOME/.local/bin/codex"
  [[ -x "$codex" ]] || return 1
  rpc_dir=$(mktemp -d "$1/.rpc.XXXXXX") || return 1
  trap '
    if [[ -n "$server_pid" ]]; then
      kill -KILL "$server_pid" 2>/dev/null || true
      wait "$server_pid" 2>/dev/null || true
    fi
    rm -f "$rpc_dir/request" "$rpc_dir/response"
    rmdir "$rpc_dir"
  ' EXIT
  trap 'exit 1' HUP INT TERM
  mkfifo "$rpc_dir/request" "$rpc_dir/response" || return 1

  # Bash 3 has no coprocesses. Opening both FIFOs read/write avoids blocking before the server starts.
  exec 3<>"$rpc_dir/request" 4<>"$rpc_dir/response" || return 1
  cd "$HOME" || return 1
  "$codex" app-server --listen stdio:// <"$rpc_dir/request" >"$rpc_dir/response" 2>/dev/null 3>&- 4>&- &
  server_pid=$!
  deadline=$((SECONDS + 5))

  printf '%s\n' '{"id":1,"method":"initialize","params":{"clientInfo":{"name":"tmux-usage","version":"1.0"}}}' >&3
  read_codex_response 1 "$deadline" <&4 >/dev/null || return 1
  printf '%s\n' '{"method":"initialized"}' '{"id":2,"method":"account/rateLimits/read"}' >&3
  read_codex_response 2 "$deadline" <&4 | jq -ce '.result.rateLimits // {}'
)

cache_is_fresh() {
  local modified
  [[ -f "$1" ]] || return 1
  modified=$(stat -f %m "$1" 2>/dev/null) || modified=$(stat -c %Y "$1" 2>/dev/null) || return 1
  (( $(date +%s) - modified < $2 ))
}

with_usage_lock() (
  local lock="$1"
  shift
  umask 077
  mkdir -p "$CACHE_DIR" || return 1
  if command -v flock >/dev/null 2>&1; then
    exec 5>"$lock.lock" || return 1
    flock -n 5 || return 1
  elif command -v shlock >/dev/null 2>&1; then
    shlock -f "$lock.pid" -p "$$" || return 1
    trap 'rm -f "$lock.pid"' EXIT
  fi
  "$@"
)

refresh_codex_limits() {
  local cache="$1" limits pending
  cache_is_fresh "$cache" 60 && return 0
  # Cache failures too so each status refresh does not start a new app server.
  limits=$(read_codex_limits "$CACHE_DIR") || limits='{}'
  pending=$(mktemp "$CACHE_DIR/.codex.XXXXXX") || return 1
  if ! printf '%s\n' "$limits" >"$pending" || ! mv -f "$pending" "$cache"; then
    rm -f "$pending"
    return 1
  fi
}

cached_codex_limits() {
  local cache="$CACHE_DIR/codex.json"
  cache_is_fresh "$cache" 60 || with_usage_lock "$CACHE_DIR/codex" refresh_codex_limits "$cache" || true
  cat "$cache"
}

refresh_claude_limits() {
  local stamp="$1" claude time_limit
  cache_is_fresh "$stamp" "$CLAUDE_REFRESH_SECONDS" && return 0
  touch "$stamp" || return 1
  claude=$(command -v claude) || claude="$HOME/.local/bin/claude"
  [[ -x "$claude" ]] || return 1
  time_limit=$(command -v timeout) || time_limit=$(command -v gtimeout) || return 1
  cd "$HOME" || return 1
  "$time_limit" --kill-after=2s 12s "$claude" -p '/usage' --no-session-persistence \
    --output-format json --setting-sources user --strict-mcp-config --tools '' \
    --settings '{"disableAllHooks":true}' </dev/null >/dev/null
}

codex_usage() {
  jq -r --argjson now "$(date +%s)" '
    def window_label($fallback):
      if . == null or . == 0 then $fallback
      elif . % 10080 == 0 then "\(./10080)w"
      elif . % 1440 == 0 then "\(./1440)d"
      elif . % 60 == 0 then "\(./60)h"
      else "\(.)m"
      end;
    def current: (.resetsAt // 0) as $reset | $reset == 0 or $reset > $now;
    def window($fallback):
      select(. != null and current and (.usedPercent | type == "number"))
      | "\(.windowDurationMins | window_label($fallback)) \(.usedPercent | round)%";
    def individual:
      select(. != null and current)
      | (.used | tonumber?) as $used
      | (.limit | tonumber? | select(. > 0)) as $limit
      | ($used * 1000 / $limit | round / 10 | tostring) as $percent
      | "1mo \($percent)\(if $percent | contains(".") then "" else ".0" end)%";
    [(.primary | window("short")), (.secondary | window("long")), (.individualLimit | individual)]
    | join(" · ")
  '
}

claude_statusline_usage() {
  awk '
    /│  ctx / {
      line = $0
      usage = ""
      while (match(line, / · (5h|7d|1w|spend) [0-9]+%/)) {
        entry = substr(line, RSTART, RLENGTH)
        line = substr(line, RSTART + RLENGTH)
        sub(/^ · /, "", entry)
        usage = usage entry "\n"
      }
    }
    END { printf "%s", usage }
  '
}

cached_claude_windows() {
  jq -r --argjson refresh "$CLAUDE_REFRESH_SECONDS" '
    def reset_epoch:
      if . == null then null
      else try (sub("\\.[0-9]+"; "") | sub("\\+00:00$"; "Z") | fromdateiso8601) catch 0
      end;
    def percent($now):
      (.resets_at | reset_epoch) as $reset
      | if (.utilization | type) == "number" and ($reset == null or $reset > $now)
        then "\(.utilization | round)%" else "" end;
    now as $now
    | .cachedUsageUtilization
    | select((.fetchedAtMs | type) == "number")
    | ($now - .fetchedAtMs / 1000) as $age
    | select($age >= 0 and $age < 3600)
    | .utilization
    | [(if $age < $refresh then "fresh" else "" end),
       (.five_hour | percent($now)), (.seven_day | percent($now))]
    | join("|")
  ' "${CLAUDE_CONFIG_DIR:-$HOME}/.claude.json"
}

claude_usage() {
  local period value session="" week="" spend="" usage=""
  local stamp="$CACHE_DIR/claude.refresh" cached freshness cached_session cached_week
  while read -r period value; do
    case "$period" in
      5h) session="$value" ;;
      7d|1w) week="$value" ;;
      spend) spend="$value" ;;
    esac
  done < <(claude_statusline_usage)

  cache_is_fresh "$stamp" "$CLAUDE_REFRESH_SECONDS" ||
    with_usage_lock "$CACHE_DIR/claude" refresh_claude_limits "$stamp" 2>/dev/null || true
  cached=$(cached_claude_windows 2>/dev/null) || cached=""
  IFS='|' read -r freshness cached_session cached_week <<< "$cached"
  if [[ "$freshness" == "fresh" || -z "$session" || -z "$week" ]]; then
    session="${cached_session:-$session}"
    week="${cached_week:-$week}"
  fi

  [[ -z "$session" ]] || usage="5h $session"
  [[ -z "$week" ]] || usage="${usage:+$usage · }1w $week"
  [[ -z "$spend" ]] || usage="${usage:+$usage · }spend $spend"
  printf '%s\n' "$usage"
}

case "${1:-}" in
  codex)
    usage=$(cached_codex_limits 2>/dev/null | codex_usage 2>/dev/null) || usage=""
    printf '  #[fg=brightmagenta]Codex %s#[default]\n' "${usage:-—}"
    ;;
  claude)
    usage=$(claude_usage)
    printf '  #[fg=colour208]Claude %s#[default]\n' "${usage:-—}"
    ;;
esac
