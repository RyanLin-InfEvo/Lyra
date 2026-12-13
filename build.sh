#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
#
# SPDX-License-Identifier: AGPL-3.0-or-later

# Root build wrapper script for Lyra
# Ensures compilation is always executed inside the Nix environment

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
printf -v CORE_DIR_Q '%q' "${SCRIPT_DIR}/core"
ARGS=""
if [ "$#" -gt 0 ]; then
    printf -v ARGS ' %q' "$@"
fi
nix-shell "${SCRIPT_DIR}/core/shell.nix" --run "cd ${CORE_DIR_Q} && ./build.sh${ARGS}"
