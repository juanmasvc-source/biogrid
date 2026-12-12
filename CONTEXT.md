# CONTEXT.md — BioGrid Stable Project Context

This document captures the stable domain context, sourced baseline figures, planning estimates, operational stages, and competition milestones for **BioGrid** (Team GridMakers, Quito, Ecuador).

**Source of truth:** BioGrid Phase 1 (IGNITE) submission to the Global Sustainability Challenge (GSC) 2026–27 (submitted 24 Nov 2026), the original 8-stage operational specification, and the GSC 2026–27 Master Competition Rules.

> **Competition status:** Phase 1 (IGNITE) proposal was submitted on **24 November 2026**; results are expected **mid-December 2026**. Phase 2 (BUILD, until **22 February 2027**) milestones below are our **working plan conditioned on advancing**; engineering and project development continue regardless of competition results.

---

## 1. Problem Statement & Root Causes

Organic waste is the largest fraction of municipal solid waste in Ecuador—**55.8%** nationally `[1]` and about **53%** of the **~2,200 t/day** sent to Quito's El Inga landfill `[2]` (theoretical city-wide ceiling of **≈ 1,166 t/day** `[2]`).

- **Climate impact:** Landfilled organics decompose anaerobically and release methane, a potent greenhouse gas `[11]`. In U.S. data, food waste drives **58%** of landfill methane emissions while representing roughly a quarter of landfilled waste `[13]`.
- **Municipal cost and landfill capacity:** Quito's municipal waste service costs **USD 120–125/t** (**USD 80/t** EMASEO collection + **USD 42/t** EMGIRS transfer and disposal) `[4]`, EMGIRS disposal tariffs are **USD 30.08–43.97/t** (`USD 30.08/t` at El Inga, `USD 41.13/t` at ET Norte, `USD 43.97/t` at ET Sur; Ordenanza 090-2025) `[18]`, and El Inga is nearing its capacity limit `[3]`.
- **Energy context:** Ecuador imports **76.10%** (~76%) of its LPG `[7]`. Household 15-kg LPG cylinders are subsidized at **USD 1.65** vs. a real cost above **USD 12**, with the subsidy projected at **USD 870 M in 2025** `[5]`. For-profit food businesses pay the non-subsidized industrial LPG tariff `[14]`—**USD 1.078305/kg** incl. VAT (12 Nov–11 Dec 2026; 2026 range **USD 0.78–1.08/kg**, set monthly by EP Petroecuador) `[6]`.

### Four Root Causes
1. **No separation at source** in commercial kitchens: food scraps are mixed with common trash and landfilled.
2. **Public programs focus elsewhere:** Quito's municipal composting targets public markets and households (Planta de Compostaje Sur has processed ~1,700 t from markets `[2]`; a 60 t/day, USD 1.1 M plant is planned `[3]`), leaving commercial kitchens and campuses unserved.
3. **No logistics link** connecting small, scattered commercial generators to a treatment facility.
4. **Energy value is ignored:** Composting yields fertilizer without energy, while landfill gas capture at El Inga (Gas Green / EMGIRS, **9 MW** after its 2024 expansion `[15]`) depends on mixed landfilled waste.

---

## 2. Target Users, Segments & Personas

