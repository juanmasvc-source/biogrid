---
description: Verify deliverables, update project context files, check public-repo safety, and prepare a Conventional Commit without pushing.
---

# Workflow: `/finish-task`

Run this checklist before declaring any task done.

1. **Verify deliverables:**
   - Run tests, lint, and typecheck commands if configured (MVP onward); for documentation tasks, check formatting and internal links.
2. **Update living context:**
   - Update `docs/STATE.md` (completed items, status, blockers, next steps, current date).
   - Update `CHANGELOG.md` under `[Unreleased]`.
   - Update `docs/GAPS.md` if real evidence changes a gap's status (never close without evidence; never renumber IDs).
   - Update `docs/AI-USE.md` if any new AI tool or usage category was used.
   - Create or update an ADR in `docs/decisions/` (`Status: Proposed` until approved by the maintainer) if a significant technical decision was made.
3. **Public-repo & integrity check:**
   - Confirm zero secrets, real `.env` files, personal data, real coordinates, or `inputs/` content.
   - Confirm `Phase 1/2/3` is used only for GSC competition stages and internal phases use `Foundation / MVP / Field test / Pilot / Scale`.
4. **Prepare commit (no push):**
   - Propose a concise English Conventional Commit message (e.g., `docs(gaps): ...`, `feat(dispatch): ...`).
   - **Stop and wait for maintainer confirmation.** Never run `git push` or create remotes without explicit approval.
