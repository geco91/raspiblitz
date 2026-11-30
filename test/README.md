# Running tests

For shutdown regressions, see [Watchdog and power-cycle tests](watchdog-shutdown.md).

## Install bats
```
sudo apt install bats
```

## Data-drive mount detection

`blitz.data-mounts.bats` runs the actual `blitz.data.sh status` script against
small tmpfs filesystems, with hardware enumeration and unrelated probes stubbed.
It checks ordinary root/storage/data mounts, PrivateTmp-style bind mounts,
mount paths containing spaces, an unmounted source, and a bind-only source.
It also sources the status output in the same way the debug report does.

Run it only in a disposable Linux container with mount-namespace privileges,
not on a RaspiBlitz or a container with host directories or devices attached.
For example, from the repository root (Docker must be using a Linux engine):

```sh
docker build -t raspiblitz-mount-tests - <<'DOCKERFILE'
FROM debian:bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends bats util-linux mawk && rm -rf /var/lib/apt/lists/*
DOCKERFILE
tar -cf - home.admin/config.scripts/blitz.data.sh test/blitz.data-mounts.bats test/fixtures/blitz.data-mounts.sh | \
  docker run --rm -i --privileged --network none -e BLITZ_DISPOSABLE_MOUNT_TEST=1 \
    raspiblitz-mount-tests bash -c 'mkdir /work; tar -xf - -C /work; bats --verbose-run /work/test/blitz.data-mounts.bats'
```

The tar stream copies only test inputs into the container. There are no host
bind mounts or real block-device fixtures. The opt-in environment variable
prevents accidental execution during ordinary Bats runs. No PostgreSQL tests
or services are needed.

## Run tests manually
```
bats --verbose-run ./bonus.postgresql-13.bats
bats --verbose-run ./bonus.postgresql-15.bats
bats --verbose-run ./bonus.btcpayserver.bats
bats --verbose-run ./bonus.lnbits.bats
bats --verbose-run ./lnbits-update-policy.bats
```

`bonus.btcpayserver.bats` stubs `sudo` and needs no RaspiBlitz, it also runs in CI
(`.github/workflows/btcpayserver-script-tests.yml`).

## Python unit tests
```
pip install requests
python3 -m unittest -v test_ip2tor_pay.py
```

## Offline kernel dependency regression (Linux)

Requires `bats`, `python3`, `apt-get`, and `dpkg`. From the repository root:

```
bats test/kernel-upgrade.bats
# Or without Bats:
python3 test/kernel_upgrade_solver.py
```

Run as an ordinary user; no sudo, node access, package installation, or reboot
is needed. The test extracts only the system upgrade argv from `build_sdcard.sh`,
`blitz.release.sh`, and `_bootstrap.sh`; it never executes those scripts. Real
APT reads a temporary file-only repository and isolated package status/config,
then runs `--simulate`. Tests cover the old command holding a new kernel ABI
dependency back, the production command accepting it, conflicts without removals,
explicit package holds, and rejection of a broken dependency that would require
APT to remove a package. The fixture packages are synthetic and do not
represent a published kernel or establish that any vulnerability is fixed.

The release command's source-list override is superseded by the local fixture;
repository selection, availability of vendor fixes, maintainer scripts, booting,
and the release `-quick` branch are outside this solver test. Existing flags
(including build `-f` and dpkg config options) are otherwise preserved.
The dedicated `test-kernel-upgrade.yml` workflow runs this regression without
triggering the unrelated PostgreSQL integration workflow.

## LNbits menu and wallet integration tests

Use a disposable RaspiBlitz installation with an installed, running LNbits predecessor, the **VoidWallet** backend, local-only test access, account creation enabled for the fixture, and either PostgreSQL or SQLite. Install the candidate scripts and keep the old LNbits service and data as the starting point. The runner uses the actual `admin` menu, `tmux`, Python 3, systemd and the local LNbits HTTP API. Its wallet has zero balance. The fixture stores its temporary wallet key in a root-only directory.

```bash
sudo install -d -m 0700 /run/raspiblitz-lnbits-e2e
sudo python3 test/lnbits-update-e2e.py prepare
# Save the full fixture here. Restore it before each independent update case.
sudo python3 test/lnbits-update-e2e.py retry
sudo python3 test/lnbits-update-e2e.py postgres-restore
```

The default predecessor is the official v1.7.0 commit. For a v1.2.1 fixture, pass `--from-commit 88b01e60795c488ae9fd8c2e634f3d218b901aaa` to an update case. `update` checks the menu, exact target revision, HTTP health, wallet ID, name and balance. `keep-stopped` checks the safe default after a failed backup, including a subsequent start attempt. `retry` repairs the backup destination while the error dialog is open and finishes the update. `failed-start` stops the first start of the updated service and retries from the visible error dialog. `stopped` checks that a previously inactive installation stays inactive after a successful command-line update.

Run `previous` on the **updated, healthy target version**. This case denies the release fetch locally, selects an explicit restart of the verified version and checks the wallet. Both v1.2.1 and v1.7.0 require the security update. Run `custom-unit` on a running fixture to verify that an effective systemd command with a different port is rejected before service interruption. On a healthy target, `interrupted` terminates the updater during a controlled failed systemd start, checks the persistent start guard, and recovers the wallet by retrying.

Run `postgres-restore` or `sqlite-restore` against the matching fixture after an update. Each case changes the test wallet name, rejects an unrelated archive, interrupts the first application start after a restore and checks the recovered wallet through its API. In operation the restore reports where the previous database or data directory was retained. Verify the recovered wallet before retiring that copy.

`postgres-pending` and `sqlite-pending` restore under a previous-format update hold. They verify the pending service state, the loss of restart eligibility after changing data, the upgrade of the hold and a successful retry. A PostgreSQL restore reuses the login configured in the existing local database URL.
