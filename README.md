# vault_disposable

A one-node HashiCorp Vault Enterprise 2.2.2 on Raft, with TLS, on one Mac with Podman. It exists as a target for
[vault_toolbox](https://github.com/raymonepping/vault_toolbox): something real to point `vtbx` at, filled with
synthetic numbers, and thrown away with one command.

- Container `vdsp-vault_1`, volume `vdsp-vault_data`, on `https://127.0.0.1:18880` (port in `config/defaults.conf`,
  override with `VAULT_PORT` in `.env`).
- Shamir seal, one key share. TLS from a lab CA made on first run (`.build/tls/ca.pem`).
- Audit device to `/vault/logs/audit.log`, activity log on, Prometheus metrics at `sys/metrics`.
- No root token after bootstrap: the first `make up` mints an admin token with policy `disposable-admin`
  (`vault/policies/disposable-admin.hcl`, 768h) and revokes root. When the token expires, `make reset`.

## Run it

Needs Podman, `openssl`, `jq`, `curl`, the arm64 image `hashicorp/vault-enterprise:2.2.2-ent`, and a licence as
`VAULT_LICENSE=` in `.env` (never committed, never printed).

```sh
make up        # first run: TLS, init, unseal, bootstrap; later runs: start and unseal
make seed      # synthetic namespaces, secrets and clients
make verify    # shellcheck, then 14 live checks
make show      # the vault_toolbox commands for this Vault
make down      # stop, keep the data
make reset     # destroy and up: a fresh, empty Vault
```

`make help` lists every target. `make destroy` removes the container, the volume, `.secrets/` and `.build/`.

## Synthetic numbers

`scripts/seed.sh` (or `make seed ARGS="..."`) fills the root namespace and each child namespace with:

| What | Default | Counts in the activity log as |
| --- | --- | --- |
| KV v2 secrets at `kv/app/secret-NN` | 10 | nothing (data) |
| userpass users `user-NN`, each logs in and reads a secret | 5 | entity clients |
| AppRole roles `app-NN`, each logs in and reads a secret | 3 | entity clients |
| orphan tokens from token role `seed-svc`, one policy `seed-svc-NN` each | 2 | non-entity clients |

```sh
make seed ARGS="--users 20 --apps 5 --tokens 3 --secrets 25 --namespaces 'retail logistics finance'"
```

Defaults: namespaces `retail` and `logistics`, N from 0 to 99. Names are fixed, so a rerun with the same numbers
adds no clients this month; raise a number to add some. Passwords and secret values are random and kept nowhere.
The script ends with the activity log's own count:

```text
seed: expected this month (at least): 24 entity clients, 6 non-entity clients
seed: activity log now: 31 clients (24 entity, 7 non-entity)
```

The extra non-entity client is the admin token.

Vault keeps new clients in memory before it writes them to storage: wait about ten minutes after a seed before
`make down`, or the count drops back (measured in `docs/STATE.md`).

## With vault_toolbox

```sh
vtbx add disposable --addr https://127.0.0.1:18880 --ca ../vault_disposable/.build/tls/ca.pem
VAULT_TOKEN="$(cat ../vault_disposable/.secrets/admin-token)" vtbx reader disposable
vtbx check disposable
```

`make show` prints these with absolute paths. The admin policy holds what `vtbx reader` needs to write its
policy and token role and mint the reader token; nothing more than the seed and that.

## Files

- `config/defaults.conf`: prefix, image, port.
- `vault/vault.hcl.tmpl`: server config. `vault/policies/disposable-admin.hcl`: the admin policy.
- `scripts/vault.sh`: up, down, destroy, status. `scripts/seed.sh`: synthetic numbers. `scripts/verify.sh`: live checks.
- `.secrets/` (0700, git-ignored): `init.json` (the key share), `admin-token`, `tls/` keys.
