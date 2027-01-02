# Architecture Decision Records (ADRs)

This directory stores **Architecture Decision Records (ADRs)** for **BioGrid**. Every significant technical, architectural, data, security, or privacy decision is documented here so human contributors and AI agents understand *what* was decided and *why*.

## Index

| ADR | Title | Status | Date |
| --- | --- | --- | --- |
| [ADR-0000](ADR-0000-record-architecture-decisions.md) | Record Architecture Decisions | Accepted | 2026-12-12 |
| [ADR-0001](ADR-0001-mvp-technology-stack.md) | MVP Technology Stack | Accepted | 2026-12-12 |
| [ADR-0002](ADR-0002-rbac-and-location-privacy.md) | RBAC Schema, Row Level Security, and Location Privacy | Accepted | 2026-12-13 |
| [ADR-0003](ADR-0003-dispatch-queue-and-pickup-deadline.md) | One Offer per Recycler, Waiting Queue, and Pickup Deadline | Accepted | 2026-12-23 |
| [ADR-0004](ADR-0004-frontend-hosting-cloudflare-workers.md) | Frontend Hosting on Cloudflare Workers Static Assets | Accepted | 2026-12-23 |
| [ADR-0005](ADR-0005-native-android-app-capacitor.md) | Native Android App with Capacitor for Offers While the App Is Closed | Accepted | 2026-12-28 |
| [ADR-0006](ADR-0006-shift-lifecycle.md) | The Server Decides Whether a Shift Is On | Accepted | 2026-12-28 |
| [ADR-0007](ADR-0007-android-background-location.md) | Background Location in the Android App | Accepted | 2026-12-29 |
| [ADR-0008](ADR-0008-offer-push-notifications.md) | Push Notifications of Offers With FCM | Accepted | 2027-01-01 |
| [ADR-0009](ADR-0009-fixed-apk-signature.md) | Fixed Signature of the Android APK | Accepted | 2027-01-02 |
| [ADR-0010](ADR-0010-contamination-rejection-at-pickup.md) | Contamination Rejection at Pickup | Accepted | 2027-01-02 |
| [ADR-0011](ADR-0011-unattended-pickups.md) | Unattended Pickups | Accepted | 2027-01-02 |
| [ADR-0012](ADR-0012-offline-queue.md) | Queue for Weak Signal | Proposed | 2027-01-02 |

---

## Standard ADR Template

Create new ADRs as `docs/decisions/ADR-XXXX-short-kebab-title.md` using the following structure:

```markdown
# ADR-XXXX: <Short Decision Title>

- **Status:** Proposed | Accepted | Deprecated | Superseded by ADR-YYYY
- **Date:** YYYY-MM-DD

## Context

Describe the problem, constraints, relevant gaps (`GAP-XXX`), and forces driving this decision.

## Decision

State the decision clearly and concisely.

## Alternatives Considered

List the main alternatives evaluated and why they were not chosen.

## Consequences

Document positive outcomes, trade-offs, operational/security implications, and follow-up actions.
```
