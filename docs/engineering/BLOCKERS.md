# BLOCKERS — Revline

## B-01 · GitHub auth absent host-wide (shared)

Records branch committed locally; push + PR need one-time `gh auth login --hostname github.com --git-protocol https --web --scopes repo,workflow`. Reads (fetch, PR/run status) work anonymously — used throughout this audit.

## No other blockers

Repo needed no code repairs this session: CI green, workflows healthy, tests covered by CI (Flutter absent locally — see W-05).