| Segment | Who / Where | Current Need |
| --- | --- | --- |
| **Waste generators** | Cafeterias, restaurants, food courts, and university gastronomy kitchens in Quito, Pichincha (e.g., Quito's Historic Center alone has **469** food & beverage establishments: 364 restaurants, 103 cafeterias `[22]`) | A simple, hardware-free way to divert food scraps from regular trash |
| **Base recyclers** | Part of the at least **10,053** recyclers working in Ecuador's differentiated collection `[1]` | Steady, organized, paid pickup routes |
| **Clean-gas buyers** | Restaurants and for-profit commercial kitchens paying the non-subsidized industrial LPG tariff `[14]` | A reliable, cleaner local fuel |

### User Personas (with explicit evidence status)
- **Persona 1 — Kitchen manager, university gastronomy kitchen *(Illustrative / Team estimate)*:** Modeled on a Quito university with a gastronomy program (e.g., UNIB.E offers a hybrid Bachelor in Gastronomy `[33]`; an Ecuadorian gastronomy-school restaurant generated **113.91 kg/week** ≈ 114 kg/week of solid waste `[20]`, and a Quito restaurant measured **34.4 kg/day** of organic waste `[19]`). Built from **one informal conversation** with UNIB.E staff—not a named individual or structured survey.
- **Persona 2 — Base recycler in Quito *(Built from published data)*:** Most likely a woman (**68.95%** of 2,264 censused Quito recyclers `[31]`; **70%** in Sierra cities `[30]`); low income (**82%** below the basic wage in Quito `[31]`; national average **USD 218/month** `[30]` vs. **USD 482/month** 2026 basic wage, employer cost ≈ USD 616/month `[32]`); **90%** without social security in Sierra cities `[30]`; legally recognized under Ecuador's *Ley Orgánica de Economía Circular Inclusiva* (art. 15, enabling IESS affiliation) `[29]`.

---

## 3. Solution Architecture: The Eight Operational Stages

BioGrid coordinates waste collection and clean-gas distribution through a single geolocation-based platform (**BioGrid App**) across four roles (**Kitchen**, **Recycler**, **Plant**, **Distributor**):

1. **Separation at Source (Kitchens & Preparation Areas):** Internal staff separate organics into exclusive green containers guided by explicit picture-based signage (allowed: fruit/vegetable scraps, prepared food, coffee; prohibited: plastic, glass, metal, packaging).
2. **Tiered Fill Tracking & Quality Validation (Generator Side):** Staff tap quick fill-level buttons (`50%`, `75%`, `80%–90%`). At the `80%–90%` threshold, the app requires a one-tap confirmation that the batch is free of plastic, glass, or metal before releasing a pickup request.
3. **Geolocation Dispatch (Collection Module):** The app sends a time-limited proximity alert to the nearest available recycler (also displaying nearby bins at `50%`, `75%`, `80%–90%` on the map for route clustering). On decline or timeout, the request escalates automatically to the next closest recycler.
4. **Visual Verification & QR Pickup:** On arrival, the recycler visually inspects the bin surface and scans the bin's QR code, logging origin and collector custody before transporting the batch by cargo tricycle or light vehicle.
5. **Centralized Reception & Weighing at Plant:** At the processing site entrance, the container is weighed on a single industrial scale linked to its QR code—controlling daily digester load, measuring gas yield per kg, and supporting batch settlement without scales at every kitchen.
6. **Anaerobic Biodigestion:** Organics are digested anaerobically to produce raw biogas (CH₄) and liquid organic fertilizer (*biol*) as a usable by-product.
7. **Purification & Conditioning on the Same Site:** Digester and purification unit operate on the same site connected directly by pipe, avoiding raw-gas transport and filtering H₂S and moisture to produce clean gas conditioned for safe use *(safety study pending; see `docs/GAPS.md` GAP-020)*.
8. **Smart Commercial Distribution (Clean Gas Module):** Clean gas is supplied to commercial users. The plant sends advance availability notices and triggers timed proximity alerts (with distinct sound and pop-up, individually or in groups depending on volume) to the nearest distributors with automatic escalation. **Regulatory note:** Because Ecuador has no specific rule for selling biogas as fuel `[26][27]`, the pilot uses **low-pressure piped delivery (≤500 kPa, NTE INEN 2260 / NEC-SB-IG scope `[28]`)** to the host and adjacent users; Stage 8 distributor dispatch activates once regulatory authorization is obtained.

### Partner Node Operational Commitments
1. **Respect for waste separation by type:** Internal staff place only permitted organics in the designated green containers.
2. **Constant updating of container levels:** Assigned staff keep fill percentages (`50%`, `75%`, `80%–90%`) updated in the app.

### Future Scalability Lines (Post-Validation)
1. Electricity (`kWh`) generation and distribution (Ecuador regulates biogas power at **USD 74.7/MWh for 15 years** under `ARCERNNR-002/23` `[27]`; *verify current status — may be superseded by `ARCONEL-014/25`; ARCONEL covers electricity only*).
2. IoT lid sensors to automate fill-level reporting.
3. Computer-vision AI quality control to detect prohibited materials before closing a batch.
4. Replicable geographic expansion (more Quito nodes -> other Ecuadorian cities such as Cuenca and Riobamba `[1]` -> international urban corridors).

---

## 4. Glossary

| Term | Definition |
| --- | --- |
| **Source-separated organics** | Food preparation scraps separated inside commercial/campus kitchens before mixing with general waste. |
| **Base recycler** | Informal or associated waste collector recognized under Ecuador's *Ley Orgánica de Economía Circular Inclusiva* (art. 15) `[29]`. |
| **QR batch / chain of custody** | Traceability record tying a collected bin's origin, collector, pickup time, and plant scale weight via QR scan. |
| **Biol** | Liquid organic fertilizer by-product discharged from anaerobic digestion. |
| **Clean gas** | Biogas conditioned on-site (H₂S and moisture removed; not upgraded to biomethane in the pilot) for commercial fuel use. |
| **Gate fee** | Tipping/disposal fee paid per tonne of organic waste received at the processing plant (benchmarked against EMGIRS tariffs `[18]`). |
| **Six-tenths rule** | Engineering scaling heuristic (`CAPEX_2 = CAPEX_1 * (Capacity_2 / Capacity_1)^0.6`) used as a planning estimate for the 5 t/day unit. |
| **NTE INEN 2260** | Ecuadorian technical standard for low-pressure gas installations (`≤500 kPa`), applied to LPG, natural gas, and biogas via MIDUVI `NEC-SB-IG` `[28]`. |

---

## 5. Cited / Real Data vs. Team Planning Estimates

| Category | Item | Value / Status | Basis & Source |
| --- | --- | --- | --- |
| **Cited (Real)** | National & Quito organic waste share | 55.8% national; ~53% of ~2,200 t/day to El Inga (≈ 1,166 t/day ceiling) | Published media / municipal data `[1][2]` |
| **Cited (Real)** | Quito municipal waste service & EMGIRS disposal tariffs | USD 120–125/t total (USD 80 EMASEO + USD 42 EMGIRS); EMGIRS USD 30.08–43.97/t | Municipal council / GAD DMQ Ordenanza 090-2025 `[4][18]` |
| **Cited (Real)** | Ecuador LPG import share, subsidy & industrial price | 76.10% imported; USD 870 M subsidy (2025); household 15-kg USD 1.65 vs. >USD 12; industrial USD 1.078/kg (Nov–Dec 2026; 2026 range USD 0.78–1.08/kg) | Published data & EP Petroecuador/Duragas `[5][6][7][14]` |
| **Cited (Real)** | Kitchen generation & Historic Center density | 34.4 kg/day organic (Quito restaurant); 113.91 kg/week solid (gastronomy school); 469 F&B venues in Historic Center; 36 kg/capita/yr food service | Academic & media sources `[19][20][21][22]` |
| **Cited (Real)** | Literature methane yield & fuel emission factors | 98–130 m³ CH₄/t *(derived from cited yields: 130 ≈ 220 m³ biogas/t × 60.6% CH₄, rounded; 98 ≈ 156 m³/t × 62.6%; thesis also reports 132.4 m³ CH₄/t)*; parasitic heat ≈ 9% at 15 °C; CH₄ 50.0 MJ/kg; LPG 47.3 MJ/kg, 63.1 kg CO₂/GJ | Peer-reviewed literature & IPCC 2006 `[8][9][10][16]` |
| **Cited (Real)** | Contamination & digester start-up benchmarks | 3% U.S. commercial food scraps; 0.3–2% university cafeterias (restaurants 2.9–8.3%); 4-month digester start-up benchmark `[25]` *(16-week stability is a team target based on this 4-month benchmark)* | U.S. EPA & peer-reviewed studies `[23][24][25]` |
| **Cited (Real)** | Ecuadorian regulatory baseline | Fuel retail rules exclude biogas `[26]`; biogas power regulated at USD 74.7/MWh (15 yr) `[27]`; NTE INEN 2260 ≤500 kPa covers biogas `[28]`; Circular Economy Law art. 15 `[29]` | Official Ecuadorian regulations `[26][27][28][29]` |
| **Cited (Real)** | Recycler demographics & 2026 basic wage | ≥10,053 recyclers nationally; 68.95% women in Quito / 70% Sierra; 82% below basic wage; avg USD 218/mo; 90% no IESS; 2026 basic wage USD 482/mo (employer cost ≈ USD 616/mo) | Census, UNDP, Ministerial Agreement `[1][30][31][32]` |
| **Cited (Real)** | Cost benchmarks (external) | London 2 m³ micro-AD €33,123 (2013) `[16]`; containerized 0.5 t/day unit USD 181,500–605,000 (2020) `[17]` | Published studies `[16][17]` |
| **Primary (Informal)** | UNIB.E outreach | One informal conversation confirming significant unrecovered organic *merma* and interest | Informal conversation only (no published source; not a structured survey) |
| **Team Estimate** | Pilot feedstock & energy assumptions | 0.5 t/day × 330 days = 165 t/yr (≈ 15–30 kitchens); saleable energy 65–75% of gross; ≈ 8.0–12.2 t LPG-eq (531–813 cylinders); ≈ 24–36 t fossil CO₂ displaced/yr | Planning estimate (to be measured in field/lab tests) |
| **Team Estimate** | Pilot CAPEX & OPEX (0.5 t/day) | CAPEX ≈ USD 77,200 (incl. 20% contingency); OPEX USD 28,600/yr; Base revenue USD 13,100 gas + USD 5,000 gate fee -> Net ≈ **−USD 10,500/yr** (validation unit funded by grants) | Team estimate; **no local Ecuadorian quotes yet** |
| **Team Estimate** | Scale unit (5 t/day) & six-tenths scaling | 1,650 t/yr (≈ 150–300 kitchens); CAPEX ≈ USD 307,000 (six-tenths rule); OPEX USD 121,400/yr; Base Net ≈ **+USD 59,600/yr** with USD 30/t gate fee (payback ≈ 5.2 yr; conservative no-gate-fee = −USD 59,300/yr) | Team estimate using six-tenths scaling rule; biol sales excluded |
| **Team Estimate** | Dispatch acceptance target | ≥ 80% of pickups accepted inside the time limit | Team target (**no published benchmark**) |
| **Team Estimate** | Persona 1 (kitchen manager) | Illustrative university gastronomy kitchen profile | Built from one informal conversation, not a named person |
| **Not Yet Done** | Validation & partnerships | Structured interviews/surveys, production app MVP, field tests, bench-scale digestion test, local quotes, regulatory consultation, safety study, signed partnerships, Quito landfill-methane & biol quantification | Planned work; tracked in [docs/GAPS.md](docs/GAPS.md) |

---

## 6. Implementation Plan & GSC 2026–27 Calendar (Conditional Working Plan)

> **Status note:** Phase 1 (IGNITE) was submitted on **24 Nov 2026**; results are expected **mid-December 2026**. The Phase 2 and Phase 3 milestones below are our **working plan conditioned on advancing**; engineering development continues regardless.

| Window | Milestone | Verification / Deliverable |
| --- | --- | --- |
| **Dec 2026** | Foundation (repository setup) & `ADR-0001` stack decision | Governance, gap audit, context system, ADR-0001 |
| **Dec 2026 – Jan 2027** *(conditional Phase 2 plan)* | Build BioGrid App MVP (fill levels, proximity dispatch with timer, QR scan); produce signage & QR-coded bins | Working prototype in a live demo |
| **Jan – Feb 2027** *(conditional Phase 2 plan)* | Field test with 2–3 kitchens in Quito (separation quality, bin fill rate, recycler response time); formal interviews & surveys | Documented testing results (GSC Phase 2 cutoff: **22 Feb 2027**) |
| **Feb 2027** *(conditional Phase 2 plan)* | Bench-scale digestion test with a technical partner; formal regulatory consultation with ARCH (fuels/hydrocarbons), ARCONEL (electricity — confirm jurisdiction), and Ministerio de Ambiente y Energía (formerly MAATE) | Measured m³ CH₄/t and CH₄ %; formal consultation submitted and archived *(original proposal targeted a written answer)* |
| **March 2027** *(if advancing to Semifinals)* | South America Regional Semifinal pitch (UNESP, Brazil) | 10-minute live pitch and demo |
| **May 20–21, 2027** *(if advancing to Finale)* | GSC Phase 3 (SHINE) Global Finale (Zhejiang University, Hangzhou, China) | 10–15 min presentation + live prototype + full implementation plan |
| **2027** | Seek site, permits, and grant funding for 0.5 t/day pilot plant; sign gas-distributor and recycler agreements | Site secured; environmental permit path defined |
| **2027 – 2028** | Operate 0.5 t/day pilot (target stable digester within 16 weeks `[25]`), delivering cleaned biogas by low-pressure pipe; size 5 t/day unit from measured data | Month-by-month tonnes, gas yield, and cost data |

### Phase 2 Success Targets (from Proposal)
- Contamination **< 5%** by weight on average; **< 3%** in staff-separated kitchens (benchmarks `[23][24]`).
- Stable digester within **16 weeks** (4-month start-up benchmark `[25]`).
- **≥ 80%** of pickups accepted inside the time limit *(team target, no published benchmark)*.
- At least **one buyer** committed to the pilot gas.

---

## 7. Reference Index (`[1]`–`[33]`)

1. `[1]` Primicias — Ecuador municipal waste & recyclers (55.8% organic; ≥10,053 recyclers).
2. `[2]` Primicias — Quito market waste (~2,200 t/day to El Inga, 53% organic; Planta de Compostaje Sur ~1,700 t).
3. `[3]` Expreso — Planned 60 t/day composting plant in Quito (USD 1.1 M; El Inga near capacity).
4. `[4]` Youtopía Ecuador (28 Nov 2025) — Quito waste transition (USD 80/t EMASEO + USD 42/t EMGIRS = USD 120–125/t).
5. `[5]` Expreso — Ecuador LPG subsidy analysis (USD 870 M in 2025; 15-kg cylinder USD 1.65 vs. >USD 12).
6. `[6]` Duragas / EP Petroecuador — Industrial LPG price USD 1.078305/kg incl. VAT (12 Nov–11 Dec 2026; 2026 range USD 0.78–1.08/kg).
7. `[7]` Revista Economía, Universidad Nacional de Loja — Ecuador LPG subsidy targeting (76.10% LPG imported).
8. `[8]` Theaker, H. (2020), PhD thesis, White Rose eTheses Online — Micro-scale AD (132.4 m³ CH₄/t, 60.6% CH₄).
9. `[9]` Banks et al. — Anaerobic digestion of source-segregated domestic food waste (mass & energy balance).
10. `[10]` IPCC 2006 Guidelines / EU Reg. 2018/2066 Annex VI — LPG 63.1 t CO₂/TJ, NCV 47.3 TJ/Gg; CH₄ NCV 50.0 TJ/t.
11. `[11]` Quito MSW & food-waste characterization (citing Kaza et al., 2018, *What a Waste 2.0*).
12. `[12]` UNFCCC CTC-N — Technology Action Plan Ecuador (small-scale anaerobic digestion).
13. `[13]` U.S. EPA (2023) — Quantifying Methane Emissions from Landfilled Food Waste (58% of U.S. landfill methane).
14. `[14]` Redalyc, journal 5055 — LPG cylinder handling in Ecuador (domestic subsidy vs. industrial tariff for for-profit food businesses).
15. `[15]` EMGIRS-EP — El Inga landfill biogas power plant (9 MW after 2024 expansion).
16. `[16]` Walker et al. (2017), *Waste Management* 61, 258–268 — London micro-AD case study (220 m³/t at 60.6% CH₄; ≈9% parasitic heat at 15 °C; €33,123 in 2013; large-scale comparison 156 m³/t at 62.6% CH₄).
17. `[17]` Los Angeles County Public Works (2020) — Small-scale on-site organic waste processing (SEaB Flexibuster 1,100 lb/day: USD 181,500–605,000).
18. `[18]` GAD DMQ (`gob.ec`) — EMGIRS disposal tariffs (USD 30.08/t El Inga, USD 41.13/t ET Norte, USD 43.97/t ET Sur; Ordenanza 090-2025).
19. `[19]` Ponce Luján (2019), UDLA School of Gastronomy thesis — Quito restaurant (34.4 kg/day organic waste).
20. `[20]` *Conciencia Digital* — Ecuadorian gastronomy-school restaurant solid-waste characterization (113.91 kg/week).
21. `[21]` UNEP (2024) — *Food Waste Index Report 2024* (food service: 36 kg/capita/yr in 2022).
22. `[22]` Primicias (2026) — Quito Historic Center (469 F&B establishments: 364 restaurants, 103 cafeterias).
23. `[23]` U.S. EPA (2021) — Plastic contamination in U.S. commercial food scraps (3% by weight).
24. `[24]` Food-waste plastic contamination study (`doi:10.1088/2976-601X/ae7a76`) — Restaurants 2.9–8.3%; university cafeterias 0.3–2%.
25. `[25]` *Bioprocess and Biosystems Engineering* (2023) (`doi:10.1007/s00449-023-02958-2`) — Food-waste AD scale-up (4-month start-up).
26. `[26]` ARCH Resolution 004-002-DIRECTORIO-ARCH-2015, amended by ARCERNNR-008/2020 — Fuel retail rules (exclude biogas; ARCH regulates fuels/hydrocarbons since Executive Decree 256, May 2024).
27. `[27]` ARCERNNR Regulación `ARCERNNR-002/23` (2023; electricity is now under ARCONEL; verify against `ARCONEL-014/25`) — Biogas electricity tariff (USD 74.7/MWh for 15 years).
28. `[28]` MIDUVI (2021) — `NEC-SB-IG` applying `NTE INEN 2260` (≤500 kPa) to LPG, natural gas, and biogas.
29. `[29]` *Ley Orgánica de Economía Circular Inclusiva*, R.O. 488 (6 Jul 2021), art. 15; Reglamento D.E. 844 (2023).
30. `[30]` UN Ecuador / UNDP — Base recyclers (70% women in Sierra cities, 90% without social security, USD 218/month).
31. `[31]` Zabala (2014), UASB MBA thesis — Census of 2,264 Quito recyclers (68.95% women, 82% below basic wage).
32. `[32]` Acuerdo Ministerial `MDT-2025-195` — 2026 Ecuador basic wage USD 482/month (employer cost ≈ USD 616/month).
33. `[33]` Edusuperior.ec — UNIB.E (Universidad Iberoamericana del Ecuador), Bachelor in Gastronomy (hybrid mode).
