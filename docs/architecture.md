# Architecture

## Components

| Component | What it is | Talks to |
| --- | --- | --- |
| `demo-llm-manager` CLI | `src/bin/demo-llm-manager` | confdb (`:llm-admin`, `:llm-status`) and the runner's HTTP endpoint (chat only) |
| `change-view-llm-admin` | manager hook, custodian of `admin` | confdb transaction only |
| `observe-view-llm-runtime` | runner hook, observer of `runtime` | writes `$SNAP_COMMON/desired.json` |
| `load-view-llm-status` | runner hook, custodian of `status` | reads `$SNAP_COMMON/status.json`, writes into the read transaction via `:llm-status-provider` |
| `demo-llm-runner.server` | daemon `src/bin/run-server` | reads `desired.json`, runs the engine, writes `status.json` |
| mock engine | `mock-llm-server` on `127.0.0.1:8326` | HTTP clients |

The two snaps never call each other. Everything they share goes through snapd.

## A write: selecting a model

```mermaid
sequenceDiagram
  autonumber
  actor A as admin
  participant CLI as manager CLI
  participant D as snapd (confdb)
  participant CV as manager: change-view-llm-admin
  participant OV as runner: observe-view-llm-runtime
  participant S as runner: server daemon
  A->>CLI: sudo demo-llm-manager use tiny-mock
  CLI->>D: snapctl set --view :llm-admin settings.model="tiny-mock"
  D->>D: check admin view rules + storage schema
  D->>CV: run hook (sees proposed data)
  CV->>D: snapctl set ... defaults  (or snapctl fail "reason")
  D->>D: commit
  D->>OV: run hook (runtime view affected, caller is not notified)
  OV->>OV: write desired.json, return
  D-->>CLI: done (or the rejection reason)
  S->>S: poll: desired.json changed
  S->>S: stop old engine, start new (state=loading)
  S->>S: /health OK (state=ready)
```

Failure behaviour:

| Step fails | Result |
| --- | --- |
| 3 (rules or schema) | rejected immediately, no hook runs |
| 4 (`snapctl fail` or non-zero exit) | whole transaction aborted, nothing committed |
| 7 (observe-view) | logged by snapd, the commit stands (observers cannot veto) |
| engine start | `status.state=error` with a message, settings unchanged |

## A read: asking for the status

```mermaid
sequenceDiagram
  autonumber
  actor A as anyone allowed
  participant D as snapd (confdb)
  participant LV as runner: load-view-llm-status
  participant F as status.json
  A->>D: snap get <acc>/demo-llm/status  (or snapctl get --view :llm-status)
  D->>D: status.* is ephemeral -> custodian must load it
  D->>LV: run hook
  LV->>F: read live status (written by the daemon)
  LV->>D: snapctl set --view :llm-status-provider status={...}
  D-->>A: values, filtered by the reader's view
```

## Why these choices

| Decision | Reason |
| --- | --- |
| Manager is the only custodian of `admin` | One place for policy; the runner can never be told something invalid |
| Runner is custodian of `status`, data is ephemeral | Only the runner knows the truth; `load-view` keeps every read fresh |
| Manager is also custodian of `runtime` (no hooks) | snapd refuses reads and writes through a view with no connected custodian |
| `status-provider` view | `load-view` can only write through a writable view; readers keep a read-only one |
| `observe-view` writes a file, the daemon reloads | Hooks block the transaction; the mock's simulated loading happens asynchronously |
| Prompts over HTTP | A confdb write is a transaction that runs hooks in several snaps: far too heavy for inference traffic |
| Mock catalog entries | Demonstrate model selection and policy without model files or downloads |

## Extending it

- **More runners**: key settings and status by runner name (`settings.{runner}.*`, `status.{runner}.*`) and give each runner a view on its own slice.
- **A dashboard snap**: plug `demo-llm/status` (read-only) and call the endpoint for chat.
- **Fleet control** (Ubuntu Core): delegate `<account>/demo-llm/admin` to an operator account with a `confdb-control` assertion.
