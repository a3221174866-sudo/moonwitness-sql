# Development environment

Verified on macOS arm64, 2026-12-23. Installed from the [official distribution](https://www.moonbitlang.com/download) and checked the published SHA-256 for the SDK tarball before unpacking.

| Component | Version |
|---|---|
| moon / moonrun | 0.1.20261218 (6ec65ea 2026-12-18) |
| moonc / core | v1.0.0-rc3+59b6157b9 (2026-12-22) |
| moonbit-darwin-aarch64.tar.gz | `a9cd546ac6b2580eb84a897d47e4796089521678b9ff52c2a1f753619238bcda` |
| Apple Clang | 21.0.0 |
| SQLite CLI | 3.54.0 (Apple) |
| Node.js | 24.22.3 |

The compiler and build tool have different version numbers. Run `moon version --all` when reporting an issue.
