# Remote knowledge and brain clients

Optional HTTP clients for hosted Knowledge Base and Brain APIs. They implement the same `IKnowledgeBackend` / `IBrainBackend` contracts as local SQLite, composed in [`uKnowledgeBackend.pas`](../../uKnowledgeBackend.pas) and [`uBrainBackend.pas`](../../uBrainBackend.pas).

| Unit | Role |
| --- | --- |
| [`uRemoteHttp.pas`](uRemoteHttp.pas) | Shared `POST` + JSON seam (`fphttpclient`); settings via `remote.knowledge.*` / `remote.brain.*` in `global.db` |
| [`uRemoteKnowledgeBackend.pas`](uRemoteKnowledgeBackend.pas) | Parse remote search JSON; no SQL |
| [`uRemoteBrainBackend.pas`](uRemoteBrainBackend.pas) | Remote `list` / `add` JSON; no SQL |

Both features default **off**. Local results are always returned first; timeouts and HTTP errors do not raise into the agent loop. Secrets use `EncryptSecret` (`lca-sec:v2:`) like other API keys.

See `tests/test_remote_backends` and `future-plan/Lazarus_Embedded_Storage_and_Vector_Plan.md`.