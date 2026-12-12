# Security Policy

## Scope

BioGrid is an open-source project developed by Team GridMakers, Quito, Ecuador (Global Sustainability Challenge 2026–27).

The repository is currently in **Foundation / pre-MVP** and does not yet host deployed application code or production user data. Security practices are established from day one because the planned platform handles real-time geolocation, QR custody logs, and operational workflows connected to biogas handling.

## Public Repository Rules

Contributors and automated agents must **never** commit:

- API keys, access tokens, private keys, certificates, or database credentials.
- `.env` files containing real values (only `.env.example` with empty/placeholder values is tracked).
- Personally Identifiable Information (PII) of real individuals, including full names, personal email addresses, phone numbers, ID numbers, or real home/kitchen coordinates.

## Reporting a Vulnerability or Sensitive Exposure

If you discover a security vulnerability, leaked credential, or accidental exposure of personal data in this repository:

1. **Do not** disclose sensitive exploit details or leaked secrets in a public issue comment.
2. If GitHub Private Vulnerability Reporting (Security Advisories) is enabled on this repository, use it to report the issue privately.
3. Otherwise, open a minimal issue in the **Issues** tab noting that a security/privacy review is needed (without posting the secret or personal data) so the maintainers can coordinate remediation and secret rotation immediately.
