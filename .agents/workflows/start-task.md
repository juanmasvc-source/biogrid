---
description: Load project context, inspect working tree, and present a short plan for maintainer approval before editing.
---

# Workflow: `/start-task`

Run this checklist at the start of every task before editing files or running mutating commands.

1. **Check repository status:** If Git is initialized, check `git status` and current branch for uncommitted changes.
2. **Load core context:**
   - Read `AGENTS.md` and `docs/STATE.md`.
   - Read the relevant sections of `CONTEXT.md`, `docs/GAPS.md`, `docs/ARCHITECTURE.md`, and `docs/decisions/`.
3. **Summarize context for the maintainer:**
   - State the current internal phase (`Foundation`, `MVP`, `Field test`, `Pilot`, or `Scale`) and active state.
   - List related `GAP-xxx` IDs and relevant ADRs (e.g., `ADR-0000`, `ADR-0001`).
   - Flag any blockers, missing evidence, or open decisions.
4. **Propose a short plan:**
   - Present a concise, step-by-step plan in plain language (files to create/edit and verification steps).
   - **Stop and wait for explicit maintainer approval** before creating/editing files or running mutating commands.
