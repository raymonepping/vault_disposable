#!/usr/bin/env bash
# One-node Vault Enterprise for vault_disposable.
# Usage: vault.sh up|down|destroy|status
#   up       create (first run: TLS, init, bootstrap) or start, then unseal
#   down     stop the container, keep the data
#   destroy  remove container, volume, .secrets/ and .build/ (everything is rebuilt by up)
#   status   container state and sys/health code
# Exit 2 usage or input error, 1 failure, else 0. Never prints a token, key or licence.
set -euo pipefail
# shellcheck source=scripts/common.sh
. "$(dirname "$0")/common.sh"

gen_tls() {
  [ -s "$CA" ] && [ -s .secrets/tls/vault.key ] && return
  mkdir -p .build/tls .secrets/tls
  chmod 700 .secrets .secrets/tls
  local ext
  ext=$(mktemp .build/tls/ext.XXXXXX)
  printf 'subjectAltName=DNS:vault-1,DNS:localhost,IP:127.0.0.1\nextendedKeyUsage=serverAuth\nkeyUsage=critical,digitalSignature\nbasicConstraints=critical,CA:FALSE\n' > "$ext"
  (umask 077
    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 825 \
      -keyout .secrets/tls/ca.key -out "$CA" -subj "/CN=vault_disposable CA" \
      -addext basicConstraints=critical,CA:TRUE -addext keyUsage=critical,keyCertSign,cRLSign 2>/dev/null
    openssl req -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes \
      -keyout .secrets/tls/vault.key -out .build/tls/vault.csr -subj "/CN=vault-1" 2>/dev/null)
  openssl x509 -req -in .build/tls/vault.csr -CA "$CA" -CAkey .secrets/tls/ca.key \
    -set_serial "0x$(openssl rand -hex 8)" -days 397 -extfile "$ext" -out .build/tls/vault.pem 2>/dev/null
  rm -f "$ext" .build/tls/vault.csr
  echo "vault: TLS CA $CA, server key in .secrets/tls/"
}

create() {
  local arch lic stage
  arch=$(podman image inspect "$VAULT_IMAGE" --format '{{.Architecture}}' 2>/dev/null) || {
    echo "vault: image $VAULT_IMAGE is not pulled (podman pull --platform linux/arm64 $VAULT_IMAGE)" >&2; exit 2; }
  [ "$arch" = arm64 ] || { echo "vault: image $VAULT_IMAGE is $arch, need arm64" >&2; exit 2; }
  lic=$(license_value || true)
  [ -n "$lic" ] || { echo "vault: VAULT_LICENSE not found in .env" >&2; exit 2; }
  gen_tls
  # -e VAULT_LICENSE with no value copies it from this process, so it is in no ps line.
  VAULT_LICENSE=$lic podman create --name "$VAULT_NAME" --hostname vault-1 --user vault \
    -p "127.0.0.1:$VAULT_PORT:8200" -v "$VOLUME:/vault/file" -e VAULT_LICENSE \
    "$VAULT_IMAGE" vault server -config=/vault/config >/dev/null
  # No bind mounts (macOS TCC blocks them under ~/Documents): copy config and TLS in.
  stage=$(mktemp -d .secrets/stage.XXXXXX)
  mkdir -p "$stage/tls"
  sed "s/__PORT__/$VAULT_PORT/" vault/vault.hcl.tmpl > "$stage/vault.hcl"
  cp .build/tls/vault.pem .secrets/tls/vault.key "$stage/tls/"
  podman cp "$stage/." "$VAULT_NAME:/vault/config/" || { rm -rf "$stage"; die "vault: copy into $VAULT_NAME failed"; }
  rm -rf "$stage"
  echo "vault: created $VAULT_NAME (volume $VOLUME)"
}

