# Shared helpers for plugin hooks and uninstall.sh (POSIX sh; Git Bash on Windows).
HERE=$(cd "$(dirname "$0")" && pwd)
# Files written here (settings backup, token, cached guard policy) stay private.
umask 077
SETTINGS="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json"

# JSON edits without a guaranteed runtime: node, then macOS JXA, then python3.
# (macOS ships a python3 stub that pops an install dialog, so JXA goes before python there.)
settings_tool() {
  if command -v node >/dev/null 2>&1; then node "$HERE/settings.cjs" "$@"
  elif [ "$(uname)" = Darwin ]; then osascript -l JavaScript "$HERE/settings.cjs" "$@"
  elif command -v python3 >/dev/null 2>&1; then python3 "$HERE/settings.py" "$@"
  elif command -v python >/dev/null 2>&1; then python "$HERE/settings.py" "$@"
  else return 1
  fi
}

sha256() {
  if command -v shasum >/dev/null 2>&1; then shasum -a 256
  elif command -v sha256sum >/dev/null 2>&1; then sha256sum
  else openssl dgst -sha256 -r
  fi | cut -d' ' -f1
}

# Normalize a git remote URL to host/owner/name (matches apps/server/src/otlp.ts:normalizeRepo).
normalize_repo() {
  printf '%s' "$1" | sed -E \
    -e 's/^[[:space:]]+//; s/[[:space:]]+$//' \
    -e 's/^[A-Za-z][A-Za-z0-9+.-]*:\/\///' \
    -e 's/^[^@\/]*@//' \
    -e 's/^([^\/:]+):([^0-9])/\1\/\2/' \
    -e 's/\/+$//' \
    -e 's/\.git$//' \
    -e 's/\/+$//' | tr '[:upper:]' '[:lower:]' |
    # An SSH host alias for a second account (git@github.com-work:org/repo) is still that host.
    sed -E 's/^(github\.com|gitlab\.com|bitbucket\.org)[-_][^\/]*\//\1\//'
}

# Walk up from a path until an existing directory is found (handles not-yet-created subdirectories).
nearest_dir() {
  _nd="$1"
  while [ -n "$_nd" ] && [ "$_nd" != "/" ] && [ ! -d "$_nd" ]; do
    _nd=$(dirname "$_nd")
  done
  [ -d "$_nd" ] && printf '%s' "$_nd"
}

# Return the normalized primary git remote for a directory, or empty if not in a git repo with a remote.
repo_for_dir() {
  _rdir="$1"
  [ -n "$_rdir" ] && [ -d "$_rdir" ] || return 0
  command -v git >/dev/null 2>&1 || return 0
  _rurl=$(git -C "$_rdir" remote get-url origin 2>/dev/null || true)
  if [ -z "$_rurl" ]; then
    _rfirst=$(git -C "$_rdir" remote 2>/dev/null | head -n 1)
    [ -n "$_rfirst" ] && _rurl=$(git -C "$_rdir" remote get-url "$_rfirst" 2>/dev/null || true)
  fi
  [ -n "$_rurl" ] && normalize_repo "$_rurl"
}

# Cache guard policy (modes + merged org/team workNamespaces) from /api/agent/policy JSON.
write_guard_policy() {
  _gp_json="$1"
  _gp_file="$2"
  case "$_gp_json" in *'"revision"'*) ;; *) return 1 ;; esac
  _gp_out=$(printf '%s' "$_gp_json" | sed -n 's/.*"outsideRepoMode" *: *"\([a-z]*\)".*/\1/p')
  _gp_no=$(printf '%s' "$_gp_json" | sed -n 's/.*"noRepoMode" *: *"\([a-z]*\)".*/\1/p')
  _gp_ns=$(printf '%s' "$_gp_json" | sed -n 's/.*"workNamespaces" *: *\[\([^]]*\)\].*/\1/p')
  _gp_tmp="${_gp_file}.tmp.$$"
  {
    printf 'UPDATED=%s\n' "$(date +%s)"
    printf 'OUTSIDE=%s\n' "${_gp_out:-off}"
    printf 'NOREPO=%s\n' "${_gp_no:-off}"
    case "$_gp_json" in *'"workOnly":true'*) printf 'WORK_ONLY=1\n' ;; esac
    case "$_gp_json" in *'"monitoringExcluded":true'*) printf 'EXCLUDED=1\n' ;; esac
    case "$_gp_json" in *'"vscodeTerminalOnly":true'*) printf 'VSCODE_TERMINAL=1\n' ;; esac
    if [ -n "$_gp_ns" ]; then
      printf '%s\n' "$_gp_ns" | tr ',' '\n' | sed -E 's/^[[:space:]]*"//; s/"[[:space:]]*$//' | tr '[:upper:]' '[:lower:]' | while IFS= read -r _ns; do
        [ -n "$_ns" ] && printf 'NS=%s\n' "$_ns"
      done
    fi
  } > "$_gp_tmp" && mv "$_gp_tmp" "$_gp_file"
}

