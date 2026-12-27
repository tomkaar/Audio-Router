# Security policy

## Reporting a vulnerability

If you believe you have found a security issue in Arlowe Audio Router, please report it privately rather than
opening a public issue.

- Preferred: open a [private vulnerability report](https://github.com/tomkaar/Audio-Router/security/advisories/new)
  on GitHub.
- Alternatively: email `tommyekarnstrom@gmail.com` with a description and, if possible, steps to reproduce.

Please do not disclose the issue publicly until a fix is released.

## What to include

- A description of the issue and the impact you believe it has.
- The affected component (Arlowe app, `arlowe` CLI, Raycast extension, Chrome extension, web/docs).
- Steps to reproduce, or a proof-of-concept.
- The version or commit SHA you tested.

## Supported versions

Only the latest release on `main` is supported. Older releases do not receive security fixes.

## Scope

In scope:

- The macOS app (`Arlowe/`), the bundled `arlowe` CLI, and the MCP server it ships with.
- The Raycast extension (`raycast-extension/`) and Chrome extension (`chrome-extension/`).
- The HTTP API served by the app on `localhost`.
- The documentation site (`web/`).

Out of scope:

- Third-party dependencies — report those upstream.
- Issues that require physical access to an unlocked Mac.
- Social-engineering attacks against end users.
