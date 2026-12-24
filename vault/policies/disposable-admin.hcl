# disposable-admin: what scripts/seed.sh and `vtbx reader` need, in the root
# namespace and one level of child namespaces (+/). Not root: no sys/raw,
# no seal, no generate-root, no replication, no namespace delete.

path "sys/namespaces/*" { capabilities = ["create", "read", "update", "list"] }

path "sys/mounts"     { capabilities = ["read"] }
path "sys/mounts/*"   { capabilities = ["create", "read", "update"] }
path "+/sys/mounts"   { capabilities = ["read"] }
path "+/sys/mounts/*" { capabilities = ["create", "read", "update"] }

path "sys/auth"     { capabilities = ["read"] }
path "sys/auth/*"   { capabilities = ["create", "read", "update", "sudo"] }
path "+/sys/auth"   { capabilities = ["read"] }
path "+/sys/auth/*" { capabilities = ["create", "read", "update", "sudo"] }

path "sys/policies/acl/*"   { capabilities = ["create", "read", "update", "list"] }
path "+/sys/policies/acl/*" { capabilities = ["create", "read", "update", "list"] }

# userpass users, approle roles, token roles and role-based token creation.
path "auth/*"   { capabilities = ["create", "read", "update", "list", "sudo"] }
path "+/auth/*" { capabilities = ["create", "read", "update", "list", "sudo"] }

path "kv/*"   { capabilities = ["create", "read", "update", "list"] }
path "+/kv/*" { capabilities = ["create", "read", "update", "list"] }

path "sys/capabilities-self"    { capabilities = ["update"] }
path "sys/internal/counters/*"  { capabilities = ["read"] }
path "sys/metrics"              { capabilities = ["read"] }
path "sys/license/status"       { capabilities = ["read"] }
path "sys/audit"                { capabilities = ["read", "sudo"] }

# `vault operator utilization`: writes a licence utilization snapshot and returns the bundle HashiCorp bills on.
# vtbx never calls it (it writes); the bundle is what a customer would send next to the activity export.
path "sys/utilization" { capabilities = ["update"] }
