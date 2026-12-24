#!/usr/bin/env bash
# Live checks against the running lab. Exit 1 if any check fails, 2 if the lab is not up.
set -euo pipefail
# shellcheck source=scripts/common.sh
. "$(dirname "$0")/common.sh"

[ -s "$ADMIN_TOKEN_FILE" ] || { echo "verify: $ADMIN_TOKEN_FILE missing; run make up" >&2; exit 2; }
ADMIN=$(cat "$ADMIN_TOKEN_FILE")
pass=0 fail=0
ok()  { echo "ok    $*"; pass=$((pass + 1)); }
bad() { echo "FAIL  $*"; fail=$((fail + 1)); }
check() { local what=$1; shift; if "$@"; then ok "$what"; else bad "$what"; fi; }

health=$(curl -sS --cacert "$CA" "$ADDR/v1/sys/health" || echo '{}')
check "sys/health answers over TLS with the lab CA" test "$(health_code)" = 200
check "Vault Enterprise 2.x" jq -e '(.enterprise == true) and (.version | startswith("2."))' <<< "$health" >/dev/null
check "unsealed, initialised" jq -e '(.sealed == false) and (.initialized == true)' <<< "$health" >/dev/null
seal=$(curl -sS --cacert "$CA" "$ADDR/v1/sys/seal-status")
check "shamir seal, 1 of 1" jq -e '.type == "shamir" and .t == 1 and .n == 1' <<< "$seal" >/dev/null
self=$(vcall "$ADMIN" GET auth/token/lookup-self)
check "admin token carries disposable-admin" jq -e '.data.policies | index("disposable-admin")' <<< "$self" >/dev/null
check "admin token is not root" jq -e '.data.policies | index("root") | not' <<< "$self" >/dev/null
check "root token removed from $INIT" jq -e 'has("root_token") | not' "$INIT" >/dev/null
caps=$(jq -n '{paths:["sys/raw/core","sys/seal","sys/generate-root/attempt","sys/replication/dr/primary/enable","sys/namespaces/retail"]}' |
  vcall "$ADMIN" POST sys/capabilities-self)
# shellcheck disable=SC2016 # $p is a jq variable
for p in sys/raw/core sys/seal sys/generate-root/attempt sys/replication/dr/primary/enable; do
  check "admin token denied on $p" jq -e --arg p "$p" '.data[$p] == ["deny"]' <<< "$caps" >/dev/null
done
check "admin token cannot delete a namespace" jq -e '.data["sys/namespaces/retail"] | index("delete") | not' <<< "$caps" >/dev/null
check "activity log enabled" jq -e '.data.enabled == "default-enabled" or .data.enabled == "enable"' \
  <<< "$(vcall "$ADMIN" GET sys/internal/counters/config)" >/dev/null
check "prometheus metrics served" test "$(vapi "$ADMIN" GET 'sys/metrics?format=prometheus' | tail -1)" = 200

clients=$(vcall "$ADMIN" GET sys/internal/counters/activity/monthly | jq -r '.data.clients // 0')
hint=""
[ "$clients" = 0 ] && hint=" (run make seed)"
echo "info  activity log this month: $clients clients$hint"
echo "verify: $pass ok, $fail failed"
[ "$fail" = 0 ]
