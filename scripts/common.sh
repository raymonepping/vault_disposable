# shellcheck shell=bash source-path=SCRIPTDIR disable=SC2034
# Sourced by every script. Loads config/defaults.conf and the VAULT_PORT override from .env.
# Never sources .env: the licence is read on demand by license_value and never printed.
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1
# shellcheck source=config/defaults.conf
. config/defaults.conf
if [ -r .env ]; then
  _port=$(sed -n 's/^\(export \)\{0,1\}VAULT_PORT=//p' .env | head -1)
  [ -n "$_port" ] && VAULT_PORT=$_port
fi
ADDR="https://127.0.0.1:$VAULT_PORT"
CA=.build/tls/ca.pem
INIT=.secrets/init.json
ADMIN_TOKEN_FILE=.secrets/admin-token

# Container name for a service: prefix, one dash, the service's dashes as underscores.
cname() { local s=$1; echo "$PREFIX-${s//-/_}"; }
VAULT_NAME=$(cname vault-1)
VOLUME=$PREFIX-vault_data

die() { echo "$*" >&2; exit 1; }

license_value() {
  [ -r .env ] || return 1
  sed -n 's/^\(export \)\{0,1\}VAULT_LICENSE=//p' .env | head -1 | sed "s/^[\"']//; s/[\"']\$//"
}

# vapi TOKEN METHOD PATH [NAMESPACE] < body
# Prints the response body, then a last line with the HTTP code. The token travels
# in a header file descriptor, never on argv. Body is read from stdin for POST/PUT.
vapi() {
  local tok=$1 method=$2 path=$3 ns=${4:-} data=()
  case $method in POST|PUT) data=(--data-binary @-) ;; esac
  curl -sS --cacert "$CA" -X "$method" -w '\n%{http_code}' \
    -H @<(printf 'X-Vault-Token: %s\n' "$tok"; [ -z "$ns" ] || printf 'X-Vault-Namespace: %s\n' "$ns") \
    "${data[@]}" "$ADDR/v1/$path"
}

# vcall: like vapi, but fails on a non-2xx code and prints only the body.
vcall() {
  local out code
  out=$(vapi "$@") || die "vault: request to $3 failed"
  code=${out##*$'\n'}
  out=${out%$'\n'*}
  case $code in 2??) printf '%s' "$out" ;;
    *) die "vault: $2 ${4:+$4/}$3 returned $code: $(printf '%s' "$out" | jq -c '.errors // .' 2>/dev/null)" ;;
  esac
}

health_code() {
  curl -s -o /dev/null -w '%{http_code}' --cacert "$CA" "$ADDR/v1/sys/health" || true
}
