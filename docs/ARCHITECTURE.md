# ARCHITECTURE.md — BioGrid Domain & System Architecture

> **Stack status:** Technology stack, backend, database, real-time transport, mapping, authentication, and hosting are **Pending `ADR-0001`** (to be decided at the start of **MVP, Dec 2026–Jan 2027**). This document covers **domain responsibilities, operational flow, state lifecycles, and reference-prototype limitations only**.

---

## 1. System Scope & Four User Roles

BioGrid coordinates a circular waste-to-energy chain through a single geolocation-based dispatch platform (**BioGrid App**) serving four operational roles:

| Role | Primary Responsibilities in the App | Physical / Operational Context |
| --- | --- | --- |
| **Kitchen (Generator)** | Select bin, report tiered fill level (`50%`, `75%`, `80%–90%`), complete one-tap contamination check (no plastic, glass, or metal), release pickup request, view pickup status and bin QR code. | Commercial kitchens, cafeterias, food courts, and university gastronomy kitchens using exclusive green bins with visual signage. |
| **Recycler (Collector)** | View nearby bin fill levels on map for route planning, receive timed proximity pickup alerts, accept or decline within time limit, perform visual surface check on arrival, scan bin QR code to record custody. | Base recyclers operating cargo tricycles or light vehicles. |
| **Plant (Operator)** | View arriving batches, scan/match QR and record exact weight on the centralized industrial scale, monitor daily digester feed vs. target (`500 kg/day` pilot target), send advance clean-gas availability notices, and trigger clean-gas dispatch. | Co-located anaerobic digestion, H₂S/moisture purification, and low-pressure storage facility. |
| **Distributor (Clean-Gas Delivery)** | View advance gas availability notices, receive timed proximity alerts (distinct sound + pop-up) when gas is ready, accept or decline within time limit, and log delivery to end customer. | Local gas distributors/providers. *(Note: activates only after regulatory authorization; Pilot uses low-pressure piped delivery `≤500 kPa`, NTE INEN 2260 `[28]`.)* |

> **Admin/Dispatcher:** future role (`GAP-002`, `GAP-009`) for handling exhausted-queue escalation fallbacks, account onboarding/RBAC administration, and dispute review.

---

## 2. Mapping the Eight Operational Stages

| Stage | Name | Domain Boundary | Primary Role(s) |
| --- | --- | --- | --- |
| **1** | Separation at Source | Physical (green bins + visual signage) | Kitchen |
| **2** | Tiered Fill Tracking & Quality Validation | BioGrid App — Generator Module | Kitchen |
| **3** | Geolocation Dispatch | BioGrid App — Collection Dispatch Engine | System -> Recycler |
| **4** | Visual Verification & QR Pickup | Physical + BioGrid App — Custody Scan | Recycler |
| **5** | Centralized Reception & Weighing at Plant | Physical (industrial scale) + BioGrid App — Plant Module | Plant (+ Recycler handoff) |
| **6** | Anaerobic Biodigestion | Physical process (CH₄ + *biol*) | Plant |
| **7** | On-Site Purification & Conditioning | Physical process (co-located, piped; H₂S & moisture removal; safety study pending `GAP-020`) | Plant |
| **8** | Smart Commercial Distribution | Pilot: low-pressure piped delivery (`≤500 kPa`). Post-authorization: BioGrid App — Clean Gas Dispatch Module | Plant -> Distributor -> Commercial Buyer |

---

## 3. Core Domain State Lifecycles

The BioGrid dispatch engine reuses the same **proximity-ranked, timer-bounded accept/decline/escalate** pattern for both inbound waste pickup (Stage 3) and outbound clean-gas distribution (Stage 8).

### 3.1 Bin (Container) Lifecycle

```mermaid
stateDiagram-v2
    state "Expired_Unaccepted (terminal until design, GAP-002)" as Expired_Unaccepted
    state "Rejected_Contaminated (terminal until design, GAP-003)" as Rejected_Contaminated

    [*] --> Filling_0: Bin registered or emptied
    Filling_0 --> Filling_50: Kitchen reports 50 percent
    Filling_50 --> Filling_75: Kitchen reports 75 percent
    Filling_75 --> Ready_80_90: Kitchen reports 80 to 90 percent and one-tap clean check
    Ready_80_90 --> Pickup_Requested: Dispatch queue created
    Pickup_Requested --> Assigned: Recycler accepts within timer
    Pickup_Requested --> Expired_Unaccepted: All candidates declined or timed out
    Assigned --> Collected: Recycler passes visual check and scans QR
    Assigned --> Rejected_Contaminated: Visual check fails
    Collected --> Filling_0: Bin emptied or swapped (GAP-006)
```

### 3.2 Pickup Request Lifecycle (Stage 3)

