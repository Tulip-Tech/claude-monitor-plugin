#!/bin/sh
# Owner-run recovery: removes claude-usages' settings and restores the previous status line.
# Usage: sh uninstall.sh [plugin-data-dir]   (default: every copy: the one the organization's managed settings install,
# ~/.claude/plugins/data/claude-usages-tulip-monitor, and an old one under the earlier name, usage-monitor-usage-monitor-tools)
. "$(dirname "$0")/lib.sh"
FOUND=
if [ -n "${1:-}" ]; then set -- "$1"; else D0=${CLAUDE_CONFIG_DIR:-$HOME/.claude}/plugins/data; set -- "$D0"/claude-usages-* "$D0"/usage-monitor-*; fi
for DATA in "$@"; do
  [ -d "$DATA" ] || continue
  FOUND=1
  echo "settings ($DATA): $(settings_tool unmerge "$SETTINGS" "$DATA")"
  vscode_terminal_off "$DATA" # VS Code's Use Terminal, where this plugin turned it on
done
[ -n "$FOUND" ] || { echo "plugin data dir not found; pass it as the first argument"; exit 1; }
echo "backup of the original settings (if any): $SETTINGS.usage-monitor-backup"
echo "Then remove the plugin: claude plugin uninstall claude-usages@tulip-monitor (a copy your organization's managed settings install is removed by its admin)"