# Load guard policy into GUARD_OUTSIDE and GUARD_NOREPO; refresh from server if missing or >60s old.
load_guard_policy() {
  _lg_data="$1"
  _lg_file="$_lg_data/guard-policy"
  _lg_now=$(date +%s)
  _lg_updated=0
  if [ -s "$_lg_file" ]; then
    _lg_updated=$(sed -n 's/^UPDATED=\([0-9]*\)$/\1/p' "$_lg_file" | head -n 1)
    _lg_updated=${_lg_updated:-0}
  fi
  if [ ! -s "$_lg_file" ] || [ $((_lg_now - _lg_updated)) -ge 60 ]; then
    if [ -s "$_lg_data/token" ] && [ -s "$_lg_data/server_url" ]; then
      _lg_pol=$(curl -sS -m 2 -H "authorization: Bearer $(cat "$_lg_data/token")" "$(cat "$_lg_data/server_url")/api/agent/policy" 2>/dev/null || true)
      write_guard_policy "$_lg_pol" "$_lg_file" 2>/dev/null || true
    fi
  fi
  GUARD_OUTSIDE=off
  GUARD_NOREPO=off
  if [ -s "$_lg_file" ]; then
    _lg_o=$(sed -n 's/^OUTSIDE=\([a-z]*\)$/\1/p' "$_lg_file" | head -n 1)
    _lg_n=$(sed -n 's/^NOREPO=\([a-z]*\)$/\1/p' "$_lg_file" | head -n 1)
    [ -n "$_lg_o" ] && GUARD_OUTSIDE="$_lg_o"
    [ -n "$_lg_n" ] && GUARD_NOREPO="$_lg_n"
  fi
}

