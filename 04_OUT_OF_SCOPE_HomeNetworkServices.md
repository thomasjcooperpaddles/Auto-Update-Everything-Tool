# 04 - Out-of-Scope Clause: Home Network Services (separate project)

Created 2026-11-25 from operator decisions on FEATURE_CANDIDATES items 6, 10, 31, 34.

## Clause

The following capabilities are **OUTSIDE the scope of the AutoUpdate Tool
project**. They belong to a separate, dedicated project that runs on the home
network ("Home Network Services"), to be scoped and built on its own. The
AutoUpdate Tool must not implement them, depend on them, or require the NAS or
any network share to run (scope boundary B12).

| ID | Capability | Origin | Operator words |
|---|---|---|---|
| H-1 | Shared installer cache on the NAS (download once, reuse on every machine) | item 6 | "n for now. scope creep - lets build that on the home network seperate from this tool" |
| H-2 | Personal integrity baseline: per-machine file/driver/startup hashes stored on the NAS and diffed over time (Tripwire-style) | item 10 | "n - append to 6, outside scope for another dedicated project" |
| H-3 | Machine history on the NAS: every run per machine, trends, cross-machine comparison (PeerPressure idea) | item 31 | "n, append to 6" |
| H-4 | AutoUpdate Tool self-update from a NAS copy | item 34 | "n, append to 6" |

## What this project DOES provide for that future project (interface only)

So the later project can consume this tool's output without changes here:

1. **Stable, versioned JSON schemas** for `events.jsonl`, `summary.json` and
   the stick's `state\machines\<serial>\history.json`. Each file carries a
   `schema_version`. A schema change bumps the version and is documented.
2. **Machine key** = BIOS serial (fallback SMBIOS UUID), the same key in every file.
3. **Hashes already computed** during the signature audit (#9) are written to
   the run's artifacts as `hashes.json` (path, size, SHA-256, signer), so H-2
   can import them. The AutoUpdate Tool itself does not compare them to any
   baseline.
4. **Installer provenance** (package ID, version, installer URL/hash where
   winget reports it) is logged per update, so H-1 can pre-seed a cache.

## Boundary rules

- The stick-local per-machine state (`state\machines\...`) used by #25 disk
  trend, #11 trusted hashes, guardrail recurrence and the Decision Queue is
  IN scope. It is local to the stick and is not H-3.
- No code in the AutoUpdate Tool reads from or writes to `\\192.168.2.50\...`
  or any other share.
- Ideas for H-1 to H-4 raised during this project are written here, not in the
  AutoUpdate roadmap.

## Notes for whoever scopes Home Network Services

- Candidate host: TrueNAS .50 (priority machine, master 6.5): changes there
  follow its handoff rules.
- The Shared dataset holds mixed data (master 6.9): a cache or baseline store
  needs its own dataset/path, confirmed before anything is written.
- The tool's JSON outputs (above) are the integration point. Pulling logs from
  sticks to the NAS is that project's job.
