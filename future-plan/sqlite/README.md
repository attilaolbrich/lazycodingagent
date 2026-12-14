# SQLite migration — implementation queue

**Active execution queue:** [vision-implementation/README.md](../../vision-implementation/README.md). Implement only the **NEXT** item there. This file is design reference (schema notes and cancelled importers). Do not start work from the table below.

Architecture and schema reference: [Lazarus_Embedded_Storage_and_Vector_Plan.md](../Lazarus_Embedded_Storage_and_Vector_Plan.md).

Coding rules: [`.cursor/rules/persistence-and-data-access.mdc`](../../.cursor/rules/persistence-and-data-access.mdc).

## Rule

The active rule is in [vision-implementation/README.md](../../vision-implementation/README.md): one **NEXT** item, then stop. Do not use the table below as a second queue. The checkboxes only record whether that design note has shipped.

---

## Implementation queue

| Done | ID | Document | Summary |
| --- | --- | --- | --- |
| [x] | m0 | [m0-foundation.md](m0-foundation.md) | Static SQLite M0 (shipped) |
| [x] | m1a | [m1-global-schema-v2.md](m1-global-schema-v2.md) | Global DB migration v2 tables (`syntax_schemes` shipped later as global v4) |
| [x] | m1b | [m1-workspace-schema-v2.md](m1-workspace-schema-v2.md) | Workspace DB chat schema + split migrations (vision 001; fresh workspace version is 4 with chat, traces, execution plans, and knowledge) |
| [x] | m1c | [m1-read-through-workspace-state.md](m1-read-through-workspace-state.md) | `uWorkspaceState` → SQLite repos |
| [x] | m1d | [m1-read-through-workspace-registry.md](m1-read-through-workspace-registry.md) | `uWorkspaceRegistry` → SQLite |
| [x] | m1e | [m1-read-through-chat-sessions.md](m1-read-through-chat-sessions.md) | `uChatSessionStore` → SQLite (vision 002) |
| [x] | m1f | [m1-read-through-syntax-schemes.md](m1-read-through-syntax-schemes.md) | `uSyntaxSchemeRegistry` → SQLite (vision 003) |
| [x] | m1g | [m1-startup-open-global-db.md](m1-startup-open-global-db.md) | Open `global.db` at app startup |
| [x] | m5 | [m5-user-help-storage.md](m5-user-help-storage.md) | In-app User Guide (storage topics) |
| [ ] | m6a | [m6-rag-schema-migration.md](m6-rag-schema-migration.md) | RAG tables + FTS5 (future) |
| [ ] | m6b | [m6-rag-hybrid-retrieval.md](m6-rag-hybrid-retrieval.md) | Hybrid retrieval Phase A |
| [ ] | m6c | [m6-remote-knowledge-brain-backends.md](m6-remote-knowledge-brain-backends.md) | Remote KB / Brain APIs |
| [ ] | m6d | [m6-sqlite-vec-phase-b.md](m6-sqlite-vec-phase-b.md) | sqlite-vec Phase B (optional) |

### Cancelled — no legacy import

One-shot INI/JSON importers, startup orchestrator, `.bak` rename, and `LAZYCODINGAGENT_LEGACY_STORAGE` are **not** planned. Supported recovery: backup/restore `global.db` and `workspaces/<wsId>/workspace.db`. See [help/app-data-storage.md](../../help/app-data-storage.md) and parent plan §6.

| ID | Document |
| --- | --- |
| — | [m2-importer-ini-global.md](m2-importer-ini-global.md), [m2-importer-workspaces-json.md](m2-importer-workspaces-json.md), [m2-importer-sessions-json.md](m2-importer-sessions-json.md), [m2-importer-syntax-schemes.md](m2-importer-syntax-schemes.md) |
| — | [m3-migration-orchestrator.md](m3-migration-orchestrator.md), [m3-legacy-storage-flag.md](m3-legacy-storage-flag.md), [m3-cutover-default-sqlite.md](m3-cutover-default-sqlite.md) |
| — | [m4-importer-fixtures-tests.md](m4-importer-fixtures-tests.md) |

---

## Milestone bands

| Band | Theme |
| --- | --- |
| M0 | Static engine, migration v1, first repository, tests (done) |
| M1 | Workspace chat schema, chat store, and syntax schemes in SQLite (done). No JSON import |
| M5 | User-facing help for storage layout and backup (vision 004; done) |
| M6+ | Knowledge base / RAG (after M5) |

Recovery for app settings: quit the app, restore or replace `global.db` from backup ([help/app-data-storage.md](../../help/app-data-storage.md)).