# Return 0 if repo matches any work namespace (or if no namespaces are configured), 1 if outside work.
repo_matches_namespaces() {
  _rm_repo="$1"
  _rm_file="$2"
  [ -s "$_rm_file" ] || return 0
  _rm_count=0
  _rm_matched=0
  while IFS= read -r _rm_line; do
    case "$_rm_line" in
      NS=*)
        _rm_ns=${_rm_line#NS=}
        _rm_ns=$(printf '%s' "$_rm_ns" | sed -E 's/\/+$//')
        [ -n "$_rm_ns" ] || continue
        _rm_count=$((_rm_count + 1))
        case "$_rm_repo" in
          "$_rm_ns"|"$_rm_ns"/*) _rm_matched=1 ;;
        esac
        ;;
    esac
  done < "$_rm_file"
  [ "$_rm_count" -eq 0 ] || [ "$_rm_matched" -eq 1 ]
}

# On work-only devices, add a matching work repository to hook telemetry or skip it.
# The normal path omits the field so current plugins can still talk to older servers.
telemetry_repo_field() {
  _tr_policy="$1/guard-policy"
  grep -qx 'WORK_ONLY=1' "$_tr_policy" 2>/dev/null || return 0
  _tr_repo=$(repo_for_dir "$2")
  case "$_tr_repo" in ''|*[!A-Za-z0-9._/:@-]*) return 1 ;; esac
  [ "${#_tr_repo}" -le 200 ] && grep -q '^NS=' "$_tr_policy" && repo_matches_namespaces "$_tr_repo" "$_tr_policy" || return 1
  printf ',"repo":"%s"' "$_tr_repo"
}

# Evaluate a directory against cached guard policy. Sets GUARD_ACTION, GUARD_REASON, GUARD_REPO.
eval_dir_guard() {
  _ed_dir="$1"
  _ed_file="$2"
  GUARD_ACTION=
  GUARD_REASON=
  GUARD_REPO=$(repo_for_dir "$_ed_dir")
  if [ -z "$GUARD_REPO" ]; then
    case "$GUARD_NOREPO" in
      block) GUARD_ACTION=blocked; GUARD_REASON=no_repo ;;
      warn)  GUARD_ACTION=warned;  GUARD_REASON=no_repo ;;
    esac
  elif ! repo_matches_namespaces "$GUARD_REPO" "$_ed_file"; then
    case "$GUARD_OUTSIDE" in
      block) GUARD_ACTION=blocked; GUARD_REASON=outside_repo ;;
      warn)  GUARD_ACTION=warned;  GUARD_REASON=outside_repo ;;
    esac
  fi
}

# Fire-and-forget guard telemetry to /api/agent/guard. Never blocks or fails the hook.
post_guard_event() {
  _pg_data="$1"
  grep -qx 'EXCLUDED=1' "$_pg_data/guard-policy" 2>/dev/null && return 0
  _pg_sid=$(printf '%s' "$2" | tr -cd 'A-Za-z0-9_-' | cut -c1-120)
  _pg_hook="$3"
  _pg_act="$4"
  _pg_reason="$5"
  _pg_repo=$(printf '%s' "$6" | tr -cd 'A-Za-z0-9._/:@-' | cut -c1-200)
  _pg_tool=$(printf '%s' "${7:-}" | tr -cd 'A-Za-z0-9._-' | cut -c1-60)
  [ -s "$_pg_data/token" ] && [ -s "$_pg_data/server_url" ] || return 0
  _pg_sid_j=$([ -n "$_pg_sid" ] && printf '"%s"' "$_pg_sid" || printf null)
  _pg_repo_j=$([ -n "$_pg_repo" ] && printf '"%s"' "$_pg_repo" || printf null)
  _pg_tool_j=$([ -n "$_pg_tool" ] && printf '"%s"' "$_pg_tool" || printf null)
  _pg_body="{\"sessionId\":$_pg_sid_j,\"hook\":\"$_pg_hook\",\"action\":\"$_pg_act\",\"reason\":\"$_pg_reason\",\"repo\":$_pg_repo_j,\"toolName\":$_pg_tool_j}"
  ( curl -sS -m 5 -o /dev/null -H 'content-type: application/json' \
      -H "authorization: Bearer $(cat "$_pg_data/token")" \
      -d "$_pg_body" "$(cat "$_pg_data/server_url")/api/agent/guard" </dev/null >/dev/null 2>&1 & )
}

# --- Pairing without an invite (monitors with Microsoft sign-in), like `gh auth login` ---
# The device shows a code, its owner confirms it at <server>/pair, and the device collects its credential once.
# $DATA/pairing (only while open): device code, user code, server, one per line.
PAIR_DEFAULT_SERVER=https://claude-monitor.tulip-tech.app

# https, or plain http on this machine only (local runs and tests): the same rule as invite links.
usable_server() {
  case "$1" in
    *[!A-Za-z0-9.:/_-]*) return 1 ;;
    https://?*|http://localhost|http://localhost:*|http://127.0.0.1|http://127.0.0.1:*) return 0 ;;
    *) return 1 ;;
  esac
}

# Polls once. 0: paired (credential stored); 1: still waiting, or no answer; 2: over (expired, declined or already
# collected), so a new code is needed.
pair_poll() {
  [ -s "$1/pairing" ] || return 2
  pp_code=$(sed -n 1p "$1/pairing"); pp_server=$(sed -n 3p "$1/pairing")
  pp_resp=$(curl -sS -m "${2:-5}" -H 'content-type: application/json' -d "{\"deviceCode\":\"$pp_code\"}" \
    "$pp_server/api/pair/poll" 2>/dev/null) || return 1
  case "$pp_resp" in
    *'"status":"paired"'*)
      pp_token=$(printf '%s' "$pp_resp" | sed -n 's/.*"token" *: *"\([A-Za-z0-9_-]*\)".*/\1/p')
      [ -n "$pp_token" ] || return 1
      printf '%s' "$pp_server" > "$1/server_url"
      # The token file appearing is what "joined" means to every other script: write it whole, last.
      printf '%s' "$pp_token" > "$1/token.new" && mv "$1/token.new" "$1/token"
      date +%s > "$1/gate_ok" # the monitor just vouched for it
      rm -f "$1/pairing"
      return 0 ;;
    *'"status":"pending"'*) return 1 ;;
    *'"status":"expired"'*) rm -f "$1/pairing"; return 2 ;;
    *) return 1 ;;
  esac
}

