# REPOSITORY_AUDIT — Revline

Audited 2026-12-25 02:15 -0500 · Agent: Unsloth Studio lead session

## Baseline

| Item | State |
|---|---|
| Remote | https://github.com/walladanger/Revline.git — PUBLIC |
| Checkout | `feature/adapter-catalog-pids-recalls` — was 21 behind origin (0 local-only) → **fast-forwarded to 69c2916**; `main` ref was 137 behind → advanced to ca16a53 (0 local-only). No user commits at risk. |
| Uncommitted work | untracked: 2 research notes (PRESERVED on records branch), Revline-signing-script/ (byte-identical dup of tracked tools/make-signing-key.*), ~205 MB artifacts (Revline-0.1.13*.apk 74M, Revline-android.zip 37M, revline-all.pack 15M, revline-data-pack-0.0.1.zip 1.5M, Revline-android/ 78M incl. 0.1.18 APK), tools/__pycache__ |
| Open PRs | none (anonymous API read 01:45) |
| CI | bluetooth-checks.yml (PR-gated), builds.yml (dispatch/tags, signed Android + fingerprint verification), create-apk.yml (on-demand) — all recent runs GREEN; workflows reviewed healthy, kept |
| Tests | Flutter/Dart NOT installed on this host → local runs impossible; CI covers. Documented as unverified-locally, honest per §10. |
| Docs | rich docs/ tree (specs, roadmap prod-000..070, research notes) |

## Findings

| ID | Severity | Finding | Status |
|---|---|---|---|
| F-01 | Preventative | ~205 MB release artifacts untracked at repo root — `git add -A` risk (§25 prohibits committing them) | FIXED: .gitignore patterns added on records branch |
| F-02 | Preventative | 2 untracked research notes at risk of loss | FIXED: preserved in commit |
| F-03 | Info | Revline-signing-script/ duplicates tracked tools/make-signing-key.* byte-identically | Documented; owner may delete locally (not committed) |
| F-04 | Info | Stale local refs (main 137 behind, feature 21 behind) | FIXED via non-destructive sync |
| F-05 | Info | Flutter/Dart absent on host — runtime testing deferred to CI | Documented |
| F-06 | Blocking (external) | B-01 auth — push/PR blocked | BLOCKED |

## Security notes

- Signing-key policy is sound: keys generated outside repo (user profile), .gitignore blocks *.jks/*.keystore/key.properties, CI signs with secret-injected key and verifies certificate fingerprint (builds.yml). Secret scan of untracked files: clean.
- Control surface is local (BLE/WiFi adapters, .revline drive files); no network service in this repo (MCP server is the separate revline-mcp repo).
