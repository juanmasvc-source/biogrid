# Contributing to BioGrid

Thank you for your interest in contributing to BioGrid, developed by Team GridMakers, Quito, Ecuador (Global Sustainability Challenge 2026–27).

## Core Principles

1. **Data Integrity:** Never invent metrics, partners, quotes, citations, or field results. Every number must trace back to a cited source or measured test data. Mark unknowns explicitly as `Open question` or `TODO`.
2. **English-Only Repository:** All code, documentation, commit messages, pull requests, and issue templates must be written in English.
3. **Public Repository Safety:** Never commit secrets, API keys, tokens, passwords, or real people's personal data (names, phone numbers, email addresses, home addresses). Use `.env.example` for configuration templates and keep local `.env` files ignored.
4. **Context Freshness:** A task is **not done** if the project context is stale. Every pull request that changes project state, architecture, scope, or gaps must update the corresponding documentation.

## Git Workflow

- `main` is the protected default branch. Do not push directly to `main`.
- Create short-lived, focused branches per task using descriptive prefixes:
  - `feat/<short-description>`
  - `fix/<short-description>`
  - `docs/<short-description>`
  - `chore/<short-description>`
- Keep pull requests small, single-purpose, and easy to review.
- Use [Conventional Commits](https://www.conventionalcommits.org/) in English:
  - `feat(dispatch): add timer escalation state machine`
  - `docs(gaps): classify offline sync and liability gaps`
  - `chore(repo): initialize project foundation`

## Database Migrations

- Migrations live in `supabase/migrations/` and are numbered sequentially.
- **Applied migrations are immutable:** once a migration has been applied to the Supabase project (currently `0001`–`0017`; `0017` only in `biogrid-dev`, pending in production), it is never edited. Any change to an applied migration goes in a new, higher-numbered migration.
- A migration that has not been applied yet may be corrected in place before it is applied.

## Required Context Updates

Before opening or merging a pull request:

1. Update `docs/STATE.md` (completed items, current status, blockers, next steps, and last-updated date).
2. Update `CHANGELOG.md` under `[Unreleased]`.
3. Update `CONTEXT.md`, `docs/ARCHITECTURE.md`, `docs/GAPS.md`, `docs/ROADMAP.md`, or `docs/AI-USE.md` if your change affects any of those areas.
4. Record significant architectural or stack decisions as a new ADR in `docs/decisions/`.

## Communication

For questions, bug reports, or proposals, use the repository's **Issues** tab.