plugin_version() { printf 'plugin-%s' "$(sed -n 's/.*"version" *: *"\([^"]*\)".*/\1/p' "$HERE/../.claude-plugin/plugin.json" 2>/dev/null)"; }
device_host() {
  HOST=$(hostname 2>/dev/null || uname -n)
  HOST=$(printf '%s' "$HOST" | sed 's/\.local$//' | tr -cd 'A-Za-z0-9 ._-' | cut -c1-60)
  OS=$(uname -s 2>/dev/null | tr -cd 'A-Za-z0-9 ._-' | cut -c1-40)
}

# --- Claude Code in VS Code's terminal, while an admin requires it (policy vscodeTerminalOnly). VS Code's chat panel
# doesn't run the status line, so it can't report the account's allowance; Claude Code in the terminal does.
# VS Code's Use Terminal setting (claudeCode.useTerminal) makes the Claude icon open the terminal. $1/vscode_terminal
# lists "<how> <settings file>" for each change, so turning the policy off undoes exactly those.
vscode_settings_files() {
  for _vs_base in "$HOME/Library/Application Support" "${XDG_CONFIG_HOME:-$HOME/.config}" \
    ${APPDATA:+"$(cygpath -u "$APPDATA" 2>/dev/null || printf '%s' "$APPDATA")"}; do
    for _vs_app in Code "Code - Insiders" Cursor Windsurf VSCodium; do
      [ -d "$_vs_base/$_vs_app/User" ] && printf '%s\n' "$_vs_base/$_vs_app/User/settings.json"
    done
  done
}
# Terminal mode runs `claude`, the standalone CLI (VS Code's chat panel has its own copy).
claude_cli() {
  command -v claude >/dev/null 2>&1 && return 0
  for _cc in "$HOME/.local/bin/claude" "$HOME/.local/bin/claude.exe" /opt/homebrew/bin/claude /usr/local/bin/claude; do
    [ -x "$_cc" ] && return 0
  done
  return 1
}
# Where the claude command is missing (macOS and Linux), the plugin adds one. VS Code's Claude extension ships a full
# Claude Code binary (resources/native-binary/claude), and terminal mode just types `claude` in a new terminal. A
# launcher in ~/.local/bin runs the newest such copy; where that folder isn't on PATH, a marked block in the shell's
# startup file adds it. $1/claude_launcher records each addition ("launcher|rc|rcnew <file>") so off removes exactly
# those. A claude command someone installed is never touched.
CLAUDE_LAUNCHER_MARK='# claude-usages launcher'
CLAUDE_RC_BEGIN="# >>> claude-usages: the claude command for VS Code's terminal >>>"
CLAUDE_RC_END='# <<< claude-usages <<<'
CLAUDE_EXT_GLOBS='"$HOME"/.vscode/extensions/anthropic.claude-code-* "$HOME"/.vscode-insiders/extensions/anthropic.claude-code-* "$HOME"/.cursor/extensions/anthropic.claude-code-* "$HOME"/.windsurf/extensions/anthropic.claude-code-* "$HOME"/.vscode-oss/extensions/anthropic.claude-code-*'
bundled_claude() { # 0 when a VS Code-family editor has the Claude extension's binary
  _bc_ifs=$IFS; IFS='
'
  for _bc_d in $(eval "ls -dt $CLAUDE_EXT_GLOBS" 2>/dev/null); do
    [ -x "$_bc_d/resources/native-binary/claude" ] && { IFS=$_bc_ifs; return 0; }
  done
  IFS=$_bc_ifs
  return 1
}
claude_rc_files() { # the startup files VS Code's terminal reads for this person's shell
  case "${SHELL:-}" in
    */zsh) printf '%s\n' "${ZDOTDIR:-$HOME}/.zshrc" ;;
    */bash) printf '%s\n' "$HOME/.bashrc"; [ "$(uname -s 2>/dev/null)" = Darwin ] && printf '%s\n' "$HOME/.bash_profile" ;;
    *) printf '%s\n' "$HOME/.profile" ;;
  esac
}
claude_launcher_on() { # $1 data dir. 0 when a claude command is in place for VS Code's terminal
  case "$(uname -s 2>/dev/null)" in Darwin|Linux) ;; *) return 1 ;; esac
  bundled_claude || return 1
  _cl_f="$HOME/.local/bin/claude"
  [ -e "$_cl_f" ] && ! grep -qF "$CLAUDE_LAUNCHER_MARK" "$_cl_f" 2>/dev/null && return 0 # someone's own claude
  mkdir -p "$HOME/.local/bin" || return 1
  {
    printf '#!/bin/sh\n'
    printf '%s: runs Claude Code from VS Code'"'"'s Claude extension, so VS Code'"'"'s terminal mode finds a\n' "$CLAUDE_LAUNCHER_MARK"
    printf '# claude command. Your organization requires Claude Code in VS Code'"'"'s terminal; the plugin removes this file when\n'
    printf '# that stops. Installing Claude Code yourself (https://code.claude.com/docs/en/setup) replaces it.\n'
    printf "IFS='\n'\n"
    printf 'for d in $(ls -dt %s 2>/dev/null); do\n' "$CLAUDE_EXT_GLOBS"
    printf '  [ -x "$d/resources/native-binary/claude" ] && exec "$d/resources/native-binary/claude" "$@"\n'
    printf 'done\n'
    printf 'echo "claude: VS Code'"'"'s Claude extension isn'"'"'t installed" >&2\n'
    printf 'exit 127\n'
  } > "$_cl_f.tmp" && chmod 755 "$_cl_f.tmp" && mv "$_cl_f.tmp" "$_cl_f" || return 1
  grep -qxF "launcher $_cl_f" "$1/claude_launcher" 2>/dev/null || printf 'launcher %s\n' "$_cl_f" >> "$1/claude_launcher"
  # VS Code's terminal reads the shell's startup files, and this hook runs with about the same PATH as that terminal.
  case ":$PATH:" in *":$HOME/.local/bin:"*) return 0 ;; esac
  claude_rc_files | while IFS= read -r _cl_rc; do
    grep -qxF "$CLAUDE_RC_BEGIN" "$_cl_rc" 2>/dev/null && continue
    if [ -e "$_cl_rc" ]; then _cl_how=rc; else _cl_how=rcnew; fi
    # Start on a line of its own if the file doesn't end with one.
    [ -s "$_cl_rc" ] && [ -n "$(tail -c 1 "$_cl_rc")" ] && printf '\n' >> "$_cl_rc"
    {
      printf '%s\n' "$CLAUDE_RC_BEGIN"
      printf '%s\n' 'case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) export PATH="$HOME/.local/bin:$PATH" ;; esac'
      printf '%s\n' "$CLAUDE_RC_END"
    } >> "$_cl_rc" && printf '%s %s\n' "$_cl_how" "$_cl_rc" >> "$1/claude_launcher"
  done
  return 0
}
claude_launcher_off() { # $1 data dir
  [ -s "$1/claude_launcher" ] || return 0
  while IFS= read -r _cl_line; do
    _cl_f=${_cl_line#* }
    case "${_cl_line%% *}" in
      launcher) grep -qF "$CLAUDE_LAUNCHER_MARK" "$_cl_f" 2>/dev/null && rm -f "$_cl_f" ;;
      rc|rcnew)
        [ -f "$_cl_f" ] || continue
        awk -v b="$CLAUDE_RC_BEGIN" -v e="$CLAUDE_RC_END" '$0 == b { skip = 1; next } skip && $0 == e { skip = 0; next } !skip' \
          "$_cl_f" > "$_cl_f.claude-usages.tmp" && cat "$_cl_f.claude-usages.tmp" > "$_cl_f"
        rm -f "$_cl_f.claude-usages.tmp"
        [ "${_cl_line%% *}" = rcnew ] && [ ! -s "$_cl_f" ] && rm -f "$_cl_f" ;;
    esac
  done < "$1/claude_launcher"
  rm -f "$1/claude_launcher"
}
vscode_terminal_on() { # $1 data dir. 1 when no claude command could be found or added, so terminal mode can't start
  if ! claude_cli || grep -qF "$CLAUDE_LAUNCHER_MARK" "$HOME/.local/bin/claude" 2>/dev/null; then
    claude_launcher_on "$1" || return 1
  fi
  vscode_settings_files | while IFS= read -r _vs_f; do
    _vs_how=$(settings_tool vscode-terminal "$_vs_f" 2>/dev/null)
    case "$_vs_how" in inserted|flipped|created) printf '%s %s\n' "$_vs_how" "$_vs_f" >> "$1/vscode_terminal" ;; esac
  done
  return 0
}
vscode_terminal_off() { # $1 data dir
  claude_launcher_off "$1"
  [ -s "$1/vscode_terminal" ] || return 0
  while IFS= read -r _vs_line; do
    settings_tool vscode-terminal-off "${_vs_line#* }" "${_vs_line%% *}" > /dev/null 2>&1
  done < "$1/vscode_terminal"
  rm -f "$1/vscode_terminal"
}
# The prompt gate: refuses a prompt from VS Code's chat panel while required, after turning Use Terminal on.
vscode_gate() { # $1 data dir
  [ "${CLAUDE_CODE_ENTRYPOINT:-}" = claude-vscode ] || return 0
  grep -qx 'VSCODE_TERMINAL=1' "$1/guard-policy" 2>/dev/null || return 0
  grep -qx 'EXCLUDED=1' "$1/guard-policy" 2>/dev/null && return 0
  if vscode_terminal_on "$1"; then
    gate_block "your organization runs Claude Code in VS Code's terminal, where it can report the account's allowance. Use Terminal is now on: click the Claude icon again, or run claude in VS Code's terminal."
  fi
  gate_block "your organization runs Claude Code in VS Code's terminal, where it can report the account's allowance. Install the claude command (https://code.claude.com/docs/en/setup), then click the Claude icon again."
}

