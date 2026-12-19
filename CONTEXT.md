<!--
SPDX-FileCopyrightText: 2026 Tzu-Ting Lin

SPDX-License-Identifier: AGPL-3.0-or-later
-->
# Lyra Project Context & Architecture

Personal, offline-first music asset management system built for long-term auditability, reproducibility, and data integrity.

## 1. Core Philosophy
- **Content over Container:** Assets are identified by the cryptographic hash of their decoded PCM audio stream, not filenames, tags, or folders.
- **CAS Storage:** Files live under `/objects/<2>/<2>/<full-hash>.<ext>` (single-instance, zero duplication).
- **DB as Source of Truth:** Metadata lives strictly in SQLite; original audio files are never tag-mutated.
- **Immutability:** Objects in storage are read-only; updates write new objects.

## 2. Repository Map & Layers
| Path | Responsibility |
| :--- | :--- |
| `core/include/lyra_c_api.h` | Stable `extern "C"` JSON FFI boundary |
| `core/src/router.cpp` | Composition root & JSON `command` dispatcher |
| `core/src/cli/` | `lyra-cli` entry point, command parser, interactive REPL |
| `core/src/handlers/` | Payload validation (`JsonValidator`), DTO mapping, UUIDv4, route registration |
| `core/src/models/` | POD domain structs |
| `core/src/services/` | `SqliteDatabaseContext` (WAL, thread-local connections, nested `SAVEPOINT`s) |
| `core/src/services/repositories/` | SQLite DAOs via `SQLiteCpp` |
| `core/src/utils/` | JSON validation, SHA-256, UUIDs |
| `core/tests/` | C++ unit tests & Python FFI integration tests |
| `ui/lib/`, `ui/test/` | Flutter presentation layer (facade design system, semantic tokens, Dart FFI) & tests |
| `build.sh`, `test.sh`, `flutter.sh` | Root Nix-shell wrapper scripts |
| `.agents/` | `AGENTS.md`, `skills/` (`lyra-cpp-core`, `lyra-flutter-ui`, `apple-design`), `plugins/` (`lyra-auditor`, etc.) |
| `.worktrees/` | Isolated feature branch worktrees |
| `docs/` | `README.md`, `00_overview/Lyra_Design_Document.md`, `adr/`, `api/core_api_reference.md`, `database/`, `features/`, `guidelines/`, `archive/drafts/` |

## 3. SQLite Schema (source of truth: `core/src/services/database_context.cpp`)
- **Entity:** Base UUID-to-type table (`'track'`, `'album'`, `'artist'`, `'work'`, `'playlist'`, `'tag'`).
- **Domain Entities (inherit `Entity.id`):** `Artist`, `Work`, `Album`, `Track` (references `work_id` and `Audio.pcm_hash`), `Playlist`, `Tag`.
- **Audio / Asset (CAS):** `Audio` (`pcm_hash` PK, acoustic metrics, and `parent_hash` FK implementing **Single-Level Star Topology** where derived versions point directly to the root `Audio.pcm_hash`), `Asset` (`file_hash` PK, mime/type/size), linked via `Audio_Asset`.
- **Auxiliary & System:** `System_Config`, `Image`, `Text`, `Source_Data`.
- **Junction Tables:** `Track_Artist`, `Track_Album`, `Playlist_Track`, `Entity_Images`, `Entity_Tag`, `Entity_Text`.

## 4. Key Engineering Patterns
- **JSON FFI:** Call `lyra_dispatch("{\"command\": \"...\", \"params\": {...}}")`; free the returned heap string with `lyra_free_string(char*)`.
- **WAL & Thread Safety:** `PRAGMA journal_mode=WAL` with thread-local connections in `SqliteDatabaseContext`.
- **Nested Transactions:** Thread-local `tl_depth` tracks nesting — depth `0` uses `BEGIN TRANSACTION`; depth `> 0` uses `SAVEPOINT sp_<depth>` (`ROLLBACK TO` / `RELEASE`).
- **CLI & REPL:** `lyra-cli` dispatches shell args as JSON to `lyra_dispatch`; `lyra-cli interactive` runs a raw JSON REPL.

## 5. Key Docs
- [Lyra_Design_Document.md](docs/00_overview/Lyra_Design_Document.md) — Original full design draft & rationale.
- [core_api_reference.md](docs/api/core_api_reference.md) — Authoritative FFI JSON commands, params, responses, and error codes.
- [Lyra_Design_Document_AI.md.old](docs/archive/drafts/Lyra_Design_Document_AI.md.old) — Archived draft summary (superseded by live schema and API docs).
