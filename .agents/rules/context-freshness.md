---
trigger: always_on
description: Event-driven context freshness and repository discipline
---

# Rule: Context Freshness & Repository Discipline

**Activation:** Always active (event-driven on every task start and task completion).

## 1. Before Starting Any Task
- Read `AGENTS.md` and `docs/STATE.md`.
- Read the sections of `docs/GAPS.md` and `docs/ARCHITECTURE.md` relevant to the task.
- Treat the maintainer as working **solo**: do not assume other reviewers or collaborators. Every significant decision requires explicit maintainer approval.

## 2. Before Marking Any Task Done
A task is **not done** until all applicable updates below are complete:
- Update `docs/STATE.md` (completed work, active state, blockers, next steps, and current date).
- Update `CHANGELOG.md` under `[Unreleased]`.
- If a gap's status changes, update `docs/GAPS.md` — **only with real evidence**; never close a gap without verified evidence and never renumber IDs.
- If a new AI tool or usage category is introduced, update `docs/AI-USE.md`.
- If a significant technical, data, security, or privacy decision is made, create a new ADR in `docs/decisions/` with `Status: Proposed` until approved by the maintainer.

## 3. Naming Convention
- Reserve `Phase 1`, `Phase 2`, and `Phase 3` **exclusively** for Global Sustainability Challenge (GSC) competition stages.
- Use **Foundation**, **MVP**, **Field test**, **Pilot**, and **Scale** for internal project phases.

## 4. Data Integrity
- Never invent statistics, partners, interviews, quotes, citations, or test results.
- The team is in GSC Phase 2 (confirmed by the maintainer on 2026-12-28). Never claim a later stage before official results are announced.

## 5. Public Repository Safety
- Never commit secrets, tokens, real `.env` files, personal data (names, emails, phones), real user/kitchen coordinates, or anything from `inputs/`.
- Never run `git push`, create a remote repository, or publish anything without explicit maintainer confirmation.
