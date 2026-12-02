# demo-llm: a confdb demo with an LLM manager and an LLM runner

Two snaps share configuration through [confdb](https://snapcraft.io/docs/explanation/how-snaps-work/confdb-configuration-mechanism/) without ever calling each other:

- **`demo-llm-manager`** owns the *desired* settings: which model, context length, temperature, on/off. Its `change-view` hook validates every change before snapd commits it.
- **`demo-llm-runner`** runs the model server. Its `observe-view` hook learns about committed changes and the server reloads. It also owns the *live* status, which snapd fetches from it through a `load-view` hook whenever someone reads it.

Prompts and answers never go through confdb. Clients talk to the runner's HTTP API (OpenAI-compatible) at the endpoint published in the status.

The runner uses a **mock engine** so the whole demo runs in seconds with no model download. It echoes prompts and the applied settings instead of performing inference.

## How it works

```mermaid
flowchart LR
  user([admin / scripts]) -- "sudo demo-llm-manager use tiny-mock" --> mgr
  subgraph mgr [demo-llm-manager]
    cv[change-view-llm-admin<br/>validate, add defaults]
  end
  subgraph snapd [snapd confdb: demo-llm]
    settings[(settings, catalog<br/>persisted)]
    status_read[Read status view]
    status[(status<br/>ephemeral)]
  end
  subgraph run [demo-llm-runner]
    ov[observe-view-llm-runtime<br/>save desired.json]
    lv[load-view-llm-status<br/>read status.json]
    srv[server daemon<br/>mock-llm-server :8326]
  end
  mgr -- "write via admin view" --> settings
  settings -- "notify after commit" --> ov
  ov -. "desired.json" .-> srv
  srv -. "status.json" .-> lv
  reader([status reader]) -- "snap get .../status" --> status_read
  status_read -- "invoke load-view hook" --> lv
  lv -- "populate read transaction" --> status
  status -- "return live values" --> reader
  client([chat client]) -- "HTTP /v1/chat/completions" --> srv
```

| Data | Custodian (owner) | Stored | Why |
| --- | --- | --- | --- |
| `settings.*`: model, context-length, temperature, device, threads, enabled | manager | persisted in snapd | desired state, survives reboots and reinstalls |
| `catalog.*`: allowed models, engine (`mock`), max-context, min-memory-mb | manager | persisted in snapd | the policy the manager validates against |
| `status.*`: state, model, engine, endpoint, error, updated | runner | **ephemeral** | the truth lives in the running server; snapd only caches it |

### The schema: one view per audience

Source: [`confdb/demo-llm-schema.yaml`](confdb/demo-llm-schema.yaml)

| View | Access | Plugged by | Role |
| --- | --- | --- | --- |
| `admin` | settings, catalog: read-write | manager `llm-admin` | custodian (has `change-view`) |
| `runtime` | settings, catalog: read | runner `llm-runtime`; manager `llm-runtime` | runner observes; manager is custodian (no hooks) |
| `status` | status: read | runner `llm-status`; manager `llm-status`; any dashboard | runner is custodian (has `load-view`) |
| `status-provider` | status: read-write | runner `llm-status-provider` | runner-internal write path |

Two snapd rules shape this design. Both were checked against the current confdb specifications (snapd 2.78):

1. **Every view needs a connected custodian.** Hooks such as `change-view` and `load-view` run only for custodians *of the view being accessed*. That is why the manager is also a (hook-less) custodian of `runtime`.
2. **`load-view` writes through a writable view.** `status` is read-only for everyone, so the runner's `load-view` hook fills it in through `status-provider`, a read-write view of the same storage that only the runner plugs.

More detail, with sequence diagrams for a write and a read: [docs/architecture.md](docs/architecture.md).

## Repository layout

```
confdb/demo-llm-schema.yaml          schema source (views + storage), rendered by the scripts
manager/                             demo-llm-manager snap
  snap/snapcraft.yaml
  snap/hooks/change-view-llm-admin   validation + defaults
  src/bin/demo-llm-manager           user CLI (no account ID needed)
  src/lib/demo_llm_common.py         snapctl helpers
runner/                              demo-llm-runner snap
  snap/snapcraft.yaml
  snap/hooks/observe-view-llm-runtime
  snap/hooks/load-view-llm-status
  src/bin/run-server                 supervisor daemon
  src/bin/mock-llm-server            OpenAI-compatible mock engine
scripts/                             numbered steps, run in order
docs/architecture.md                 what happens, step by step
```

## Requirements

- Ubuntu 24.04 or newer (a throwaway VM is ideal: `multipass launch 24.04 -n confdb-lab -c 2 -m 8G -d 20G`)
- Recent `snapd`, and `snapcraft` (`sudo snap install snapcraft --classic`)
- LXD for building (`sudo snap install lxd && sudo lxd init --auto`), or build with `SNAPCRAFT_ARGS=--destructive-mode`
- `python3-yaml` or `yq`, plus `curl`
- A Snap Store account with a registered key (`snapcraft login`, `snapcraft create-key demo-llm`, `snapcraft register-key demo-llm`). Your account ID is public (it appears in every assertion you sign), so it is fine in configs. Your **keys and login exports are secret**.

## Quick start

```bash
scripts/00-check-prereqs.sh       # checks tools, enables experimental.confdb
scripts/01-configure.sh           # writes config.env with your account ID and key name
scripts/02-publish-schema.sh      # signs the schema LOCALLY and acks it (nothing uploaded)
scripts/03-build.sh               # builds both snaps with your account ID filled in
scripts/04-install.sh             # installs with --dangerous and connects the plugs
scripts/05-demo.sh                # guided walkthrough (PAUSE=1 to go step by step)
```

In a second terminal, `scripts/watch-hooks.sh` shows every hook as it fires.

If the repository is on a VM shared mount (such as `/work`), build on the VM's
native filesystem to avoid permission and rename errors:

```bash
export BUILD_DIR="$HOME/demo-llm-build"
scripts/03-build.sh
scripts/04-install.sh
```

Keep the same `BUILD_DIR` exported in later sessions when using the scripts.
Without an override, it defaults to `build/` inside the repository.

Afterwards you can drive it yourself:

```bash
sudo demo-llm-manager show                      # settings + catalog
sudo demo-llm-manager status                    # live status (runs the runner's load-view hook)
sudo demo-llm-manager set temperature=0.3       # validated by change-view, applied by the runner
sudo demo-llm-manager chat "Hi there"           # HTTP straight to the runner
sudo demo-llm-manager disable | enable
```

The same data through the generic snap commands (here the account ID is needed):

```bash
source config.env
sudo snap get -d $ACCOUNT_ID/demo-llm/admin
sudo snap set $ACCOUNT_ID/demo-llm/admin settings.temperature=0.5
sudo snap get -d $ACCOUNT_ID/demo-llm/status
```

## What happens, step by step

**`sudo demo-llm-manager use tiny-mock`**

1. The CLI runs `snapctl set --view -t :llm-admin settings.model="tiny-mock"`. Inside the snap, the plug name replaces the long `<account-id>/demo-llm/admin`.
2. snapd checks the path against the `admin` view rules and the value against the storage schema (a name pattern). A violation is rejected here, before any hook runs.
3. snapd runs **`change-view-llm-admin`** in the manager. It sees the proposed data, checks the catalog, context and memory, and adds missing defaults with `snapctl set`. Or it rejects the change with `snapctl fail "<reason>"`, which is shown to the caller.
4. snapd **commits**.
5. snapd runs **`observe-view-llm-runtime`** in the runner, because the write touched storage that the `runtime` view exposes. The hook writes `desired.json` and returns immediately. The snap that made the change (the manager) is not notified of its own write.
6. The runner's **server daemon** notices the new `desired.json` within 2 seconds. It stops the old engine, starts the new one (state `loading`), and marks the model `ready` once `/health` answers.

**`sudo demo-llm-manager status`** (or `snap get .../status`)

1. `status.*` is ephemeral, so snapd runs **`load-view-llm-status`** in the runner (the custodian of `status`).
2. The hook reads `status.json` from the daemon and writes it into the read transaction through `:llm-status-provider`.
3. snapd returns the values, filtered by the reader's view.

Use `snap changes` and `snap tasks <id>` to see these hook tasks for any change.

## Doing it by hand

The scripts only automate standard commands. Without them:

1. `sudo snap set system experimental.confdb=true`
2. Replace `YOUR_ACCOUNT_ID` in `confdb/demo-llm-schema.yaml` and both `snap/snapcraft.yaml` files.
3. Create the assertion, either way:
   - **Local** (no upload): set `revision` and `timestamp` (`date -Iseconds --utc`), convert to JSON (`yq -o=json confdb/demo-llm-schema.yaml > demo-llm.json`), then `snap sign -k <key> demo-llm.json > demo-llm.assert` and `sudo snap ack demo-llm.assert`. If ack complains about a missing prerequisite, ack your `account` and `account-key` assertions first (`snap known --remote account account-id=<id>`, `snap known --remote account-key public-key-sha3-384=<sha from snap keys>`).
   - **Store**: `snapcraft edit-confdb-schema <account-id> demo-llm --key-name=<key>`, and paste `views:` and `body:` into the editor.
4. `snapcraft pack` in `manager/` and `runner/`, then `sudo snap install --dangerous ./*.snap`.
5. Connect `demo-llm-manager:llm-admin`, `:llm-runtime`, `:llm-status` and `demo-llm-runner:llm-runtime`, `:llm-status`, `:llm-status-provider` with `sudo snap connect`.

> [!IMPORTANT]
> snapd expects the storage body as JSON with 2-space indentation and sorted keys. `scripts/lib/render_assertion.py` normalises it for you. When editing by hand, keep that layout.

## The full log of running the demo

```console
ubuntu@confdb-lab:/work$ scripts/00-check-prereqs.sh 
snapd
$ snap version
snap          2.78
snapd         2.78
series        16
ubuntu        24.04
kernel        6.8.0-147-generic
architecture  amd64
==> confdb is experimental and changes between releases: use the newest snapd.
==> If something fails later, try: sudo snap refresh snapd --edge
confdb feature flag
$ sudo snap set system experimental.confdb=true
error: access denied (try with sudo)
==> experimental.confdb=
tools
==> YAML parser: python3-yaml
==> snapcraft 9.2.2
build backend
==> LXD is installed (snapcraft's default build backend)
store login (needed for your account ID and signing key)
username: mbarzegary
id: yV6HdxB7Em2sDGwa9iEabbx4Ia5ufdk3
==> next: scripts/01-configure.sh


ubuntu@confdb-lab:/work$ scripts/01-configure.sh 
==> wrote /work/config.env (ACCOUNT_ID=yV6HdxB7Em2sDGwa9iEabbx4Ia5ufdk3, KEY_NAME=demo-llm)
warning: signing key 'demo-llm' not found. Create and register it once:
    snapcraft create-key demo-llm
    snapcraft register-key demo-llm
==> next: scripts/02-publish-schema.sh
ubuntu@confdb-lab:/work$ snapcraft create-key demo-llm
Passphrase: 
Confirm passphrase: 
ubuntu@confdb-lab:/work$ snapcraft register-key demo-llm
Enter your Ubuntu One e-mail address and password.
If you do not have an Ubuntu One account, you can create one at https://snapcraft.io/account
Email: 
Password: 
Second-factor auth: 
Done. 


ubuntu@confdb-lab:/work$ scripts/02-publish-schema.sh 
==> rendering demo-llm revision 3
==> signing with key 'demo-llm' (you may be asked for its passphrase)
$ sudo snap ack /home/ubuntu/demo-llm-build/demo-llm.assert
schema known to this device:
type: confdb-schema
authority-id: yV6HdxB7Em2sDGwa9iEabbx4Ia5ufdk3
revision: 3
account-id: yV6HdxB7Em2sDGwa9iEabbx4Ia5ufdk3
name: demo-llm
summary: Demo - a manager snap controlling an LLM that runs in another snap
timestamp: 2026-12-02T16:00:53Z
views:
==> next: scripts/03-build.sh


ubuntu@confdb-lab:/work$ scripts/03-build.sh 
==> preparing manager in /home/ubuntu/demo-llm-build/src/manager
$ snapcraft pack
Packed demo-llm-manager_0.1_amd64.snap
==> preparing runner in /home/ubuntu/demo-llm-build/src/runner
$ snapcraft pack
Packed demo-llm-runner_0.1_amd64.snap
/home/ubuntu/demo-llm-build/demo-llm-manager_0.1_amd64.snap
/home/ubuntu/demo-llm-build/demo-llm-runner_0.1_amd64.snap
==> next: scripts/04-install.sh


ubuntu@confdb-lab:/work$ scripts/04-install.sh 
$ sudo snap install --dangerous /home/ubuntu/demo-llm-build/demo-llm-manager_0.1_amd64.snap
demo-llm-manager 0.1 installed
$ sudo snap install --dangerous /home/ubuntu/demo-llm-build/demo-llm-runner_0.1_amd64.snap
demo-llm-runner 0.1 installed
$ sudo snap connect demo-llm-manager:llm-admin
$ sudo snap connect demo-llm-manager:llm-runtime
$ sudo snap connect demo-llm-manager:llm-status
$ sudo snap connect demo-llm-runner:llm-runtime
$ sudo snap connect demo-llm-runner:llm-status
$ sudo snap connect demo-llm-runner:llm-status-provider
connections
Interface  Plug                          Slot      Notes
confdb     demo-llm-manager:llm-admin    :confdb   manual
confdb     demo-llm-manager:llm-runtime  :confdb   manual
confdb     demo-llm-manager:llm-status   :confdb   manual
Interface     Plug                                 Slot           Notes
confdb        demo-llm-runner:llm-runtime          :confdb        manual
confdb        demo-llm-runner:llm-status           :confdb        manual
confdb        demo-llm-runner:llm-status-provider  :confdb        manual
==> next: scripts/05-demo.sh


ubuntu@confdb-lab:/work$ scripts/05-demo.sh 
1. Start state: nothing selected, the runner reports 'stopped'
==> reading the status view makes snapd run the runner's load-view hook
$ sudo demo-llm-manager status
{
  "state": "stopped",
  "updated": "2026-12-02T16:02:49+00:00"
}
2. Add two mock models to the catalog (manager CLI -> admin view)
$ sudo demo-llm-manager catalog-add tiny-mock --max-context 4096 --min-memory-mb 64
$ sudo demo-llm-manager catalog-add huge-mock --max-context 32768 --min-memory-mb 10000000
$ sudo demo-llm-manager show
{
  "catalog": {
    "huge-mock": {
      "engine": "mock",
      "max-context": 32768,
      "min-memory-mb": 10000000
    },
    "tiny-mock": {
      "engine": "mock",
      "max-context": 4096,
      "min-memory-mb": 64
    }
  }
}
3. Select a model: change-view validates, observe-view notifies the runner
$ sudo demo-llm-manager use tiny-mock
==> defaults were added by the change-view hook:
$ sudo demo-llm-manager show
{
  "catalog": {
    "huge-mock": {
      "engine": "mock",
      "max-context": 32768,
      "min-memory-mb": 10000000
    },
    "tiny-mock": {
      "engine": "mock",
      "max-context": 4096,
      "min-memory-mb": 64
    }
  },
  "settings": {
    "context-length": 4096,
    "device": "auto",
    "enabled": true,
    "model": "tiny-mock",
    "temperature": 0.7,
    "threads": 4
  }
}
$ sudo demo-llm-manager wait-ready --timeout 60
  state=loading model=tiny-mock
  state=loading model=tiny-mock
  state=ready model=tiny-mock
$ sudo demo-llm-manager status
{
  "endpoint": "http://127.0.0.1:8326",
  "engine": "mock",
  "model": "tiny-mock",
  "state": "ready",
  "updated": "2026-12-02T16:03:05+00:00"
}
4. Use the model: prompts go over HTTP, not through confdb
$ sudo demo-llm-manager chat Hello from the confdb demo
[mock model=tiny-mock temperature=0.7 context=4096] You said: Hello from the confdb demo
5. Rejected changes (nothing reaches the runner)
==> schema violation (max 131072), rejected by snapd before any hook runs:
$ sudo demo-llm-manager set context-length=200000
error: snapctl: cannot write data: cannot accept element in "v1.settings.context-length": 200000 is greater than the allowed maximum 131072
==> rejected, as expected
==> context larger than the model allows, rejected by change-view:
$ sudo demo-llm-manager set context-length=8192
warning: expected this to be rejected, but it succeeded
==> not enough memory for huge-mock, rejected by change-view:
$ sudo demo-llm-manager use huge-mock
warning: expected this to be rejected, but it succeeded
==> unknown model, rejected by change-view:
$ sudo demo-llm-manager use does-not-exist
warning: expected this to be rejected, but it succeeded
==> removing the model that is in use, rejected by change-view:
$ sudo demo-llm-manager catalog-rm tiny-mock
warning: expected this to be rejected, but it succeeded
6. A valid change: the runner restarts its engine with the new settings
$ sudo demo-llm-manager set temperature=0.2
$ sudo demo-llm-manager wait-ready --timeout 60
  state=ready model=tiny-mock
$ sudo demo-llm-manager chat What temperature are you using?
[mock model=tiny-mock temperature=0.7 context=4096] You said: What temperature are you using?
7. The admin path: the same data through 'snap set' with the full view ID
$ sudo snap set yV6HdxB7Em2sDGwa9iEabbx4Ia5ufdk3/demo-llm/admin settings.enabled=false
$ sudo snap get -d yV6HdxB7Em2sDGwa9iEabbx4Ia5ufdk3/demo-llm/status
{
	"status": {
		"model": "tiny-mock",
		"state": "stopped",
		"updated": "2026-12-02T16:03:09+00:00"
	}
}
$ sudo snap set yV6HdxB7Em2sDGwa9iEabbx4Ia5ufdk3/demo-llm/admin settings.enabled=true
$ sudo demo-llm-manager wait-ready --timeout 60
  state=loading model=tiny-mock
  state=loading model=tiny-mock
  state=ready model=tiny-mock
8. What snapd did for the last change
ID   Status  Spawn               Ready               Summary
69   Done    today at 17:42 CET  today at 17:42 CET  Get confdb through "yV6HdxB7Em2sDGwa9iEabbx4Ia5ufdk3/demo-llm/status"
70   Done    today at 17:42 CET  today at 17:42 CET  Set confdb through "yV6HdxB7Em2sDGwa9iEabbx4Ia5ufdk3/demo-llm/admin"
71   Done    today at 17:42 CET  today at 17:42 CET  Set confdb through "yV6HdxB7Em2sDGwa9iEabbx4Ia5ufdk3/demo-llm/admin"
72   Done    today at 17:42 CET  today at 17:42 CET  Set confdb through "yV6HdxB7Em2sDGwa9iEabbx4Ia5ufdk3/demo-llm/admin"
73   Done    today at 17:42 CET  today at 17:42 CET  Get confdb through "yV6HdxB7Em2sDGwa9iEabbx4Ia5ufdk3/demo-llm/status"
74   Done    today at 17:42 CET  today at 17:42 CET  Get confdb through "yV6HdxB7Em2sDGwa9iEabbx4Ia5ufdk3/demo-llm/status"
75   Done    today at 17:42 CET  today at 17:42 CET  Get confdb through "yV6HdxB7Em2sDGwa9iEabbx4Ia5ufdk3/demo-llm/status"
76   Error   today at 17:42 CET  today at 17:42 CET  Set confdb through "yV6HdxB7Em2sDGwa9iEabbx4Ia5ufdk3/demo-llm/admin"
77   Error   today at 17:42 CET  today at 17:42 CET  Set confdb through "yV6HdxB7Em2sDGwa9iEabbx4Ia5ufdk3/demo-llm/admin"
78   Error   today at 17:42 CET  today at 17:42 CET  Set confdb through "yV6HdxB7Em2sDGwa9iEabbx4Ia5ufdk3/demo-llm/admin"
79   Error   today at 17:42 CET  today at 17:42 CET  Set confdb through "yV6HdxB7Em2sDGwa9iEabbx4Ia5ufdk3/demo-llm/admin"
80   Done    today at 17:42 CET  today at 17:42 CET  Set confdb through "yV6HdxB7Em2sDGwa9iEabbx4Ia5ufdk3/demo-llm/admin"
81   Done    today at 17:42 CET  today at 17:42 CET  Get confdb through "yV6HdxB7Em2sDGwa9iEabbx4Ia5ufdk3/demo-llm/status"
82   Done    today at 17:42 CET  today at 17:42 CET  Get confdb through "yV6HdxB7Em2sDGwa9iEabbx4Ia5ufdk3/demo-llm/status"
83   Done    today at 17:42 CET  today at 17:42 CET  Set confdb through "yV6HdxB7Em2sDGwa9iEabbx4Ia5ufdk3/demo-llm/admin"
84   Done    today at 17:42 CET  today at 17:42 CET  Get confdb through "yV6HdxB7Em2sDGwa9iEabbx4Ia5ufdk3/demo-llm/status"
85   Done    today at 17:42 CET  today at 17:42 CET  Set confdb through "yV6HdxB7Em2sDGwa9iEabbx4Ia5ufdk3/demo-llm/admin"
86   Done    today at 17:42 CET  today at 17:42 CET  Get confdb through "yV6HdxB7Em2sDGwa9iEabbx4Ia5ufdk3/demo-llm/status"
87   Done    today at 17:42 CET  today at 17:42 CET  Get confdb through "yV6HdxB7Em2sDGwa9iEabbx4Ia5ufdk3/demo-llm/status"
88   Done    today at 17:42 CET  today at 17:42 CET  Get confdb through "yV6HdxB7Em2sDGwa9iEabbx4Ia5ufdk3/demo-llm/status"
89   Done    today at 17:42 CET  today at 17:42 CET  Get confdb through "yV6HdxB7Em2sDGwa9iEabbx4Ia5ufdk3/demo-llm/status"
==> immediate schema rejections may have no change entry; their errors appear above
==> tasks and rejection details for failed change 76
$ snap tasks 76
Status  Spawn               Ready               Summary
Undone  today at 17:42 CET  today at 17:42 CET  Clears the ongoing confdb transaction from state (on error)
Error   today at 17:42 CET  today at 17:42 CET  Run hook change-view-llm-admin of snap "demo-llm-manager"
Hold    today at 17:42 CET  today at 17:42 CET  Commit changes to confdb (yV6HdxB7Em2sDGwa9iEabbx4Ia5ufdk3/demo-llm/admin)
Hold    today at 17:42 CET  today at 17:42 CET  Run hook observe-view-llm-runtime of snap "demo-llm-runner"
Hold    today at 17:42 CET  today at 17:42 CET  Clears the ongoing confdb transaction from state

......................................................................
Run hook change-view-llm-admin of snap "demo-llm-manager"

2026-12-02T17:42:15+01:00 ERROR run hook "change-view-llm-admin": 
-----
2026-12-02T17:42:15 [demo-llm-manager] change-view: proposed settings={'context-length': 8192, 'device': 'auto', 'enabled': True, 'model': 'tiny-mock', 'temperature': 0.2, 'threads': 4} catalog=['huge-mock', 'tiny-mock']
2026-12-02T17:42:15 [demo-llm-manager] REJECT: context-length 8192 exceeds max-context 4096 of 'tiny-mock'
-----

==> tasks and rejection details for failed change 77
$ snap tasks 77
Status  Spawn               Ready               Summary
Undone  today at 17:42 CET  today at 17:42 CET  Clears the ongoing confdb transaction from state (on error)
Error   today at 17:42 CET  today at 17:42 CET  Run hook change-view-llm-admin of snap "demo-llm-manager"
Hold    today at 17:42 CET  today at 17:42 CET  Commit changes to confdb (yV6HdxB7Em2sDGwa9iEabbx4Ia5ufdk3/demo-llm/admin)
Hold    today at 17:42 CET  today at 17:42 CET  Run hook observe-view-llm-runtime of snap "demo-llm-runner"
Hold    today at 17:42 CET  today at 17:42 CET  Clears the ongoing confdb transaction from state

......................................................................
Run hook change-view-llm-admin of snap "demo-llm-manager"

2026-12-02T17:42:15+01:00 ERROR run hook "change-view-llm-admin": 
-----
2026-12-02T17:42:15 [demo-llm-manager] change-view: proposed settings={'context-length': 4096, 'device': 'auto', 'enabled': True, 'model': 'huge-mock', 'temperature': 0.2, 'threads': 4} catalog=['huge-mock', 'tiny-mock']
2026-12-02T17:42:15 [demo-llm-manager] REJECT: 'huge-mock' needs 10000000 MB of available memory, this machine has 7245 MB
-----

==> tasks and rejection details for failed change 78
$ snap tasks 78
Status  Spawn               Ready               Summary
Undone  today at 17:42 CET  today at 17:42 CET  Clears the ongoing confdb transaction from state (on error)
Error   today at 17:42 CET  today at 17:42 CET  Run hook change-view-llm-admin of snap "demo-llm-manager"
Hold    today at 17:42 CET  today at 17:42 CET  Commit changes to confdb (yV6HdxB7Em2sDGwa9iEabbx4Ia5ufdk3/demo-llm/admin)
Hold    today at 17:42 CET  today at 17:42 CET  Run hook observe-view-llm-runtime of snap "demo-llm-runner"
Hold    today at 17:42 CET  today at 17:42 CET  Clears the ongoing confdb transaction from state

......................................................................
Run hook change-view-llm-admin of snap "demo-llm-manager"

2026-12-02T17:42:15+01:00 ERROR run hook "change-view-llm-admin": 
-----
2026-12-02T17:42:15 [demo-llm-manager] change-view: proposed settings={'context-length': 4096, 'device': 'auto', 'enabled': True, 'model': 'does-not-exist', 'temperature': 0.2, 'threads': 4} catalog=['huge-mock', 'tiny-mock']
2026-12-02T17:42:15 [demo-llm-manager] REJECT: model 'does-not-exist' is not in the catalog; add it with: demo-llm-manager catalog-add does-not-exist ...
-----

==> tasks and rejection details for failed change 79
$ snap tasks 79
Status  Spawn               Ready               Summary
Undone  today at 17:42 CET  today at 17:42 CET  Clears the ongoing confdb transaction from state (on error)
Error   today at 17:42 CET  today at 17:42 CET  Run hook change-view-llm-admin of snap "demo-llm-manager"
Hold    today at 17:42 CET  today at 17:42 CET  Commit changes to confdb (yV6HdxB7Em2sDGwa9iEabbx4Ia5ufdk3/demo-llm/admin)
Hold    today at 17:42 CET  today at 17:42 CET  Run hook observe-view-llm-runtime of snap "demo-llm-runner"
Hold    today at 17:42 CET  today at 17:42 CET  Clears the ongoing confdb transaction from state

......................................................................
Run hook change-view-llm-admin of snap "demo-llm-manager"

2026-12-02T17:42:16+01:00 ERROR run hook "change-view-llm-admin": 
-----
2026-12-02T17:42:16 [demo-llm-manager] change-view: proposed settings={'context-length': 4096, 'device': 'auto', 'enabled': True, 'model': 'tiny-mock', 'temperature': 0.2, 'threads': 4} catalog=['huge-mock']
2026-12-02T17:42:16 [demo-llm-manager] REJECT: cannot remove 'tiny-mock' from the catalog while it is the selected model
-----

```

The four `Error` changes are **intentional policy rejections**, demonstrating the manager's validation hook. Change IDs below come from the example run above; they will differ on your device.

| Change | Why it failed | Evidence in the task output |
| --- | --- | --- |
| 76 | Requested context length `8192` exceeds `tiny-mock`'s limit of `4096`. | `REJECT: context-length 8192 exceeds max-context 4096` |
| 77 | `huge-mock` requires more available memory than the VM has. | `REJECT: 'huge-mock' needs 10000000 MB ...` |
| 78 | The requested model is not registered in the catalog. | `REJECT: model 'does-not-exist' is not in the catalog` |
| 79 | The currently selected model cannot be removed from the catalog. | `REJECT: cannot remove 'tiny-mock' ... while it is the selected model` |

For each rejection, the validation hook has status **`Error`**, while the commit and observer tasks remain **`Hold`**: the invalid configuration was not committed or delivered to the runner. **`Undone`** indicates rollback handling. Other **`Done`** entries represent successful writes and status reads.

The `context-length=200000` schema violation is rejected before a change is created, so its error appears earlier in the terminal rather than in this summary.

> **snapd 2.78 limitation:** `snapctl` can return exit status `0` despite a hook rejection. The failed change and its task details reveal the actual outcome.

More detail on this bug is documented in: [docs/bug-explained.md](docs/bug-explained.md).

## Mock model catalog

Catalog entries describe simulated models and the policy the manager enforces:

```bash
sudo demo-llm-manager catalog-add tiny-mock --max-context 4096 --min-memory-mb 64
sudo demo-llm-manager use tiny-mock
```

`--engine` defaults to `mock`; existing commands using `--engine mock` still work.
The catalog and status keep the `engine` field for compatibility. Existing
mock configurations need no data reset. The stored `device` and `threads`
settings and their defaults are also retained for compatibility, but do not
affect the mock server. Model files and downloads are not used.

After updating an existing installation, sign and acknowledge the new schema
with `scripts/02-publish-schema.sh --local`, rebuild both snaps with
`scripts/03-build.sh`, and update both installed snaps from the new artifacts.
Keep the same `BUILD_DIR` override, if set.

## Regression tests

From the repository root inside `confdb-lab`, run:

```bash
python3 -m unittest discover -s tests -v
```

These standard-library tests cover the default mock engine, compatibility with
`--engine mock` and existing mock settings, and rejection of unsupported engines.
They mock confdb writes and process launches, so no installed snaps, root access,
or running server are needed. The tests also run in CI.

## Schema hygiene: test without leaving traces

- **`02-publish-schema.sh --local` (default)** signs the assertion on your machine and acks it on this device only. Nothing is uploaded to the Store.
- **`--store`** uploads it with `snapcraft edit-confdb-schema`. This is needed when you publish snaps that should auto-connect. Store schemas **cannot be deleted**, so use a test name (for example change `name:` to `demo-llm-test`, and the views in both snapcraft.yaml files), or try the Store's staging environment first.
- Re-running `02-publish-schema.sh` after an edit bumps the revision. A schema change with an unchanged revision is not picked up.
- Assertions cannot be removed from a device. A throwaway VM keeps your main machine clean.

## Design notes and limits

- `observe-view` must return quickly: hooks block the transaction. The mock simulates model loading, so the hook only writes a file and the daemon does the work.
- confdb is shared state with change notifications, not an RPC channel. Use it for "what should run", never for prompts or streaming.
- Writes need root (`sudo`), as with `snap set`.
- Context and memory limits demonstrate manager-side policy; the mock does not allocate model weights or a real context buffer.

## Further reading

- [Confdb configuration mechanism](https://snapcraft.io/docs/explanation/how-snaps-work/confdb-configuration-mechanism/)
- [Configure snaps with confdb](https://snapcraft.io/docs/how-to-guides/manage-snaps/configure-snaps-with-confdb/)
- [confdb-schema assertion reference](https://documentation.ubuntu.com/core/reference/assertions/confdb-schema/)
- [canonical/proxy-confdb-demo](https://github.com/canonical/proxy-confdb-demo): the official demo
