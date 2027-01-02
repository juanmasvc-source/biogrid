# ROADMAP.md — BioGrid Implementation Roadmap

> **Scope & continuity:** Internal engineering, user interviews (`GAP-001`, starting December 2026), and lab outreach (`GAP-013`, in December 2026) continue **regardless of competition outcomes**. The Global Sustainability Challenge (GSC) 2026–27 milestones are in **Section B**.

---

## A. Internal Phases (Independent of Competition Results)

### 1. Foundation (Dec 2026) — *In Progress*
**Goal:** Establish a mature, public-ready repository with strict data integrity, gap audit, governance, and multi-agent context hygiene before writing any application code.

- Repository governance, public README, Apache 2.0 license, `.gitignore`, `.env.example`, `CONTRIBUTING.md`, `SECURITY.md`, PR template.
- Agent context architecture (`AGENTS.md`, `CLAUDE.md`, `CONTEXT.md`, `docs/STATE.md`, `docs/AI-USE.md`).
- Classified gap audit (see `docs/GAPS.md`), domain architecture (`docs/ARCHITECTURE.md`), roadmap (`docs/ROADMAP.md`), and ADR process (`ADR-0000`).
- Context-freshness rules and workflows (`.agents/rules/`, `.agents/workflows/`) and Git workflow setup.

### 2. MVP (Dec 2026–Jan 2027)
**Goal:** Decide the technical architecture (`ADR-0001`) and build a real-time, multi-user **BioGrid App MVP** ready for live demos and Quito field tests, while kicking off user research and lab outreach in December.

- Native Android app with Capacitor (`ADR-0005`), in order: (1) installable base app, (2) background location, (3) notifications with FCM. Parts 1 and 2 are built and passed on a real phone (2026-12-28 and 2026-12-29); part 3 is built (`ADR-0008`, 2027-01-01) and passed on a real phone on 2027-01-01. The APK has a fixed signature (`ADR-0009`), and an update over the installed app passed on a real phone on 2027-01-02. `0015` and `0016` are applied in production (2027-01-02). Next: decide which database the production app uses and whether its APK is release or debug, and set up `offer-push` in production.
- Approve `ADR-0001` (client platform, backend, database, real-time dispatch, auth/RBAC, maps, push alerts, offline strategy).
- Implement core vertical slice:
  - Kitchen tiered fill reporting (`50%`, `75%`, `80%–90%`) + one-tap quality confirmation.
  - Real-time proximity dispatch with server-authoritative timer, automatic escalation, and exhausted-queue fallback rules (`GAP-002`, `GAP-007`).
  - Recycler visual check, contamination rejection/dispute flow (`GAP-003`), and QR pickup scan (`GAP-008`).
  - Plant batch reception & weighing log.
  - Role-based auth (`GAP-009`) and field-test geolocation privacy baseline (`GAP-021`).
- Produce picture-based signage kits and **basic QR labels for field tests** *(durable tags are Pilot, `GAP-011`)*.
- Start structured user interviews (`GAP-001`) and contact a university/technical lab for bench-scale digestion (`GAP-013`) in December 2026.
- **Target verification:** Working multi-user MVP in a live demo.

### 3. Field test (Jan–Feb 2027)
**Goal:** Collect real-world operational, technical, and regulatory evidence in Quito.

- **User research & usability (`GAP-001`, `GAP-025`):** Complete structured interviews/surveys with commercial/campus kitchens, base recyclers (including smartphone/data access and hands-on Android UX testing), and commercial gas buyers.
- **Field test with 2–3 kitchens in Quito (`GAP-012`, `GAP-024`, `GAP-026` partial):** Execute under an advisor-reviewed participation notice and safety acknowledgement; measure separation quality (target `<5%` avg, `<3%` staff-separated), bin fill rate, and recycler response time (team target from proposal: `≥80%` accepted within time limit).
- **Bench-scale digestion test (`GAP-013`):** Start test with a technical lab partner by mid-January at the latest; log measured `m³ CH₄/t` and `% CH₄` from Quito kitchen organics.
- **Formal regulatory consultation (`GAP-015`):** Submit and archive formal written consultations to **ARCH** (fuels/hydrocarbons), **ARCONEL** (electricity — confirm jurisdiction), and the **Ministerio de Ambiente y Energía** (formerly MAATE) on biogas-derived clean gas delivery/sale *(official government reply is not required by 22 Feb 2027)*.
- **Initial local quotes (`GAP-018` partial):** Gather 3–5 written Ecuadorian vendor quotes to ground key CAPEX items.

### 4. Pilot (2027)
**Goal:** Validate end-to-end physical digestion (`0.5 t/day`), on-site purification, and low-pressure piped delivery (`≤500 kPa`, NTE INEN 2260 `[28]`) as a grant-funded validation unit.

- Secure host site, grant funding (`GAP-017`), municipal/environmental permits (DMQ and `Ministerio de Ambiente y Energía (formerly MAATE)` / SUIA, `GAP-016`), certified gas safety study (`GAP-020`), and full liability/accident/plant insurance (`GAP-026`).
- Replace CAPEX/OPEX estimates with full local Ecuadorian quotes (`GAP-018`), deploy durable QR tags (`GAP-011`), conduct the pilot-corridor commercial kitchen census (`GAP-022`), and finalize settlement/IESS formalization terms with recyclers (`GAP-019`).
- Sign host, recycler, and initial clean-gas buyer agreements (`GAP-012`).
- Operate the `0.5 t/day` pilot (team target: stable digester within 16 weeks, based on the 4-month start-up benchmark `[25]`), tracking month-by-month tonnes, gas yield, biol handling (`GAP-014`), and real costs.
- Quantify avoided landfill methane and biol impact (`GAP-023`).

### 5. Scale (2027–28+)
- Size a `5 t/day` unit using measured pilot data (validating gate-fee economics `GAP-017`).
- Activate Stage 8 app-based distributor dispatch once regulatory authorization is in place (`GAP-005`, `GAP-015`).
- Evaluate post-validation expansion lines:
  - Electricity (`kWh`) generation under `ARCERNNR-002/23` `[27]` *(verify; may be superseded by `ARCONEL-014/25`, with ARCONEL covering electricity)*.
  - IoT lid sensors for fill-level automation.
  - Computer-vision quality control.
  - Geographic replication to other Quito corridors and Ecuadorian cities such as Cuenca and Riobamba *(citation `[1]` to verify)*.

---

## B. Competition Milestones (GSC 2026–27)

> **Status:** GSC **Phase 1 (IGNITE)** proposal was submitted on **24 November 2026**. The team advanced to Phase 2 (BUILD, until 22 Feb 2027), as confirmed by the maintainer on 2026-12-28. The stages after Phase 2 apply only if Team GridMakers advances.

| Competition Stage | Target Date | Deliverable (per GSC Master Rules) |
| --- | --- | --- |
| **Phase 1 (IGNITE)** | Submitted 24 Nov 2026 | Single English PDF proposal (submitted) |
| **Phase 2 (BUILD)** *(current)* | **22 February 2027** cutoff | Documented field/lab testing results + live MVP demo |
| **Regional Semifinal (South America)** *(conditional)* | **March 2027** (UNESP, Brazil) | 10-minute live pitch and working demo |
| **Phase 3 (SHINE) Global Finale** *(conditional)* | **May 20–21, 2027** (Zhejiang University, Hangzhou, China) | 10–15 min presentation + live prototype + full implementation plan |
