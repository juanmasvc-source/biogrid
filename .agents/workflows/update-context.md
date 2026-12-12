---
description: Audit project documents for context drift, broken references, naming errors, or secret exposure without editing before approval.
---

# Workflow: `/update-context`

Run this audit whenever context drift is suspected or before a milestone handoff.

1. **Gap ID integrity:** Verify every `GAP-xxx` reference across `README.md`, `CONTEXT.md`, `docs/ARCHITECTURE.md`, `docs/ROADMAP.md`, `docs/STATE.md`, and `docs/decisions/` exists in `docs/GAPS.md`.
2. **Counts, dates, and status consistency:**
   - Check that severity/status totals in `docs/GAPS.md` match the actual rows.
   - Check that dates, current internal phase, and competition status agree across `README.md`, `docs/STATE.md`, `docs/GAPS.md`, and `docs/ROADMAP.md`.
3. **Phase naming discipline:** Flag any use of `Phase 0`, `Phase 1+`, or `Phase 1/2/3` for internal project phases instead of `Foundation`, `MVP`, `Field test`, `Pilot`, and `Scale`.
4. **Links & public-repo safety:**
   - Check that internal markdown links resolve to existing files.
   - Scan tracked/staged files for accidental secrets, `.env` values, personal data, real coordinates, or `inputs/` files.
5. **Report only — do not edit yet:**
   - Present a concise list of findings and proposed fixes to the maintainer.
   - **Wait for explicit maintainer approval** before applying any edits.