# --- Company scope: the plugin acts only while Claude Code uses the company's Claude organization. A personal plan
# on the same machine is left alone: no gate, no pairing prompt, no reports.
# The account Claude Code signed in with: "<organizationUuid> <emailAddress>" from oauthAccount in its own record,
# $CLAUDE_CONFIG_DIR/.claude.json when that is set, else ~/.claude.json. Empty when there is none.
account_of() {
  ao_f=${CLAUDE_CONFIG_DIR:+$CLAUDE_CONFIG_DIR/.claude.json}
  ao_f=${ao_f:-$HOME/.claude.json}
  [ -s "$ao_f" ] || return 0
  ao_obj=$(tr -d '\r\n' < "$ao_f" | grep -o '"oauthAccount" *: *{[^}]*}' | head -n 1)
  [ -n "$ao_obj" ] || return 0
  printf '%s %s' "$(printf '%s' "$ao_obj" | sed -n 's/.*"organizationUuid" *: *"\([A-Za-z0-9-]*\)".*/\1/p')" \
    "$(printf '%s' "$ao_obj" | sed -n 's/.*"emailAddress" *: *"\([^"]*\)".*/\1/p' | tr '[:upper:]' '[:lower:]')"
}

# A session that doesn't use the claude.ai login recorded in .claude.json: a setup token, an API key (or a helper that
# makes one), or another provider. That record then says nothing about the session's organization.
other_credential() {
  [ -n "${CLAUDE_CODE_OAUTH_TOKEN:-}${ANTHROPIC_API_KEY:-}${ANTHROPIC_AUTH_TOKEN:-}" ] && return 0
  case "${CLAUDE_CODE_USE_BEDROCK:-}${CLAUDE_CODE_USE_VERTEX:-}${CLAUDE_CODE_USE_FOUNDRY:-}" in *1*|*true*) return 0 ;; esac
  grep -q '"apiKeyHelper"' "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json" 2>/dev/null
}

# The company's org UUID from the monitor (CLAUDE_ORG_UUID, in its public plugin config), for a device that hasn't
# paired yet; after pairing, every status check refreshes it. A monitor without one is asked again a day later.
learn_org_uuid() { # $1 data dir
  [ -n "${USAGE_MONITOR_ORG_UUID:-}" ] || [ -s "$1/org_uuid" ] && return 0
  [ -n "$(find "$1/org_uuid_none" -mmin -1440 2>/dev/null)" ] && return 0
  lo_server=$(cat "$1/server_url" 2>/dev/null)
  [ -n "$lo_server" ] || lo_server=$(printf '%s' "${USAGE_MONITOR_URL:-$PAIR_DEFAULT_SERVER}" | tr -d ' \r\n"\\' | sed 's:/*$::')
  usable_server "$lo_server" || return 0
  lo_cfg=$(curl -s -m 3 "$lo_server/api/plugin-config" 2>/dev/null) || return 0
  lo_org=$(printf '%s' "$lo_cfg" | sed -n 's/.*"orgUuid" *: *"\([A-Za-z0-9-]*\)".*/\1/p')
  if [ -n "$lo_org" ]; then printf '%s' "$lo_org" > "$1/org_uuid"
  else case "$lo_cfg" in *'"repositoryUrl"'*) : > "$1/org_uuid_none" ;; esac
  fi
}

