#!/usr/bin/env bash
# Fill vault_disposable with synthetic numbers: namespaces, mounts, policies,
# KV secrets, and clients of all three kinds the activity log counts:
#   entity clients      userpass users and AppRole apps that log in and read a secret
#   non-entity clients  orphan tokens from a token role, one policy set each
# Usage: seed.sh [--users N] [--apps N] [--tokens N] [--secrets N] [--namespaces "a b"]
# Defaults: 5 users, 3 apps, 2 tokens, 10 secrets, namespaces "retail logistics"
# (plus the root namespace). N is 0 to 99. Names are fixed (user-01, app-01,
# svc-01), so a rerun adds nothing new this month; raise N to add clients.
# Uses the admin token in .secrets/admin-token. Exit 2 usage error, 1 failure.
set -euo pipefail
# shellcheck source=scripts/common.sh
. "$(dirname "$0")/common.sh"

USERS=5 APPS=3 TOKENS=2 SECRETS=10 NAMESPACES="retail logistics"
usage() { echo "usage: seed.sh [--users N] [--apps N] [--tokens N] [--secrets N] [--namespaces \"a b\"]" >&2; exit 2; }
num() { [[ $2 =~ ^[0-9]{1,2}$ ]] || { echo "seed: $1 needs a number from 0 to 99" >&2; exit 2; }; }
while [ $# -gt 0 ]; do
  [ $# -ge 2 ] || usage
  case $1 in
    --users) num "$1" "$2"; USERS=$((10#$2)) ;;
    --apps) num "$1" "$2"; APPS=$((10#$2)) ;;
    --tokens) num "$1" "$2"; TOKENS=$((10#$2)) ;;
    --secrets) num "$1" "$2"; SECRETS=$((10#$2)) ;;
    --namespaces) NAMESPACES=$2 ;;
    *) usage ;;
  esac
  shift 2
done
read -ra NS_LIST <<< "$NAMESPACES"
for ns in "${NS_LIST[@]}"; do
  [[ $ns =~ ^[a-z][a-z0-9_-]{0,30}$ ]] || { echo "seed: namespace '$ns' must be lowercase letters, digits, - or _" >&2; exit 2; }
done
[ -s "$ADMIN_TOKEN_FILE" ] || { echo "seed: $ADMIN_TOKEN_FILE missing; run make up first" >&2; exit 2; }
[ "$(health_code)" = 200 ] || { echo "seed: Vault at $ADDR is not active; run make up first" >&2; exit 2; }
ADMIN=$(cat "$ADMIN_TOKEN_FILE")

code_of() { local out; out=$(vapi "$@") || return 1; echo "${out##*$'\n'}"; }
synthetic() { openssl rand -hex 16; }
APP_POLICY='path "kv/data/app/*" { capabilities = ["read"] }
path "kv/metadata/app/*" { capabilities = ["list"] }'

# use TOKEN NS: one authenticated read, so the activity log counts the client.
use() { vcall "$1" GET kv/data/app/secret-01 "$2" >/dev/null; }

seed_ns() {
  local ns=$1 i n tok pw rid sid label=${1:-root}
  if [ -n "$ns" ] && [ "$(code_of "$ADMIN" GET "sys/namespaces/$ns")" != 200 ]; then
    vcall "$ADMIN" POST "sys/namespaces/$ns" < /dev/null >/dev/null
  fi
  vcall "$ADMIN" GET sys/mounts "$ns" | jq -e '.data["kv/"]' >/dev/null ||
    jq -n '{type:"kv", options:{version:"2"}}' | vcall "$ADMIN" POST sys/mounts/kv "$ns" >/dev/null
  for m in userpass approle; do
    vcall "$ADMIN" GET sys/auth "$ns" | jq -e --arg m "$m/" '.data[$m]' >/dev/null ||
      jq -n --arg t "$m" '{type:$t}' | vcall "$ADMIN" POST "sys/auth/$m" "$ns" >/dev/null
  done
  jq -n --arg p "$APP_POLICY" '{policy:$p}' | vcall "$ADMIN" PUT sys/policies/acl/seed-app "$ns" >/dev/null

  # A new KV v2 mount takes a moment before it accepts writes: wait on the first one.
  for i in $(seq 1 "$SECRETS"); do
    n=$(printf '%02d' "$i")
    local body
    body=$(jq -n --arg v "$(synthetic)" '{data:{value:$v, synthetic:"true"}}')
    if [ "$i" = 1 ]; then
      local try
      for try in $(seq 1 20); do
        [ "$(printf '%s' "$body" | code_of "$ADMIN" POST "kv/data/app/secret-$n" "$ns")" = 200 ] && break
        [ "$try" = 20 ] && die "seed: $label kv/ never accepted a write"
        sleep 0.5
      done
    else
      printf '%s' "$body" | vcall "$ADMIN" POST "kv/data/app/secret-$n" "$ns" >/dev/null
    fi
  done

  for i in $(seq 1 "$USERS"); do
    n=$(printf '%02d' "$i"); pw=$(synthetic)
    jq -n --arg p "$pw" '{password:$p, token_policies:"seed-app", token_ttl:"1h"}' |
      vcall "$ADMIN" POST "auth/userpass/users/user-$n" "$ns" >/dev/null
    tok=$(jq -n --arg p "$pw" '{password:$p}' | vcall "" POST "auth/userpass/login/user-$n" "$ns" | jq -r .auth.client_token)
    use "$tok" "$ns"
  done

  for i in $(seq 1 "$APPS"); do
    n=$(printf '%02d' "$i")
    jq -n '{token_policies:["seed-app"], token_ttl:"1h", secret_id_num_uses:1, secret_id_ttl:"10m"}' |
      vcall "$ADMIN" POST "auth/approle/role/app-$n" "$ns" >/dev/null
    rid=$(vcall "$ADMIN" GET "auth/approle/role/app-$n/role-id" "$ns" | jq -r .data.role_id)
    sid=$(vcall "$ADMIN" POST "auth/approle/role/app-$n/secret-id" "$ns" < /dev/null | jq -r .data.secret_id)
    tok=$(jq -n --arg r "$rid" --arg s "$sid" '{role_id:$r, secret_id:$s}' | vcall "" POST auth/approle/login "$ns" | jq -r .auth.client_token)
    use "$tok" "$ns"
  done

  if [ "$TOKENS" -gt 0 ]; then
    jq -n '{allowed_policies_glob:["seed-svc-*"], orphan:true, renewable:false, token_explicit_max_ttl:"1h"}' |
      vcall "$ADMIN" POST auth/token/roles/seed-svc "$ns" >/dev/null
  fi
  for i in $(seq 1 "$TOKENS"); do
    n=$(printf '%02d' "$i")
    # Non-entity tokens count once per namespace and policy set: one policy per token.
    jq -n --arg p "$APP_POLICY" '{policy:$p}' | vcall "$ADMIN" PUT "sys/policies/acl/seed-svc-$n" "$ns" >/dev/null
    tok=$(jq -n --arg p "seed-svc-$n" --arg d "svc-$n" '{policies:[$p], display_name:$d}' |
      vcall "$ADMIN" POST auth/token/create/seed-svc "$ns" | jq -r .auth.client_token)
    use "$tok" "$ns"
  done
  echo "seed: $label: $SECRETS secrets, $USERS users, $APPS apps, $TOKENS tokens"
}

seed_ns ""
for ns in "${NS_LIST[@]}"; do seed_ns "$ns"; done

total=$(( ${#NS_LIST[@]} + 1 ))
echo "seed: expected this month (at least): $(( (USERS + APPS) * total )) entity clients, $(( TOKENS * total )) non-entity clients"
vcall "$ADMIN" GET sys/internal/counters/activity/monthly | jq -r \
  '.data | "seed: activity log now: \(.clients // 0) clients (\(.entity_clients // 0) entity, \(.non_entity_clients // 0) non-entity)"'
