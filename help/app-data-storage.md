# Application data storage

LazyCodingAgent stores application settings, syntax schemes, and chat in SQLite files under your user config area. Project source, project rules, and plan files stay in the project folder.

## Location

The config root is the directory Lazarus `GetAppConfigDir(False)` returns, plus a `lazycodingagent` subfolder.

On a typical Linux setup that is:

- `~/.config/lazycodingagent/lazycodingagent/global.db`
- `~/.config/lazycodingagent/lazycodingagent/workspaces/<workspaceId>/workspace.db`

Windows and macOS use the same two relative paths under that config root. The workspace id is letters, digits, `-`, and `_` only.

Shipped User Guide files stay in a `help` folder beside the executable. They are not copied into SQLite.

## What is stored

In **`global.db`:**

- Application preferences
- Workspace registry (the list of workspaces and the active workspace id)
- LLM provider settings, saved models, and API keys
- Web search connection settings and API keys
- MCP plugin connections and Bearer tokens
- Browser automation preferences
- Panel layout
- Syntax highlighting schemes, including the built-in Generic C-like scheme
- Brain memories with **`scope=user`** (user-level preferences and lessons for all workspaces on this machine)

In **`workspaces/<workspaceId>/workspace.db`:**

- Chat sessions and messages for that workspace
- Session preferences, including the last active session id
- Per-session permission flags
- Redacted execution traces for that workspace (prompts, tool calls, and assistant text already redacted before they are stored).
- A local knowledge index (sources, documents, text chunks, and full-text search) when the workspace schema includes it. Local Markdown and plain-text files under the workspace, pasted text, scoped `http`/`https` pages, local PDFs with a text layer, and Confluence pages (via Workspace Knowledge Base) can be indexed into this database. Confluence Bearer tokens live in `global.db` `app_settings` under `confluence.token.<sourceId>`, not in `knowledge_sources.config_json`. Optional embeddings are numeric indexes stored as float32 blobs in the same database; the default offline provider does not use the network, and vectors are not encrypted.
- Brain memories with **`scope=workspace`** for that project only. User-level and workspace-level Brain rows are not copied into each other’s database files.

These stay on disk and are not stored in SQLite:

- `<project>/.rules/*.md`
- `<project>/.plan/*.md`
- Repository source files

Older files named `sessions/<workspaceId>.json`, `syntax-schemes.json`, or `syntax-schemes/<id>.json` are left on disk and are **not** imported. The app does not read them. There is no INI import and no `LAZYCODINGAGENT_LEGACY_STORAGE` switch.

Local Brain memory rows live in `global.db` and `workspace.db` as described above.

Optional **remote knowledge** and **remote brain** HTTP endpoints are configured in **Workspace → Workspace Knowledge Base…** and **Workspace → The Brain…** (`remote.knowledge.*` and `remote.brain.*` in `global.db` `app_settings`). Both default **off**. POST URLs and Bearer tokens are stored like other API keys (`lca-sec:v2:`). If the network fails or the remote service errors, **local** search hits and brain rows still return; the agent is not interrupted by remote errors.

## Secrets

API keys and Bearer tokens are written as text that starts with `lca-sec:v2:`. The app obfuscates them with built-in Free Pascal code: a per-secret salt, a keystream built with SHA1, XOR, and Base64. This is not SQLCipher and not AES-256-GCM. It hides values from a casual look at a backup. Anyone who has both the application binary and the database file can recover them.

## Recovery

Quit LazyCodingAgent before you copy or replace a database. Quitting lets SQLite finish its write-ahead log. If `global.db-wal` or `global.db-shm` (or the same sidecars for a `workspace.db`) are present, copy those files together with the `.db` file.

To back up:

1. Quit the app.
2. Copy `global.db` (and its `-wal` / `-shm` files if they exist).
3. Copy `workspaces/<workspaceId>/workspace.db` the same way for each workspace whose chat you want to keep.

To restore settings, quit the app and replace `global.db` with your copy. Deleting `global.db` clears application settings and the workspace list. It does not delete the project folder on disk. To restore chat for one workspace, replace that workspace's `workspace.db` the same way.