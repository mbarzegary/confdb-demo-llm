# Confdb rejection bug explained

## Environment

Testing takes place inside the Multipass VM `confdb-lab`:

| Component | Version |
| --- | --- |
| Ubuntu | 24.04, amd64 |
| snap / snapd | 2.78 |
| Kernel | 6.8.0-147-generic |

The findings below are based on the VM output supplied during debugging and
inspection of the repository and upstream snapd source. No commands were
executed on the host machine to reproduce the failures.

## Misleading "expected this to be rejected, but it succeeded" warnings

Source of the warnings: [`scripts/05-demo.sh`](../scripts/05-demo.sh),
function `expect_fail()`.

The script runs commands intended to violate the manager's policy. It expects
a nonzero exit status. Instead, the commands return zero, so it prints:

```text
warning: expected this to be rejected, but it succeeded
```

**These warnings do not mean that the invalid data was committed.**

The manager hook is running and rejecting the changes correctly:
[`manager/snap/hooks/change-view-llm-admin`](../manager/snap/hooks/change-view-llm-admin).

The supplied hook log contains these rejection messages:

```text
REJECT: context-length 8192 exceeds max-context 4096 of 'tiny-mock'
REJECT: 'huge-mock' needs 10000000 MB of available memory, this machine has 7247 MB
REJECT: model 'does-not-exist' is not in the catalog; add it with: demo-llm-manager catalog-add does-not-exist ...
REJECT: cannot remove 'tiny-mock' from the catalog while it is the selected model
```

The VM's `snap changes` output independently confirms that changes 28 through
31 have status `Error`. Reading the configuration afterward shows:

| Field | Value after rejection |
| --- | --- |
| Selected model | `tiny-mock` |
| Context length | `4096` |
| Catalog | `tiny-mock` and `huge-mock` are both still present |
| Temperature | `0.2` (a later, valid change) |

Thus the policy checks worked and the failed transactions did not commit.

### Direct snapctl reproduction (2026-12-02, VM terminal)

The following user-supplied transcript reproduces the problem without the
manager CLI's Python helpers or the demo script:

```console
ubuntu@confdb-lab:/work$ sudo snap run --shell demo-llm-manager.sh

root@confdb-lab:/var/lib/snapd/void# snapctl set --view -t :llm-admin 'settings.model="does-not-exist"'

root@confdb-lab:/var/lib/snapd/void# printf 'snapctl exit status: %s\n' "$?"
snapctl exit status: 0

root@confdb-lab:/var/lib/snapd/void# snapctl get --view -d :llm-admin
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
        "temperature": 0.2,
        "threads": 4
    }
}

root@confdb-lab:/var/lib/snapd/void# exit
exit

ubuntu@confdb-lab:/work$ snap changes | tail -n 6
31   Error   today at 14:37 CET  today at 14:37 CET  Set confdb through "yV6HdxB7Em2sDGwa9iEabbx4Ia5ufdk3/demo-llm/admin"
32   Done    today at 14:37 CET  today at 14:37 CET  Set confdb through "yV6HdxB7Em2sDGwa9iEabbx4Ia5ufdk3/demo-llm/admin"
33   Done    today at 14:37 CET  today at 14:37 CET  Get confdb through "yV6HdxB7Em2sDGwa9iEabbx4Ia5ufdk3/demo-llm/status"
34   Done    today at 14:37 CET  today at 14:37 CET  Get confdb through "yV6HdxB7Em2sDGwa9iEabbx4Ia5ufdk3/demo-llm/status"
35   Error   today at 16:32 CET  today at 16:32 CET  Set confdb through "yV6HdxB7Em2sDGwa9iEabbx4Ia5ufdk3/demo-llm/admin"
```

**Expected:** selecting a nonexistent model is rejected and `snapctl` returns a
nonzero exit status with the rejection reason.

**Actual:** `snapctl` prints no error and returns `0`, although change 35 has status
`Error` and the selected model remains `tiny-mock`. Capturing `$?` immediately
after `snapctl` establishes that the success status is from `snapctl` itself,
not from a later command. This isolates the misleading success result from
the repository's manager CLI and `expect_fail()` wrapper.

### Why the caller still reports success

```text
scripts/05-demo.sh
  -> manager/src/bin/demo-llm-manager
  -> manager/src/lib/demo_llm_common.py (view_set / view_unset)
  -> snapctl set / unset --view
  -> snapd confdb transaction
```

The Python helpers use `subprocess.run(..., check=True)`. The CLI relies on
`snapctl` returning nonzero to detect a failed write. Schema errors detected
before the hook transaction runs propagate correctly; for example, setting
`context-length=200000` produces an error about the schema maximum of `131072`.
Hook-driven transaction failures do not reach the caller in the same way.

The upstream snapd source inspected during debugging is
`overlord/confdbstate/confdbstate.go`, function `WriteConfdbFromSnap()`.

The function waits for the transaction cleanup task to reach a ready status,
then returns `nil` without checking whether the transaction/change failed.
Here, **"ready" is a terminal task status, not proof of success**.

This explains the observed behavior on snapd 2.78: the transaction fails, but
`snapctl` returns success, so the manager CLI and `expect_fail()` see success.
The installed snapd binary was not rebuilt or instrumented; this diagnosis
combines the observed behavior with the upstream implementation inspected.

Relevant upstream source:

- [`WriteConfdbFromSnap()` in confdbstate.go](https://github.com/canonical/snapd/blob/master/overlord/confdbstate/confdbstate.go)
- [`snapctl fail` implementation](https://github.com/canonical/snapd/blob/master/overlord/hookstate/ctlcmd/fail.go)

The links track `master` and may change. The missing error propagation belongs
in snapd; the demo's warnings are a consequence, not evidence that validation
was bypassed.

An earlier suspicion was that `view_get()` silently returning `{}` on read errors
was causing validation to be skipped. That helper does have this behavior,
but the supplied logs rule it out as the explanation for these rejections.

The hook rejection warnings reflect missing error propagation in snapd, not
failed policy enforcement.