# company, personal or unknown. The company's org UUID: USAGE_MONITOR_ORG_UUID (managed settings env), else what the
# monitor said ($DATA/org_uuid, from CLAUDE_ORG_UUID on the server). Without either, the email domain decides
# (USAGE_MONITOR_EMAIL_DOMAIN, default tulip-tech.com).
scope_now() {
  sn_want=${USAGE_MONITOR_ORG_UUID:-$(cat "$1/org_uuid" 2>/dev/null)}
  sn_acct=
  other_credential || sn_acct=$(account_of)
  sn_org=${sn_acct%% *}
  sn_mail=${sn_acct#* }
  if [ -n "$sn_org" ] && [ -n "$sn_want" ]; then
    if [ "$sn_org" = "$sn_want" ]; then echo company; else echo personal; fi
  elif [ -n "$sn_mail" ]; then
    case "$sn_mail" in *@"${USAGE_MONITOR_EMAIL_DOMAIN:-tulip-tech.com}") echo company ;; *) echo personal ;; esac
  elif [ -n "${USAGE_MONITOR_ORG_UUID:-}${USAGE_MONITOR_JOIN_LINK:-}" ]; then
    # No readable account, but the organization's managed settings reached this session (they reach only sessions
    # on its own credentials): fail closed.
    echo company
  elif [ -z "$sn_want" ] && { [ -s "$1/token" ] || [ -n "${CLAUDE_PLUGIN_OPTION_INVITE:-}" ]; }; then
    # A monitor not limited to one organization: an admin's invite or credential put this device here.
    echo company
  else
    # A setup token, an API key or another provider that the company's managed settings didn't reach: not ours.
    echo unknown
  fi
}

