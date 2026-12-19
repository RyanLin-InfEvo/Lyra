<!--
SPDX-FileCopyrightText: 2026 Tzu-Ting Lin

SPDX-License-Identifier: AGPL-3.0-or-later
-->
# Lyra Technical Quick Reference

Single index for repo commands and pointers. Governance, git/worktree, delegation, and audit rules live in [GEMINI.md](../GEMINI.md).

## Commands (Nix Wrappers)
Root scripts invoke `nix-shell` automatically; for custom commands use `nix-shell core/shell.nix --run "..."` or `nix-shell ui/shell.nix --run "..."`.
- **Core build:** `./build.sh`
- **Core Python integration tests:** `./test.sh` (single module: `nix-shell core/shell.nix --run "PYTHONPATH=core/tests python -m unittest core/tests/test_<name>.py"`)
- **C++ format:** `clang-format -i <file>`
- **Flutter UI:** `./flutter.sh run -d linux` | `pub get` | `analyze` | `test` | `format lib/ test/`

## Mandatory Pointers
- **Adding C++ sources:** Register every new `.cpp` in `core/CMakeLists.txt` (`add_library(lyra_core ...)`).
- **C++ / DB / FFI / tests:** Read [.agents/skills/lyra-cpp-core/SKILL.md](skills/lyra-cpp-core/SKILL.md).
- **Flutter UI / design system:** Read [.agents/skills/lyra-flutter-ui/SKILL.md](skills/lyra-flutter-ui/SKILL.md) and [.agents/skills/apple-design/SKILL.md](skills/apple-design/SKILL.md).
- **Architecture & schema:** Read [CONTEXT.md](../CONTEXT.md).
