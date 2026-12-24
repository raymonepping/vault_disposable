#!/usr/bin/env bash
# Print the three vault_toolbox commands for this lab, with absolute paths. Prints no token.
set -euo pipefail
# shellcheck source=scripts/common.sh
. "$(dirname "$0")/common.sh"
cat <<EOT
vtbx add disposable --addr $ADDR --ca $PWD/$CA --label "vault_disposable"
VAULT_TOKEN="\$(cat $PWD/$ADMIN_TOKEN_FILE)" vtbx reader disposable
vtbx check disposable
EOT