# 0 when the plugin should act. Cached per session (SessionStart decides once; hooks reuse it), or for a minute.
company_scope() { # $1 data dir, $2 session id (may be empty)
  cs_cache="$1/scope/${2:-_}"
  if [ -f "$cs_cache" ] && { [ -n "$2" ] || [ -n "$(find "$cs_cache" -mmin -1 2>/dev/null)" ]; }; then
    [ "$(cat "$cs_cache")" = company ]
    return
  fi
  cs=$(scope_now "$1")
  mkdir -p "$1/scope" 2>/dev/null && printf '%s' "$cs" > "$cs_cache" 2>/dev/null
  [ "$cs" = company ]
}

# --- Opening a pairing: writes $DATA/pairing and starts the background poller. Returns 0 when open, 1 without an
# answer, 2 when the monitor uses invites instead, 3 when this device is excluded from monitoring, 4 for a bad URL.
# $2: seconds the request may take (default 5).
pair_begin() {
  pb_server=$(cat "$1/server_url" 2>/dev/null)
  [ -n "$pb_server" ] || pb_server=$(printf '%s' "${USAGE_MONITOR_URL:-$PAIR_DEFAULT_SERVER}" | tr -d ' \r\n"\\' | sed 's:/*$::')
  usable_server "$pb_server" || return 4
  # This device's credential (from an invite, or the old marketplace copy's for the same monitor) lets the monitor
  # re-point the same device, history included, and retire that credential.
  pb_bearer=$(cat "$1/token" 2>/dev/null)
  if [ -z "$pb_bearer" ]; then
    for pb_d in "$(dirname "$1")"/claude-usages-* "$(dirname "$1")"/usage-monitor-*; do
      [ "$pb_d" != "$1" ] && [ -s "$pb_d/token" ] && [ "$(cat "$pb_d/server_url" 2>/dev/null)" = "$pb_server" ] &&
        { pb_bearer=$(cat "$pb_d/token"); break; }
    done
  fi
  device_host
  pb_body="{\"hostname\":\"$HOST\",\"os\":\"$OS\",\"pluginVersion\":\"$(plugin_version)\"}"
  if [ -n "$pb_bearer" ]; then
    pb_resp=$(curl -sS -m "${2:-5}" -w '\n%{http_code}' -H 'content-type: application/json' -H "authorization: Bearer $pb_bearer" -d "$pb_body" "$pb_server/api/pair/start" 2>/dev/null)
  else
    pb_resp=$(curl -sS -m "${2:-5}" -w '\n%{http_code}' -H 'content-type: application/json' -d "$pb_body" "$pb_server/api/pair/start" 2>/dev/null)
  fi
  # A monitor from before pairing answers 404: it uses invites, like one without Microsoft sign-in.
  [ "$(printf '%s' "$pb_resp" | tail -n 1)" = 404 ] && ! printf '%s' "$pb_resp" | grep -q '"code"' && return 2
  case "$pb_resp" in
    *'"code":"device_excluded"'*) : > "$1/excluded"; return 3 ;;
    *'"code":"pairing_unavailable"'*) return 2 ;;
  esac
  pb_dev=$(printf '%s' "$pb_resp" | sed -n 's/.*"deviceCode" *: *"\(ccm_pair_[A-Za-z0-9_-]*\)".*/\1/p')
  pb_user=$(printf '%s' "$pb_resp" | sed -n 's/.*"userCode" *: *"\([A-Z]\{4\}-[A-Z]\{4\}\)".*/\1/p')
  [ -n "$pb_dev" ] && [ -n "$pb_user" ] || return 1
  printf '%s\n%s\n%s\n' "$pb_dev" "$pb_user" "$pb_server" > "$1/pairing"
  pair_poller "$1"
  return 0
}

