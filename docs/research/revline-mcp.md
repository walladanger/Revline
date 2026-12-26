# Revline MCP server

Moved to its own repository: https://github.com/walladanger/revline-mcp
(see that repo's `README.md` for install, client config and tool reference).

Notes kept here (Revline-repo context):
- The server is **provider-agnostic** — a plain stdio MCP process that runs
  under any MCP client; nothing is Claude/OpenCode-specific.
- It is **local-first** — it reads `.revline` drive files from
  `~/Documents/Revline/drives/` (or `REVLINE_DATA_DIR`); "hosting on a
  marketplace" means *listing for discovery*, not running in the cloud.
- It reads drives, not the garage, because the garage lives in app
  `SharedPreferences` while drives are self-contained JSON Lines
  (`docs/session-format.md`) carrying the same last-scan data.

Roadmap: M1 (read-only, file-backed — done) → M1.5 (DTC/adaptation lookup from
packs) → M2 (live read via Link / control plane) → M3 (gated writes).
