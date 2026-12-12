# STATE.md — BioGrid Living Handoff State

- **Last updated:** 2026-12-12
- **Current internal engineering phase:** **Foundation (Dec 2026)** — complete and published to GitHub (`main`); ready for **MVP** kickoff and `ADR-0001`.
- **Competition status:** GSC **Phase 1 (IGNITE)** proposal submitted on **24 November 2026**; results expected **mid-December 2026**. In December 2026, GSC organizers communicated that teams may continue working on prototypes before results are released — **this does NOT mean advancing to GSC Phase 2; official results remain pending**. GSC **Phase 2 (BUILD, until 22 Feb 2027)** milestones are conditional on advancing; internal development, user interviews, and lab outreach continue regardless.

---

## Completed

- **Foundation — Step 1 (Root & Governance):** Created `README.md`, `LICENSE` (Apache 2.0), `.gitignore` (ignoring `inputs/`, `.env*`, secrets, Firebase/Terraform/agent dirs), `.env.example`, `CONTRIBUTING.md`, `SECURITY.md`, `CHANGELOG.md`, `.github/pull_request_template.md`, and copied logo to `docs/assets/logo.jpg`.
- **Foundation — Step 2 (Agent Context & AI Transparency):** Created `AGENTS.md`, `CLAUDE.md`, `CONTEXT.md`, `docs/STATE.md`, and `docs/AI-USE.md` (Section 1 aligned strictly to GSC Phase 1 Slide 27 Declarations; Section 2 updated with Claude reference prototype/video script, Antigravity/Gemini from Foundation onward, and logged Gemini usage for logo, flow illustrations and animated clips).
- **Foundation — Step 3 (Gaps, Architecture, Roadmap & ADRs — revised 2026-12-12):**
  - `docs/GAPS.md`: 26 open gaps (17 High, 9 Medium, 0 Low); 14 `Must Advance` gaps with `Done when (Feb 2027)` criteria; accurate Ecuadorian regulatory institutions (`ARCH` fuels/hydrocarbons, `ARCONEL` electricity, `Ministerio de Ambiente y Energía (formerly MAATE)`); internal phase naming (`Foundation`, `MVP`, `Field test`, `Pilot`, `Scale`).
  - `docs/ARCHITECTURE.md`: 4 operational roles + future `Admin/Dispatcher` note, 8 stages, clean Mermaid state lifecycles, stack pending `ADR-0001`.
  - `docs/ROADMAP.md`: Restructured into Block A (`Internal Phases`, independent of competition) and Block B (`Competition Milestones`, conditional on advancing).
  - `docs/decisions/README.md` and `docs/decisions/ADR-0000-record-architecture-decisions.md` (`Status: Accepted`, approved by the maintainer on 2026-12-12).
  - Aligned Ecuadorian institution references in `CONTEXT.md` (lines 59, 113, 154–155) without altering cited regulation titles.
- **Foundation — Step 4 (Context-Freshness Rules & Workflows):** Created `.agents/rules/context-freshness.md` (with `trigger: always_on` frontmatter) and workflows `.agents/workflows/start-task.md`, `finish-task.md`, and `update-context.md`.
- **Foundation — Step 5 (Local Git Initialization & First Public Push, 2026-12-12):** Passed PII/secret/coordinate audit, verified `inputs/` is ignored (`.gitignore:22`), initialized local Git repository on `main` with local GitHub noreply identity, created atomic Conventional Commits, added `origin` (`https://github.com/juanmasvc-source/biogrid.git`), and completed the first public `git push -u origin main`.

---

## In Progress

- **Foundation:** Complete; `main` pushed to `origin` up to the first public push. Later commits are **local only** (not pushed).
- **MVP kickoff:** `ADR-0001` (MVP Technology Stack) drafted with `Status: Proposed`; awaiting maintainer review. No accounts created, no dependencies installed, no application code written.

---

## Blockers & Open Decisions

1. **GSC Phase 1 results (mid-December 2026):** Determines whether we formally advance to GSC Phase 2 (BUILD); internal engineering proceeds either way.
2. **Branch protection on GitHub:** Confirm `main` branch protection rules are enabled in repository settings before starting MVP PRs.
3. **Technology stack (`ADR-0001`):** Proposed (React + Vite + TypeScript PWA with Supabase, São Paulo region); requires maintainer approval before any account setup, dependency install, or application code.

---

## Recent Decisions

- **2026-12-12:** Drafted `ADR-0001` (MVP Technology Stack) as `Proposed` (not yet a decision); referenced from `docs/ARCHITECTURE.md` while items stay `Pending`.
- **2026-12-12:** Replaced remaining internal `Phase 0` / `Phase 1+` wording in `README.md`, `AGENTS.md`, and `.gitignore` with `Foundation` / `MVP`.
- **2026-12-12:** Configured `origin` remote (`https://github.com/juanmasvc-source/biogrid.git`) and completed first public push to `main` with explicit maintainer confirmation.
- **2026-12-12:** Team confirmed **Apache License 2.0** and publishing `biogrid` as a **public** repository.
- **2026-12-12:** Recorded December 2026 GSC organizer communication allowing teams to continue prototype work before Phase 1 results are released (explicitly not equivalent to advancing to Phase 2; official results remain pending).
- **2026-12-12:** Approved `ADR-0000` (Record Architecture Decisions) by the maintainer.
- **2026-12-12:** Reserved `Phase 1/2/3` strictly for GSC competition stages; standardized internal phases as `Foundation (Dec 2026)`, `MVP (Dec 2026–Jan 2027)`, `Field test (Jan–Feb 2027)`, `Pilot (2027)`, and `Scale (2027–28+)`.
- **2026-12-12:** Aligned Ecuadorian institutional references across docs (`ARCH` for fuels/hydrocarbons, `ARCONEL` for electricity, `Ministerio de Ambiente y Energía (formerly MAATE)`).
- **2026-12-11:** Adopted repository name `biogrid`, selected Apache License 2.0, gitignored `inputs/`, copied logo to `docs/assets/logo.jpg`, and enforced zero-PII public repo rules.

---

## Next Steps

1. **Maintainer review of `ADR-0001`:** Accept, amend, or reject. On acceptance: update `AGENTS.md` (stack and commands), `docs/ARCHITECTURE.md` (replace `Pending`), and `.env.example` (empty anon-key variable only).
2. **GitHub settings:** Enable `main` branch protection (require Pull Request before merging) and Private Vulnerability Reporting if desired.
3. **MVP (Dec 2026–Jan 2027):** After `ADR-0001` is accepted, scope the first vertical slice (Kitchen fill report -> dispatch offer -> Recycler accept -> QR pickup).