wait_for() { # wait_for CODE... : poll sys/health until it answers one of the codes
  local c
  for _ in $(seq 1 60); do
    c=$(health_code)
    for want in "$@"; do [ "$c" = "$want" ] && return 0; done
    sleep 1
  done
  die "vault: sys/health still $c after 60 s, wanted $* (podman logs $VAULT_NAME)"
}

init() {
  [ -s "$INIT" ] && return
  (umask 077; printf '{"secret_shares":1,"secret_threshold":1}' | vcall "" PUT sys/init > "$INIT")
  echo "vault: initialised, one key share in $INIT"
}

unseal() {
  [ "$(health_code)" = 503 ] || return 0
  [ -s "$INIT" ] || die "vault: sealed and $INIT is missing; run make destroy && make up"
  jq '{key: .keys_base64[0]}' "$INIT" | vcall "" PUT sys/unseal >/dev/null
  wait_for 200
  echo "vault: unsealed"
}

bootstrap() {
  [ -s "$ADMIN_TOKEN_FILE" ] && return
  local root
  root=$(jq -r '.root_token // empty' "$INIT")
  [ -n "$root" ] || die "vault: no admin token and the root token is gone; run make destroy && make up"
  if ! vcall "$root" GET sys/audit | jq -e '.data["file/"]' >/dev/null; then
    jq -n '{type:"file", options:{file_path:"/vault/logs/audit.log"}}' | vcall "$root" PUT sys/audit/file >/dev/null
  fi
  printf '{"enabled":"enable"}' | vcall "$root" POST sys/internal/counters/config >/dev/null
  jq -Rs '{policy: .}' vault/policies/disposable-admin.hcl | vcall "$root" PUT sys/policies/acl/disposable-admin >/dev/null
  (umask 077
    jq -n '{policies:["disposable-admin"], ttl:"768h", renewable:true, display_name:"disposable-admin", no_parent:true}' \
      | vcall "$root" POST auth/token/create | jq -r '.auth.client_token' > "$ADMIN_TOKEN_FILE")
  [ -s "$ADMIN_TOKEN_FILE" ] || die "vault: admin token mint failed"
  vcall "$root" POST auth/token/revoke-self < /dev/null >/dev/null
  (umask 077; jq 'del(.root_token)' "$INIT" > "$INIT.tmp" && mv "$INIT.tmp" "$INIT")
  echo "vault: bootstrap done; admin token (policy disposable-admin, 768h) in $ADMIN_TOKEN_FILE; root token revoked"
}

up() {
  if ! podman container exists "$VAULT_NAME"; then
    [ -s "$INIT" ] && die "vault: $INIT exists but $VAULT_NAME does not; run make destroy first"
    create
  fi
  [ "$(podman inspect "$VAULT_NAME" --format '{{.State.Running}}')" = true ] || podman start "$VAULT_NAME" >/dev/null
  wait_for 200 501 503
  [ "$(health_code)" = 501 ] && init
  unseal
  bootstrap
  echo "vault: $VAULT_NAME active on $ADDR (CA $CA)"
}

down() {
  podman container exists "$VAULT_NAME" && podman stop "$VAULT_NAME" >/dev/null
  echo "vault: $VAULT_NAME stopped (data kept in $VOLUME)"
}

destroy() {
  podman rm -f "$VAULT_NAME" >/dev/null 2>&1 || true
  podman volume rm -f "$VOLUME" >/dev/null 2>&1 || true
  rm -rf .secrets .build
  echo "vault: $VAULT_NAME, $VOLUME, .secrets/ and .build/ removed"
}

status() {
  local s
  s=$(podman ps -a --filter "name=^$VAULT_NAME\$" --format '{{.Status}}')
  echo "vault: $VAULT_NAME ${s:-absent}, sys/health $( [ -s "$CA" ] && health_code || echo n/a)"
}

case "${1:-}" in
  up) up ;; down) down ;; destroy) destroy ;; status) status ;;
  *) echo "usage: vault.sh up|down|destroy|status" >&2; exit 2 ;;
esac
