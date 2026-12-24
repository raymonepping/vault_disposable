# State

## 2026-12-24: first build

Built: one-node Vault Enterprise 2.2.2 on Raft with TLS (`scripts/vault.sh`), the admin policy and root revocation
at bootstrap, `scripts/seed.sh` for synthetic clients, `scripts/verify.sh` (14 live checks), `make show` for
vault_toolbox.

Measured on 2026-12-24:

- `make up` from nothing: about 11 s to initialised and unsealed.
- `make verify`: 14 ok, 0 failed.
- `make seed` with defaults: 6.8 s; activity log 31 clients (24 entity, 7 non-entity). A rerun stays at 31.
- vault_toolbox `add`, `reader`, `check` with the admin token: healthy, 1 cluster, 1 node; this month 32 clients
  (the reader token is the 32nd).

Learned:

- `sys/init` answers `keys_base64`, not `keys_b64`.
- No bind mounts (macOS TCC under `~/Documents`): config and TLS go in with `podman cp` before the first start,
  and the container runs as `--user vault` so the copied files belong to uid 100.
- Non-entity tokens count once per namespace and policy set, so the seed gives each token its own policy and
  creates them through a token role (`allowed_policies_glob`), since a non-root parent cannot hand out policies
  it does not hold.
- Fresh activity-log clients live in memory until Vault writes them to storage. A `make down` straight after a
  seed lost them all (31 back to 1; a reseed restored them). Stopped 11 min after a seed, they survived: 32
  counted after the restart, one more than before; not investigated.

Deferred: none.
