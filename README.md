<p align="center">
  <img src="docs/assets/logo.jpg" alt="BioGrid Logo" width="180" />
</p>

# BioGrid

**Turning source-separated kitchen organic waste into clean gas through geolocation-based dispatch.**

- **Team:** Team GridMakers, Quito, Ecuador (Global Sustainability Challenge 2026–27)
- **Theme:** Sustainable Energy — Generation (waste-to-energy) | **Primary Solution Lever:** Technology
- **Competition Phase:** Phase 1 (IGNITE) proposal submitted on 24 Nov 2026; results expected mid-December 2026. Phase 2 (BUILD, until 22 Feb 2027) milestones are our working plan if we advance.
- **Repository Status:** Phase 0 (Foundation — documentation, gap audit, governance, and agent context; application stack pending `ADR-0001`)

---

## Overview

BioGrid is a circular waste-to-energy operational model coordinated by a single geolocation-based dispatch platform (**BioGrid App**). It connects commercial kitchens and university campuses, base recyclers, a co-located anaerobic digestion and purification site, and local clean-gas buyers/distributors.

### Eight Operational Stages

1. **Separation at Source:** Kitchen staff separate organic scraps into exclusive green bins guided by picture-based signage.
2. **Tiered Fill Tracking & Quality Validation:** Kitchen staff report fill levels (`50%`, `75%`, `80%–90%`) in the app and confirm with one tap that the batch is free of plastic, glass, and metal before requesting pickup.
3. **Geolocation Dispatch:** At `80%–90%`, the app sends a time-limited proximity alert to the nearest available recycler (displaying nearby bin levels for route clustering) and automatically escalates to the next closest recycler on decline or timeout.
4. **Visual Verification & QR Pickup:** The recycler visually inspects the bin surface and scans its QR code to record origin and collector custody.
5. **Centralized Reception & Weighing at Plant:** Each container is weighed on a single industrial scale at the plant entrance, linking exact mass to the QR batch record.
6. **Anaerobic Biodigestion:** Organic feedstock is digested anaerobically to produce raw biogas (CH₄) and liquid organic fertilizer (*biol*).
7. **On-Site Purification & Conditioning:** Digester and purification plant share the same site connected by pipe, filtering H₂S and moisture to produce clean gas conditioned for safe use (safety study pending, see `GAP-020`).
8. **Smart Commercial Distribution:** Clean gas is delivered to commercial users; for the pilot, delivery uses low-pressure piping (≤500 kPa, NTE INEN 2260 scope), while the app's timed proximity distributor dispatch activates once regulatory authorization is obtained.

---

## Project Status & Data Integrity

We keep a strict separation between **cited baseline data**, **planning estimates**, and **unvalidated gaps**:

- **Current status:** Phase 0 foundation only. No production application, pilot plant, signed partnerships, field test results, or revenue exist yet.
- **Pilot planning target:** 0.5 t/day of source-separated kitchen organics (165 t/year over 330 days; ≈ 15–30 kitchens), estimated to yield ≈ 8.0–12.2 t LPG-equivalent clean gas and displace ≈ 24–36 t fossil CO₂/year (planning estimates based on published literature; to be validated in Phase 2).
- **Known gaps:** Documented transparently in [docs/GAPS.md](docs/GAPS.md).

---

## Documentation

| Document | Purpose |
| --- | --- |
| [CONTEXT.md](CONTEXT.md) | Stable project context: problem, users, 8 stages, sourced figures vs. estimates, and milestones |
| [AGENTS.md](AGENTS.md) | Master engineering and context guide for AI coding agents and contributors |
| [docs/STATE.md](docs/STATE.md) | Living handoff state: completed work, active tasks, blockers, and next steps |
| [docs/GAPS.md](docs/GAPS.md) | Classified audit of open product, technical, operational, regulatory, economic, safety, and data gaps |
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | System overview and domain flow (tech stack pending `ADR-0001`) |
| [docs/ROADMAP.md](docs/ROADMAP.md) | Phase-by-phase plan aligned with GSC 2026–27 milestones |
| [docs/decisions/](docs/decisions/) | Architecture Decision Records (ADRs) |
| [docs/AI-USE.md](docs/AI-USE.md) | Transparent log of AI tools used in the project |
| [CHANGELOG.md](CHANGELOG.md) | Chronological record of repository changes |

---

## Contributing & Contact

- Please read [CONTRIBUTING.md](CONTRIBUTING.md) and [SECURITY.md](SECURITY.md) before opening a pull request.
- For questions, feedback, or partnership inquiries, please open an issue in the repository's **Issues** tab.

---

## License

Licensed under the [Apache License, Version 2.0](LICENSE).