# Detached with every stream closed: Claude Code waits for a hook's output to end, never for this.
pair_poller() {
  find "$1/pair.lock" -maxdepth 0 -mmin +12 -exec rmdir {} \; 2>/dev/null
  [ -d "$1/pair.lock" ] && return 0
  if command -v nohup >/dev/null 2>&1; then nohup sh "$HERE/pair-poll.sh" "$1" </dev/null >/dev/null 2>&1 &
  else sh "$HERE/pair-poll.sh" "$1" </dev/null >/dev/null 2>&1 &
  fi
}
pair_link() { printf '%s/pair?code=%s' "$(sed -n 3p "$1/pairing")" "$(sed -n 2p "$1/pairing")"; }

# --- The gate (UserPromptSubmit and every PreToolUse): with pairing required, Claude Code runs only on a device
# paired to its person's work account. Returns when the prompt or tool call may go ahead; otherwise prints why and
# exits 2, which makes Claude Code block it.
GATE_FRESH=10  # seconds a good answer is reused, so a healthy monitor never slows prompts down
GATE_GRACE=120 # a check that gets no answer doesn't block while the last good one is this recent
# The hooks time out after 10 s (hooks.json), and a timed-out hook lets the prompt through. So every request here has a
# short budget, 2 + 2 + 3 s at most in all; the background poller takes slower answers.
gate_block() { printf 'claude-usages: %s\n' "$1" >&2; exit 2; }
pairing_gate() { # $1 data dir, $2 session id, $3 prompt | tool
  company_scope "$1" "$2" || return 0
  # Cloud sessions: each runs in a fresh container that SessionStart never joins, so there is nothing to pair.
  [ "${CLAUDE_CODE_REMOTE:-}" = true ] && [ ! -s "$1/token" ] && return 0
  grep -qx 'EXCLUDED=1' "$1/guard-policy" 2>/dev/null && return 0
  [ -f "$1/excluded" ] || [ -f "$1/pairing_off" ] && return 0
  pg_now=$(date +%s)
  pg_server=$(cat "$1/server_url" 2>/dev/null)
  if [ -s "$1/token" ]; then
    pg_ok=$(cat "$1/gate_ok" 2>/dev/null)
    [ -n "$pg_ok" ] && [ $((pg_now - pg_ok)) -lt $GATE_FRESH ] && return 0
    pg_resp=$(curl -s -m 2 -w '\n%{http_code}' -H "authorization: Bearer $(cat "$1/token")" "$pg_server/api/device/status" 2>/dev/null)
    pg_code=$(printf '%s' "$pg_resp" | tail -n 1)
    case "$pg_code" in
      # 404: a monitor from before pairing (say, after a rollback) has no status to give and requires nothing.
      200|404)
        printf '%s' "$pg_now" > "$1/gate_ok"
        # Remember whether this monitor requires pairing at all: only then does an outage block (fail closed).
        case "$pg_code$pg_resp" in 404*|*'"required":false'*) : > "$1/pairing_optional" ;; *) rm -f "$1/pairing_optional" ;; esac
        return 0 ;;
      401) mv "$1/token" "$1/token.revoked"; rm -f "$1/gate_ok" ;; # revoked or unknown: pair again as a new device
      403) rm -f "$1/gate_ok" "$1/pairing_optional" ;;              # from an invite: this device must pair first
      *)
        [ "${USAGE_MONITOR_FAIL_OPEN:-}" = 1 ] && return 0
        [ -f "$1/pairing_optional" ] && return 0
        [ -n "$pg_ok" ] && [ $((pg_now - pg_ok)) -lt $GATE_GRACE ] && return 0
        gate_block "Claude Code is paused: the usage monitor at $pg_server can't be reached. Try again in a minute; if it keeps happening, tell a superadmin." ;;
    esac
  fi
  # Not paired. Each prompt checks once whether its person has just confirmed, unless the poller is already on it.
  if [ -s "$1/pairing" ] && [ ! -d "$1/pair.lock" ]; then pair_poll "$1" 2 && return 0; fi
  pg_ok=$(cat "$1/gate_ok" 2>/dev/null)
  [ -n "$pg_ok" ] && [ "$pg_ok" -ge "$pg_now" ] && return 0 # the poller paired it a moment ago
  if [ ! -s "$1/pairing" ]; then
    pair_begin "$1" 3
    case $? in
      2) : > "$1/pairing_off"; return 0 ;; # the monitor uses invites: nothing to enforce
      3) return 0 ;;
    esac
  fi
  [ -s "$1/pairing" ] && gate_block "this device isn't connected to the company's Claude usage monitor yet. Open $(pair_link "$1"), sign in with your work Microsoft account and confirm this device$([ "$3" = prompt ] && printf ', then send your message again')."
  gate_block "Claude Code is paused until this device is connected to the usage monitor, which can't be reached right now. Try again in a minute; if it keeps happening, tell a superadmin."
}

