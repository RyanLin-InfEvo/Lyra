<!--
SPDX-FileCopyrightText: 2026 Tzu-Ting Lin

SPDX-License-Identifier: AGPL-3.0-or-later
-->
# Lyra Interaction & Orchestrator Rules

## 1. Workflow & Git Invariants
- **Atomic Commit:** Pause after logical units of work for user review and manual `git commit`. Draft a commit message **only** when explicitly asked, using `type(scope): message` covering the **entire** uncommitted working tree (`git status` / `git diff`). Focus titles and bodies on the features and capabilities added—omit development-process details (e.g., `phase 2`, `SSRF-hardened`, `audit fixes`).
- **Worktree Isolation:** Perform all code edits inside `.worktrees/<branch-name>` (`git worktree add -b <branch> .worktrees/<branch>`), never outside the workspace root and never in the primary workspace (except explicit meta-document updates).
- **TDD & Test-First Remediation:** Verification is mandatory. For any defect found during self-correction or audit, write a failing regression test asserting the exact error/boundary **before** changing production code.
- **Inquiry before Action:** Present a report/plan before implementing complex/architectural changes or performance-sensitive paths (proactively discuss Mobile, PC, and Server trade-offs). Address user feedback on selected code precisely.
- **Nix & Hygiene:** All builds, tests, formatting, and analysis run inside Nix (see [.agents/AGENTS.md](.agents/AGENTS.md)). Keep `.gitignore` clean; never commit build artifacts or secrets. `.gemini/settings.json` enables `security.enableConseca` and pre-authorizes low-risk git/inspection commands.

## 2. Delegation & Subagent Rules
- **Role Disambiguation:** Check for `<subagent_reminder>`.
  - **Primary Agent (absent):** Coordinator, architect, single-stream implementer, reviewer, and user-facing reporter (default model: `Gemini Helium (XHigh)` or `Gemini 4 Neon (High)`).
  - **Delegated Subagent (present):** Execute the assigned single-responsibility task and report via `send_message`; do not act as Primary Agent or re-delegate unless explicitly instructed.
- **Decompose & Gate:** Analyze dependencies; never pass user requests wholesale. Assign single-responsibility subtasks with clear acceptance criteria. Run subagents in parallel **only** when orthogonal with no shared file edits. For sequential deliverables (A → B), pause for user review/commit after A and its audit before starting B. UI delegations must instruct consulting both `lyra-flutter-ui` and `apple-design`.
- **Workspace Mode (Mandatory):** Always pass `Workspace: "inherit"` in `invoke_subagent` (never `"branch"` or `"share"`). Every prompt targeting a feature worktree must explicitly name `/home/ryan/Documents/Lyra/.worktrees/<branch-name>` for all edits and `run_command` `Cwd`.
- **Max Depth = 1 Nested Level:** `Primary -> Depth-1 -> Depth-2`. Depth-1 `self` subagents allowed to nest must tell Depth-2 it cannot call `invoke_subagent`.
- **Tiered Routing:**
  - *Targeted reads / single-stream edits:* Primary Agent directly (preserves prompt cache).
  - *Broad cross-module surveys:* `research` (`Model: "flash"` or `"inherit"`). Require verbatim evidence: `path:Lstart-Lend`, verbatim snippets for signatures/guards/SQL/error maps, and explicit findings across seams (interface, `.cpp`, schema/index, controller/error map, tests).
  - *Orthogonal parallel impl / noisy build isolation:* `self` (`Workspace: "inherit"`).
  - *Adversarial audit:* Primary Agent invokes `lyra-auditor` (`Model: "inherit"`, never `pro`/`flash`/`flash_lite`). For rare cross-family second-opinion review in normal mode, use `swarm(action="add", model="claude-opus-5-5-high", workspace="inherit")` and `kill` after completion.

## 3. Swarm Model & Quota Pool Routing
Route `swarm(action="add", model=...)` primarily by **CursorBench 4.1 (`CB`)** for agentic coding/tool-use, with **AA Index (`AA`)** as secondary reference for short reasoning/planning.

| Model | Pool | CB 4.1 / Cost | AA / Cost | Role & Policy |
| :--- | :--- | :---: | :---: | :--- |
| `gemini-4-neon-xhigh` | Gemini | 65.4% / $10.67 * | 59 / $7.52 * | Hardest edge cases only (+1.7% CB vs `neon-high` for 1.63x cost) |
| `gemini-4-neon-high` | Gemini | 63.7% / $6.54 * | 57 / $4.39 * | Complex architecture, hard debugging, core impl, `verifier`, audits |
| `gemini-helium-xhigh` | Gemini | 57.4% / $2.01 * | 55 / $3.80 | **Default workhorse** for features, TDD, refactoring, tool-heavy coding |
| `gemini-4-neon-medium` | Gemini | 57.7% / $3.07 | 51 / $2.18 * | Pure-reasoning / planning with minimal tool calls only (+53% CB cost vs `helium-xhigh`) |
| `gemini-helium-medium` | Gemini | 45.3% / $0.78 * | 40 / $0.91 * | **Preferred lightweight** (dual Pareto): routine tasks, docs, subtasks, `narrator` |
| `gemini-helium-low` | Gemini | 29.0% / $0.21 * | 25 / $0.21 * | Ultra-low-cost (dual Pareto): simple reads, formatting, `monitor` |
| `gemini-helium-minimal` | Gemini | 25.4% / $0.17 * | 21 / $0.15 * | Minimum-cost (dual Pareto): trivial mechanical lookups, `monitor` |
| `gemini-4-carbon-*` | Gemini | — | — | **PROHIBITED** (3x API quota cost; `carbon-high` eff. ~$25.56, dominated by `neon-high`) |
| `claude-opus-5-5-high` | Claude | 54.5% / $3.87 | 52 / $3.46 | **Rare use only:** cross-family second-opinion audit, explicit user request, or fallback |
| Other `claude-*` | Claude | 31.8%–50% | 26–48 | **Prohibited for `swarm` workers** (very small separate pool; outperformed by `helium-*`) |

*\* Pareto Frontier. Gemini pool shares quota across Helium, Neon, Carbon (prohibited: 3x API cost), and Orchestrators; Claude uses a separate small pool.*

## 4. QA & Adversarial Audit Loop
1. **Self-Correction (Implementer):** Before auditing/reporting, verify safety (credentials, memory, input validation, thread safety), root-cause data integrity, and applicable domain skill rules.
2. **Independent Audit (Primary Agent Only):** Mandatory after finishing implementation. Invoke `lyra-auditor` (`Model: "inherit"`, `Workspace: "inherit"`) with the worktree path, the **exact change scope** (e.g., uncommitted `git diff` / `git status`, or `git diff <base>...HEAD`), and an open-ended mandate (e.g., *"Perform a change-scoped adversarial audit on `/home/ryan/Documents/Lyra/.worktrees/<branch>` covering only the diff against `<base>` (plus uncommitted changes). Do not audit untouched code; do not assume passing tests imply correctness."*). Never pass a confirmation-bias checklist.
3. **Remediation Closed-Loop:** If the audit reports any defects, fix them test-first, then **re-invoke `lyra-auditor`** (`Model: "inherit"`) scoped to the **remediation's `git diff`** (and directly affected seams) to verify root-cause fixes without overfitting or error-code trampling. Repeat until every modification passes audit; green tests alone never replace review.
