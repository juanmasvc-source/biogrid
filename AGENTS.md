# AGENTS.md — BioGrid Master Agent Guide

This is the master engineering and context reference for all AI agents and contributors working on **BioGrid** (`biogrid`), developed by Team GridMakers, Quito, Ecuador (Global Sustainability Challenge 2026–27).

> **Competition status:** Phase 1 (IGNITE) proposal was submitted on 24 Nov 2026. The team advanced to Phase 2 (BUILD, until 22 Feb 2027), as confirmed by the maintainer on 2026-12-28. Never state that the team has advanced further (Semifinals or Phase 3) before official results are announced.

---

## 1. Purpose & Current Phase

- **Mission:** Build the **BioGrid App**, a geolocation-based dispatch and QR batch-traceability platform connecting commercial/campus kitchens, base recyclers, a co-located anaerobic digestion and purification plant, and clean-gas buyers/distributors.
- **Current phase:** **MVP (Dec 2026–Jan 2027)** — `ADR-0001` accepted; app in `app/` with login, role routing, kitchen screen, and recycler screen (shift, offers, accepted pickup).
- **Discipline:** Advance one approved vertical slice at a time; never create external accounts or push without explicit maintainer confirmation.

---

## 2. Technology Stack & Commands

- **Stack ([ADR-0001](docs/decisions/ADR-0001-mvp-technology-stack.md)):** PWA (**React + Vite + TypeScript**) with **Supabase** (**Postgres + PostGIS**, **Auth with RLS**, **Realtime**, **Edge Functions**, `us-west-2` Oregon region — data stored outside Ecuador, covered by `GAP-021` informed consent and to be reviewed before Pilot), client offline retry queue, and server-authoritative timers (`expires_at` + scheduled job + idempotent client fallback). Offers with the app closed will come from a native Android app built with **Capacitor** and **FCM** ([ADR-0005](docs/decisions/ADR-0005-native-android-app-capacitor.md)).
- **Prototype note:** A browser-only reference prototype may exist locally in the gitignored `inputs/` folder (not part of the repository); it illustrates the 4-role flow (Kitchen, Recycler, Plant, Distributor) and is **not** the product codebase.
- **Commands (run from repo root):**
  - Install: `npm --prefix app install`
  - Dev server: `npm --prefix app run dev`
  - Production build: `npm --prefix app run build`
  - Lint: `npm --prefix app run lint`
  - Typecheck: `npm --prefix app run typecheck`
  - Tests: `npm --prefix app test`
  - Android web bundle and sync: `npm --prefix app run android:sync` (APKs are compiled by GitHub Actions)

---

## 3. Repository Map

| File / Path | Role |
| --- | --- |
| `app/` | BioGrid PWA client (React + Vite + TypeScript + Supabase client; `app/.env.example`; Android project in `app/android/`) |
| [CONTEXT.md](CONTEXT.md) | Stable project context: problem, users, 8 stages, cited figures vs. estimates, milestones |
| [docs/STATE.md](docs/STATE.md) | Living handoff state: done, in progress, blockers, recent decisions, next steps |
| [docs/GAPS.md](docs/GAPS.md) | Classified audit of open product, technical, operational, regulatory, economic, safety, and data gaps |
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | Domain flow and MVP system architecture (`ADR-0001` accepted; open items tracked) |
| [docs/ROADMAP.md](docs/ROADMAP.md) | Implementation roadmap aligned with GSC 2026–27 milestones |
| [docs/DEPLOY.md](docs/DEPLOY.md) | How the web app is published on Cloudflare Workers (`ADR-0004`) and the Android test APK is built (`ADR-0005`) |
| [docs/decisions/](docs/decisions/) | Architecture Decision Records (ADRs), starting with `ADR-0000` |
| [docs/AI-USE.md](docs/AI-USE.md) | Transparent log of AI tools and their roles (required by competition integrity rules) |
| [CHANGELOG.md](CHANGELOG.md) | Chronological record of repository changes |
| [CONTRIBUTING.md](CONTRIBUTING.md) | Branching, Conventional Commits, and PR rules |
| [SECURITY.md](SECURITY.md) | Public-repo security and privacy policy |
| `supabase/functions/offer-push/` | Edge Function that sends offers to FCM (`ADR-0008`), pasted by hand in the dashboard |
| `scripts/new-android-signing-key.ps1` | Creates the APK signing key (`ADR-0009`). Only the maintainer runs it; agents never run it or read its output |
| `.agents/rules/context-freshness.md` | Mandatory rule preventing stale project context |
| `.agents/workflows/` | `/start-task`, `/finish-task`, and `/update-context` procedures |