```mermaid
stateDiagram-v2
    state "Expired (terminal until design, GAP-002)" as Expired
    state "Cancelled_or_Reassigned (open design, GAP-003)" as Cancelled_or_Reassigned

    [*] --> Pending_Offer: Ranked by proximity to bin
    Pending_Offer --> Accepted: Current recycler accepts before timer expires
    Pending_Offer --> Escalated: Recycler declines or timer expires
    Escalated --> Pending_Offer: Next closest available recycler exists
    Escalated --> Expired: Candidate queue exhausted
    Accepted --> Collected: QR scanned at kitchen
    Accepted --> Cancelled_or_Reassigned: Failure or rejection at pickup
```

### 3.3 Waste Batch / QR Traceability Lifecycle (Stages 4–6)

```mermaid
stateDiagram-v2
    state "Disputed_Contaminated (open design, GAP-003)" as Disputed_Contaminated

    [*] --> In_Transit: QR scanned at pickup (origin, collector, timestamp)
    In_Transit --> Arrived_At_Plant: Delivered to plant entrance
    Arrived_At_Plant --> Weighed: Industrial scale mass linked to QR (tare TBD, GAP-010)
    Arrived_At_Plant --> Disputed_Contaminated: Contamination found at plant
    Weighed --> Fed_To_Digester: Loaded into digester (counts toward daily feed)
```

### 3.4 Clean Gas Batch & Distribution Lifecycle (Stage 8)

```mermaid
stateDiagram-v2
    state "Expired_Offer (terminal until design, GAP-002)" as Expired_Offer

    [*] --> Announced_ETA: Plant sends advance notice (estimated volume and ETA)
    Announced_ETA --> Ready_For_Dispatch: Gas conditioned and verified (safety checks TBD, GAP-020)
    Ready_For_Dispatch --> Piped_Delivery_Logged: Pilot mode (low-pressure pipe max 500 kPa, GAP-005)
    Ready_For_Dispatch --> Pending_Distributor_Offer: Post-authorization mode (individual or grouped, GAP-005)
    Pending_Distributor_Offer --> Accepted_By_Distributor: Distributor accepts within timer
    Pending_Distributor_Offer --> Escalated_Distributor: Declined or timed out to next closest
    Escalated_Distributor --> Pending_Distributor_Offer: Next candidate exists
    Escalated_Distributor --> Expired_Offer: Queue exhausted
    Accepted_By_Distributor --> Delivered: Delivery logged to commercial buyer
```

---

## 4. Reference Prototype Limitations (Why It Is Not the Product Base)

A local browser-only prototype (`inputs/index.html`, gitignored and excluded from this repository) was used solely to illustrate the 4-role user flow. It cannot serve as the production codebase because:

1. **Single-browser state only:** Persists data in browser `localStorage`; there is no multi-user backend or real-time synchronization between devices (`GAP-007`).
2. **No authentication or authorization:** Any user can switch freely between Kitchen, Recycler, Plant, and Distributor views (`GAP-009`).
3. **Simulated actors & schematic map:** Uses hardcoded kitchens, invented distances on a static `400×300` SVG map, and simulated auto-accept timers instead of real GPS and live availability (`GAP-004`, `GAP-007`, `GAP-021`).
4. **No background/push alerts or offline resilience:** Alerts depend on an open browser tab with `setInterval` and Web Audio API; no push notifications or offline sync queue (`GAP-007`, `GAP-008`).
5. **Missing operational edge cases:** No fallback after the candidate queue is exhausted (`GAP-002`), no contamination rejection/dispute flow (`GAP-003`), no bin tare weight or scale integration (`GAP-010`), no multi-bin route capacity (`GAP-004`), and no group-split gas dispatch (`GAP-005`).

---

## 5. Pending Technical Decisions (`ADR-0001` and Beyond)

All implementation technology choices remain **Pending `ADR-0001`** until the **MVP (Dec 2026–Jan 2027)** kickoff:

> **Proposed:** [ADR-0001](decisions/ADR-0001-mvp-technology-stack.md) (`Status: Proposed`) recommends a React + Vite + TypeScript PWA with Supabase (Postgres + PostGIS, Auth with RLS, Realtime, Edge Functions). The items below stay **Pending** until the maintainer accepts it.
- **Client platform(s):** Pending `ADR-0001` (must account for low-end Android devices, low mobile data usage, and usability for base recyclers — see `GAP-025`).
- **Backend & API layer:** Pending `ADR-0001`.
- **Database & geospatial indexing:** Pending `ADR-0001`.
- **Real-time dispatch & server-authoritative timers:** Pending `ADR-0001`.
- **Push notifications & distinct audio alerts:** Pending `ADR-0001`.
- **Authentication, RBAC & geolocation privacy:** Pending `ADR-0001`.
- **Hosting, CI/CD & observability:** Pending `ADR-0001`.
