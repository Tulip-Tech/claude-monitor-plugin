#!/bin/sh
# Started detached by session-start.sh while a pairing code is open: collects the credential as soon as the device's
# owner confirms it at /pair, so the next session reports. Ends when paired, when the code is over (expired or
# declined), or after about 11 minutes. One per device (pair.lock); never prints anything.
. "$(dirname "$0")/lib.sh"
DATA=${1:?}
mkdir "$DATA/pair.lock" 2>/dev/null || exit 0
trap 'rmdir "$DATA/pair.lock" 2>/dev/null' EXIT
i=0
while [ $i -lt 220 ]; do
  sleep "${PAIR_POLL_INTERVAL:-3}"
  pair_poll "$DATA" 5
  [ $? = 1 ] || exit 0
  i=$((i + 1))
done