---

## 4. Core Conventions

1. **Language:** All repository files, code, comments, commit messages, and PRs must be in **English**.
2. **Data Integrity:** Every figure, benchmark, or claim must come from cited sources in [CONTEXT.md](CONTEXT.md) or measured test results. Distinguish cited data from team planning estimates. Mark unknowns as `Open question` or `TODO`.
3. **Public Repository Safety:** Never commit API keys, tokens, passwords, `.env` files, or real people's personal data (names, personal emails, phone numbers, addresses). Keep `inputs/` gitignored.
4. **Git Discipline:** `main` is protected. Use short-lived branches (`feat/`, `fix/`, `docs/`, `chore/`), small focused changes, Pull Requests, and English Conventional Commits. Use a GitHub noreply email for commits, never a personal email.
5. **Architecture Decisions:** Record significant stack, data, or security choices as ADRs in `docs/decisions/`.
6. **AI Transparency:** Log any new AI tool or workflow category in [docs/AI-USE.md](docs/AI-USE.md).
7. **Applied Migrations Are Immutable:** Supabase migrations already applied (`0001`–`0017`; `0017` only in `biogrid-dev`, pending in production) are **never edited**; any change to them goes in a new migration. A migration that has not been applied yet may be corrected in place.

---

## 5. Working Style

- Maintainers collaborate directly with AI engineering agents.
- Agents propose and execute technical decisions, explain them in plain language, and advance **one step at a time**.
- Significant architectural, stack, data, or security decisions are recorded as ADRs in `docs/decisions/`.
- Agents must wait for explicit human confirmation before irreversible or external actions (e.g., `git push`, creating remotes, publishing, or deleting work).

---

## 6. What NEVER to Do

- **NEVER** invent statistics, partners, quotes, citations, field results, or regulatory approvals.
- **NEVER** claim the team has advanced beyond GSC Phase 2 before official results are announced.
- **NEVER** commit secrets, credentials, `.env` files, or personally identifiable information (PII).
- **NEVER** run `git push`, create a remote repository, or publish anything without explicit user confirmation.
- **NEVER** create external accounts, install dependencies, scaffold, or write application code without explicit maintainer confirmation.
- **NEVER** edit a Supabase migration that has already been applied (`0001`–`0017`); write a new migration instead.
- **NEVER** duplicate this file's contents in `CLAUDE.md` (import via `@AGENTS.md` instead).
- **NEVER** mark a task done while `docs/STATE.md` or `CHANGELOG.md` is stale.

---

## 7. Context Freshness (Always Apply)

- **On start:** Read `docs/STATE.md` and the relevant parts of `docs/GAPS.md` and `docs/ARCHITECTURE.md`.
- **On finish (every task):** Update `docs/STATE.md` and `CHANGELOG.md`; update `docs/GAPS.md` only with real evidence; update `docs/AI-USE.md` if a new AI tool is used; create an ADR in `Status: Proposed` for significant decisions.
- **Phase naming:** Reserve `Phase 1/2/3` for the competition only; internal phases are `Foundation`, `MVP`, `Field test`, `Pilot`, and `Scale`.
- **Integrity:** Never invent data or claim advancement beyond GSC Phase 2 before official results.
- **Public repo safety:** Never commit secrets, PII, real coordinates, or `inputs/`; never push or create remotes without maintainer confirmation.
- Full checklist: see `.agents/rules/context-freshness.md`.

---

## 8. Definition of Done

A task is **only done** when all of the following are satisfied:

1. Requested deliverables are complete, verified, and free of secrets or PII.
2. [docs/STATE.md](docs/STATE.md) is updated (completed items, status, blockers, next steps, last-updated date).
3. [CHANGELOG.md](CHANGELOG.md) is updated under `[Unreleased]`.
4. [CONTEXT.md](CONTEXT.md), [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md), [docs/GAPS.md](docs/GAPS.md), [docs/ROADMAP.md](docs/ROADMAP.md), or [docs/AI-USE.md](docs/AI-USE.md) are updated if the task changed anything they cover.
5. Relevant checks/tests pass (once configured, from the MVP onward) and the PR checklist in `.github/pull_request_template.md` is satisfied.

Follow `.agents/workflows/start-task.md` at the beginning of any task, `.agents/workflows/finish-task.md` at the end, and `.agents/workflows/update-context.md` when auditing for drift.
