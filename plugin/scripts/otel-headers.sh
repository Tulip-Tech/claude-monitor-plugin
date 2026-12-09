#!/bin/sh
# otelHeadersHelper: authenticates Claude Code's telemetry export with this device's monitoring credential, only
# while the company's Claude organization is in use (a personal plan's export then has no credential and is refused).
DATA=$(cd "$(dirname "$0")/.." && pwd)
. "$DATA/bin/lib.sh" 2>/dev/null
if grep -qx 'EXCLUDED=1' "$DATA/guard-policy" 2>/dev/null || [ "$(scope_now "$DATA")" != company ]; then
  printf '{}\n'
else
  printf '{"Authorization":"Bearer %s"}\n' "$(cat "$DATA/token")"
fi
