# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.1.0] - 2026-12-24

### Added

- One-node Vault Enterprise 2.2.2 on Raft with TLS, Shamir 1/1, audit device, activity log, Prometheus metrics.
- Bootstrap: admin token with policy `disposable-admin`, root token revoked.
- `scripts/seed.sh`: synthetic namespaces, KV secrets, entity and non-entity clients.
- `scripts/verify.sh`: live checks. `make show`: vault_toolbox commands.
