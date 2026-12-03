# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/) and this project adheres to
[Semantic Versioning](https://semver.org/).

## [Unreleased]

### Changed

- ci.yml's `gate` job gains `id-token: write`, so sdlc's scott-rules check can ask the Ashigaru Desk whether Scott approved a fenced rule change (a2271).
- **The `docker` client comes from Docker's static tarball** (29.10.0, pinned
  by sha256) instead of a `COPY --from` docker.io image, which the image job
  refuses once crunchtools/sdlc#287 ships (#73). Only the client is installed,
  as before.
- **CI is the fleet `ci.yml` (sdlc 0.15).** The old workflows are gone and
  their checks live in `sdlc.toml`. A pull request's check holds no RHSM
  secrets, so it skips the image's build, `bootc-lint` and scan; the image job
  runs all three at merge, then signs and promotes. `scripts/vm-smoke-test.sh`
  is `boot-command`, which sdlc does not run until crunchtools/sdlc#118: until
  then its assertions are not a gate. The `UPGRADE_STAMP` build argument is
  gone; the weekly rebuild relies on an uncached runner to re-run `dnf update`.
- Exedore runs two runner VMs at 16 GiB each (`GHA_VM_MEMORY`), GitHub's
  standard runner size, instead of five at 8 GiB; the slice allows 18G/20G (a2211), and only `gha-runner@1` runs.
  Public repos run on GitHub's runners, so these serve private repos.
- **Breaking: the runner is a RHEL bootc VM image** (RT #1664). The
  Containerfile now builds `quay.io/crunchtools/gha-runner` on
  `rhel10/rhel-bootc` (pinned by digest): podman, the docker CLI (pinned by
  digest) on podman's socket, and runner 2.338.2 verified by sha256. Each boot
  runs one job from a just-in-time config passed as the `gha.jitconfig`
  systemd credential, then powers off. The host's image cache mounts
  read-only from virtiofs tag `images` as an additional image store.
  `container.yml` builds it with RHSM, gates it (`bootc container lint` and
  `scripts/vm-smoke-test.sh`) and signs it.

### Added

- **An idle watchdog on the runner VMs** (a2211). On 2 Dec Exedore's only
  runner VM sat up for 12h, twice, while a job queued and no runner took it.
  `gha-runner-vm` now kills and restarts a slot whose runner has taken no job
  `GHA_IDLE_MAX_MINUTES` (120) after it started, and logs
  `gha-runner-vm: idle watchdog` at warning.
- **The runner slice is capped below Exedore's RAM** (a2211). It drops to
  `MemoryHigh=18G`/`MemoryMax=20G` from 26G/30G, which was above the host's
  28.7G and bounded nothing. One runner VM still gets its full 16G. Exedore
  stays on one runner (Scott, 2026-11-27); `gha-runner@2`'s `Restart=no`
  drop-in, `10-one-runner.conf`, is now in this directory.

- **A per-job wall-clock cap on the runner VMs** (a2192). One hung job held
  Exedore's only slot for 2h20m and every self-hosted check queued behind it.
  `gha-runner-vm` now times each job from the runner's `Running job:` line on
  the serial console; past `GHA_JOB_MAX_MINUTES` (90) it kills the VM, logs
  `gha-runner-vm: job cap exceeded` at err priority for Nagios, and the unit
  restarts into a fresh VM. Idle runners have no cap.

- `gha-runner-vm-promote sha256:<digest>`: the one command that swaps the VM
  image pin and starts the disk rebuild, digest-only so it can run unattended.
  While a disk build is already running, or another promote holds its lock,
  it changes nothing and exits 75: that oneshot read the old pin, and a second
  start would merge into it. It holds the lock while it waits, up to 30 s, for
  systemd to start the build; a start still queued after that reads the pin
  only when it runs, so a later promote supersedes it. Each backup gets a
  unique name.

### Fixed

- Every pull request failed sdlc's frozen-CHANGELOG check (a2280). The
  v1.1.4 and v1.1.5 tags predate their own sections, so the bullets under
  `[1.1.4]` and `[1.1.5]` read as added to released sections. Those notes are
  now paragraphs, which the check does not count.
- A runner VM's overlay disk and JIT config file now go when its job ends
  (a2192). `launch()`'s EXIT trap replaced the one that removed them, so each
  slot kept a multi-GB qcow2 until its next start.

- `.sdlc/bin/sdlc` is sdlc's current bootstrap again: cosign comes from Red Hat's hardened image on registry.access.redhat.com, never ghcr.io (a2130).
- **Jobs get a `HOME`.** `gha-runner.service` runs as root with no `User=`, so
  systemd set no `HOME`, and `sdlc`'s launcher (`set -u`) died on
  `HOME: unbound variable`. The unit sets `HOME=/root`; the smoke test checks it.
- **The VM base disk builds on the onsite disk.** bootc-image-builder's `/store`
  was an anonymous podman volume on Exedore's `/var` (6.6 GB free), which the
  3.4 GB image plus its ostree commit filled: `syncfs(repo): No space left on
  device`. `gha-runner-vm-disk` now mounts it from the build's work directory.
- **The VM image ships the tools jobs ran on**: git, the gh CLI (2.103.0,
  sha256-verified), skopeo, openssl, python3-pip and the browser libraries the
  container runner had. Without git, `actions/checkout` fell back to a REST
  tarball with no `.git` and `sdlc ci` refused with exit 2 ("git is not on
  PATH"); without gh, the dependency audit died on `FileNotFoundError: 'gh'`.
  Every cached-runner PR in the org failed both. The smoke test now checks
  them. shellcheck is EPEL-only on RHEL and stays out.

### Removed

- The rootless Fedora container image and its scripts (`entrypoint.sh`,
  `bind-sources.sh`, `job-completed.sh`, `smoke-test.sh`, `containers/`).
  Exedore's container runners keep 1.1.5 by digest until the VM slots
  replace them.

## [1.1.5] - 2026-11-22

<!-- The v1.1.4 and v1.1.5 tags were cut before these two sections were
written, so their notes are paragraphs, not bullets: sdlc counts bullets
added to a released section against the newest tag (a2280). -->

### Fixed

**`container:` jobs start without a `uses:`** (a1058). The runner always
bind-mounts `_work/_actions` and `_work/_tool` into a job container, but
podman, unlike docker, will not create a missing bind source, so `docker
create` died with `statfs /home/podman/_work/_actions: no such file or
directory` (exit 125) in any workflow with no `uses:`. The runner deletes
`_actions` at the start of every job, so no earlier step can hold it. A
new `bind-sources.sh` creates `_actions` and `_tool` and runs as the
runner's job-started hook (`ACTIONS_RUNNER_HOOK_JOB_STARTED`), which runs
after that delete and before "Initialize containers". The smoke test
reproduces the failure with the runner's `-v` flags and asserts the fix.

## [1.1.4] - 2026-11-21

### Fixed

**The build checks the base's rootless volumes** (a472 review). It fails
unless `/proc:/proc` is the only volume in the base's
`containers.rootless.conf.d/20-image_build.conf`. Our `volumes = []`
override would otherwise drop any volume a newer base adds, without a word.

**Nested containers get their own /proc** (a472, python-sdlc#75). The
base image's rootless drop-in `containers.rootless.conf.d/20-image_build.conf`
bind-mounts `/proc:/proc` into every container the runner starts. A nested
container saw the runner's PIDs beside its own PID namespace, so mypy 2.4's
`psutil.Process().cpu_affinity()` raised `NoSuchProcess` and `sdlc ci`
exited 2 with INTERNAL ERROR (16 of 16 attempts on exedore-cached1..4). A
`30-gha-runner.conf` drop-in clears that volume. Both units and the smoke
test start the runner with `unmask=/proc/*`, because the kernel refuses a
fresh procfs behind any masked `/proc` path, and `/sys` stays masked. The
smoke test asserts that a nested container's `/proc/1` shares its PID
namespace.

## [1.1.3] - 2026-11-21

### Security

- **Rekor verification is back for Red Hat images** (a364). Both Red Hat
  entries in `containers/policy.json` again require a Rekor SET checked
  against `/etc/pki/sigstore/REKOR-signing-key`, closing a358's temporary
  exception. Red Hat used a new Rekor log (logID `1231502a…`) only on
  2026-11-18 and signs into the shipped key's log again. An image is accepted
  when any one signature verifies, so a stray signature from the new log
  beside an old-log one is ignored. The smoke test now verifies ubi10-minimal
  and ubi10/ubi-init, pinned to a digest signed in both logs. Swapping either
  the signing key or the Rekor key for a throwaway P-256 key must fail with
  that check's own error. #44 stays open for the new log's key.

### Documentation

- **The cached store is outside the signature policy's reach** (a367).
  `deploy/exedore/README.md` records that Red Hat signature verification
  checks only at pull time. A layer an earlier job tampered with on a cached
  instance is reused by a later verified `--pull=always` build (measured), so
  purging Red Hat images between jobs would not close it. The pool is safe
  because nothing that ships or holds a secret runs on it. Keep it that way.

### Changed
- Gatehouse triage gets `review_result` from the review job, so a pull request
  whose review died before posting anything is held instead of passing.
- The container release runs constitution v1.51.0's `container-release.yml`
  (was v1.46.0) and grants it `issues: write`, so a failed scheduled rebuild
  opens an issue instead of only warning. A `v*` promote now also refuses an
  image whose `version` label names a different release of this repo.

## [1.1.2] - 2026-11-18

### Fixed

- **Red Hat images pull again, still signature-verified** (a358). From
  2026-11-18, Red Hat logs new sigstore signatures in a Rekor log (logID
  `1231502a…`) whose key no package ships yet. containers-common's policy
  checked every Rekor SET against `/etc/pki/sigstore/REKOR-signing-key`
  (logID `ca942090…`), so each freshly signed ubi10/ubi9 image was rejected
  ("cryptographic signature verification of Rekor SET failed"), and every
  build FROM ubi10 on the pool failed. The image now ships
  `/etc/containers/policy.json`. It still requires Red Hat's release3 sigstore
  signature for `registry.access.redhat.com` and `registry.redhat.io`, and
  drops only the Rekor SET requirement until Red Hat publishes the new key.
  The smoke test pulls ubi10-minimal with the shipped policy, and fails if
  the same policy with the wrong key accepts it.

- **The Exedore unit templates match what runs there** (a315). After the libssl
  outage, the deployed `gha-runner-{cached,uncached}@.service` run
  `quay.io/crunchtools/gha-runner@sha256:9f8aa398…` (1.1.1) with
  `--pull=missing` instead of `:main` with `--pull=newer`, so a merge no longer
  reaches the pool by itself. The repo copies now say the same.
  `deploy/exedore/README.md` "Promoting a new image" gives the steps: verify
  by digest, canary one uncached runner, then sed and reload.
  `scripts/deploy-units-test.sh`, run by `deploy-units-test.yml`, fails if
  either template names `:main` or `--pull=newer`, or if the templates pin
  different digests. `gha-images-warm` runs the same digest with
  `--pull=missing`, is promoted with the units, and is checked the same way.
- **The cached runners' stores are pruned daily** (a315). Each grew to 40-45G
  unpruned and filled the runner filesystem (ENOSPC on private-repo jobs).
  `gha-runner-prune.timer` touches `/run/gha-runner-prune/requested`, a
  root-owned directory the runners can only read. Each cached runner's own
  `ExecStartPre` runs `gha-runner-prune` between two jobs, never under one,
  when the request is newer than its stamp. That removes images created more
  than 7 days ago, tagged or pulled by digest (except those in
  `shared-images.list` and the pinned runner image), the build layer cache and
  leftover build containers. The prune container runs with `--init` and
  `--replace`, so a timed-out prune can't block the next one.
  `scripts/gha-runner-prune-test.sh` tests it with a stub podman, including
  the timer-to-runner handoff taken from the unit files.
- **skopeo is floored at 1.25.1** (a315). 1.24.1-1 vendors `golang.org/x/net`
  0.56.0 (GO-2026-6612, Critical). Fedora mirrors still serving it after
  1.25.1-2 went stable failed `container-scan` at random. A lagging mirror now
  fails the build with "No match" instead. `sdlc ci` also passes
  `UPGRADE_STAMP` (`sdlc.toml`), so a cached runner no longer replays an old
  package layer.
- **The runner filesystem is 400G** (a315), grown online from 200G. The mount
  unit's "To grow it" now gives the online steps (`truncate`, `losetup -c`,
  `xfs_growfs`). The pool doesn't need stopping.

## [1.1.1] - 2026-11-18

### Added

- **skopeo** (a308). constitution's `container-release.yml` calls it in `build`
  (tagging a pull request's image `pr-N` by digest) and in `mark`, so private
  repos' container releases can run here instead of on GitHub's machines. The
  smoke test checks it.

## [1.1.0] - 2026-11-18

### Added

- **Tests for `gha-images-warm`** (#34, a298). `scripts/gha-images-warm-test.sh`
  puts a stub `podman` first on PATH and runs the warm script against a
  temporary store, list and HOME: an empty list, pruning a pending ID that is
  still dangling and keeping one that is not, a failed pull setting the exit
  status without stopping the rest, and the final `chmod -R a+rX` on disk.
  `images-warm-test.yml` runs it on every change. The script reads its store
  and list from `GHA_IMAGES_STORE` and `GHA_IMAGES_LIST` when set; the unit
  sets neither.
- **`gh`.** GitHub's hosted image ships it, and Gatehouse's `review`, `triage`
  and `retriage` jobs call it for every API read and write, so they can run
  here (crunchtools/gatehouse, a281). Upstream's 2.103.0, pinned by version
  and sha256: Fedora's 2.97.0 is built with a vulnerable `golang.org/x/net`.
  The smoke test checks it.
- **grype ignores expire.** grype's rules have no expiry field, so each
  `.grype.yaml` ignore carries an `EXPIRES YYYY-MM-DD` comment, and
  `grype-expiry.yml` fails on every change and daily once one has passed.
  The file is parsed as YAML, so every `ignore:` entry counts, whatever it
  matches on (`vulnerability`, `package`, `fix-state`) and in block or flow
  style. Each is governed by the nearest `EXPIRES` at or above it; one with
  none, under a malformed or impossible date, or dated more than 90 days
  out, fails. `.grype.yml` and
  `.grype/config.yaml`, which grype also loads, fail by existing
  (`scripts/grype_expiry.py`, tested by `scripts/test_grype_expiry.py`).

- **The Exedore pool** (`deploy/exedore`, a264). It runs six ephemeral runners
  in the `exedore` runner group: `gha-runner-cached@1..4` and
  `gha-runner-uncached@1..2`. Each instance gets its own rootless user, subuid
  range and OpenBao AppRole. They share one slice (16 CPUs, 24G), whose weight
  sits on `gha.slice`, where it competes with the seats. Storage is a 200G
  XFS loop image on the backup volume, capped by its size, and uncached
  scratch is on disk rather than tmpfs. An nftables owner match keeps runner
  traffic off the host, the seats and the private networks, multicast and
  broadcast included.
  `gha-runner-instance` provisions an instance.
- Constitution 1.5.0 lets an uncached runner keep its nested storage in a
  host scratch directory of its own, emptied before and after every job, as
  Exedore's do: a tmpfs there would be charged to the pool's memory.

### Fixed

- **The runner starts on the podman 6 base** (a300). Fedora 45's
  `openssl-libs` is OpenSSL 4 (`libssl.so.4`) and the runner's .NET probes only
  for `libssl.so.3` and older, so `Runner.Listener` aborted on its first HTTPS
  call ("No usable version of libssl was found", exit 134) and every Exedore
  runner crash-looped until the units were pinned back to sha-ee3cb4d. The
  image now installs Fedora's `openssl3-libs`. The smoke test registers with a
  bogus token, which takes the runner through a real TLS round trip to GitHub
  and fails on anything but an HTTP status coming back; `--version` never
  loaded libssl, which is how #33 passed.
- **Jobs with `container:` or `services:` start.** The runner hardcodes
  `-v /var/run/docker.sock:/var/run/docker.sock` for them, and no socket was
  there, so they failed in "Initialize containers" (crunchtools/gatehouse#153).
  `/run/docker.sock` now links to the podman API the entrypoint already serves.
  The smoke test replays the runner's network, service and job-container
  sequence before the image is published. Both units add
  `--security-opt unmask=/proc/sys`: without it the nested netavark cannot set
  its bridge's `route_localnet` on the read-only `/proc/sys`, and no job's
  named network starts (found on Exedore). Rootless, nothing host-wide becomes
  writable.
- **podman 6.2.0** (`quay.io/podman/stable:v6.2.0-immutable`, by digest),
  which carries none of the three Critical Go CVEs in Fedora's podman 5.8.9
  binary, so `.grype.yaml` and its ignores are gone (#26, #28). podman 6 reads
  the base's rootless storage drop-in, which would put every job on
  fuse-overlayfs with `fsync=0`; the image's `30-gha-runner.conf` keeps native
  overlay, and the smoke test asserts it.
- `shared-images.sh` writes a user `storage.conf.d` drop-in instead of
  `storage.conf`, so it layers over the image's storage rather than replacing it.

### Added

- **A shared, read-only image store, opt-in.** With `GHA_SHARED_IMAGES` set
  to a store the unit mounts read-only, the entrypoint writes the podman
  user's `storage.conf` to read it as an additional image store, on
  fuse-overlayfs with `force_mask = "shared"`, so jobs run its images without
  pulling. Unset, nothing is written and storage is as before. The smoke test
  covers both, and that a job cannot write to the store.
- **What GitHub-held jobs need (a283):** shellcheck, python3-pip, and the
  libraries and font puppeteer's headless Chrome loads (nss, nspr, atk, cups,
  gbm, pango, the X client libraries and others). Chrome for Testing 158
  renders a page in the image; the smoke test checks each library resolves.
- Constitution 1.5.0 lets the image override the base's rootless storage
  drop-in to stay on native overlay.
- Constitution 1.4.0 permits that mount and says what the docker.sock link
  grants.

### Removed

- Gloval's deploy files (`deploy/gha-runner-{cached,uncached}.crunchtools.com.service`,
  their `.env.example` files and `deploy/gha-runner.slice`). Scott retired both
  gloval runners (a279), and the host side is gone, so the README's gloval
  layout and install steps and `deploy/exedore`'s gloval rollback go with them.

## [1.0.1] - 2026-11-11

### Changed

- **Runners register to the organization.** With `GHA_ORG` set, the mint script
  and the entrypoint register org-level runners in `GHA_RUNNER_GROUP`, through
  a GitHub App holding only Organization > Self-hosted runners. One key on the
  host serves every repository the runner group admits. `GHA_REPO` keeps the
  single-repository mode. A runner's name is `GHA_RUNNER_NAME` plus its
  container id, since every container is a new one-job runner. Constitution
  1.2.0: a second consumer is a runner-group change, not a second deployment.
- **Two deployments, cached and uncached.** `gha-runner.crunchtools.com` is
  renamed `gha-runner-cached.crunchtools.com` (user `ghrunner-cached`, label
  `crunchtools-cached`) and keeps its persistent layer cache for pull requests.
  The new `gha-runner-uncached.crunchtools.com` (user `ghrunner-uncached`,
  label `crunchtools-uncached`) registers `--ephemeral` and keeps its container
  storage on a tmpfs, so every job starts empty: it builds what gets published.
  Both now register `--ephemeral` and take one job per container; the cached
  runner no longer stays up between jobs, where one job could leave a process
  behind for the next. Constitution 1.1.0 records the two deployments, the
  uncached runner's storage tmpfs, and ephemeral registration on both.

### Fixed

- **The OS layer is upgraded on every build.** The base is pinned by digest and
  Trivy cannot scan Fedora packages, so nothing ever moved them: each weekly
  rebuild reproduced the same OS layer. The Containerfile now runs
  `dnf -y upgrade` before installing, with a per-run `UPGRADE_STAMP` build arg
  so the gha layer cache cannot replay an old result. Constitution 1.3.0 names
  Trivy's blind spot and the upgrade as the control (#14).

- The uncached runner's storage tmpfs is a `--mount type=tmpfs,...,U=true`:
  `--tmpfs` takes no `uid=` option, and podman refused to start the container.
- The base image is re-pinned to `quay.io/podman/stable:v5.8.9-immutable`'s
  digest. The 1.0.0 pin had been garbage-collected from quay, so the image
  could not be built.

## [1.0.0] - 2026-11-03

First release. It runs `crunchtools/trentina`'s container gate on gloval, which
took that job from 7m43s to 2m33s -- the win is the layer cache, 2m11s cold to
7s warm, not the cores.

### Added

- A rootless GitHub Actions runner image with nested podman, on
  `quay.io/podman/stable` pinned by digest. Not UBI, and not a Hummingbird
  image: a job has to RUN containers, not only build them, and the run half
  fails on UBI 10. The reasoning is in the Containerfile and the constitution.
- Two registration modes, and the difference is a real security trade stated in
  the constitution rather than left in the code. *Ephemeral* is the better one
  and the target: a token minted per start, one job, then de-registration.
  *Persistent* is what runs without a GitHub App to mint from -- credentials
  earned once and reused, which job code running as the same user can read.
  What makes that acceptable is who can put code here: the consuming repository
  routes only its own pull requests to this runner, never a fork's.
- A job-completed hook for the persistent mode, removing containers and the
  workspace between jobs and deliberately keeping images, because the images
  are the cache. It and the entrypoint are root-owned outside the job user's
  home: a hook that user could replace would run one job's code inside the next.
- A `docker` -> podman shim, in this image only, because the container gate
  shells out to `docker` for every step.
- A podman API socket inside the container, for tools that inspect an image
  rather than run one (Trivy finds nothing without it).
- `deploy/` carries the systemd unit, the resource slice and the env template,
  for `/srv/gha-runner.crunchtools.com/config/`.
- The smoke test is the constitution's test, and it gates publishing: a nested
  `podman build` AND a nested `podman run`, plus the assertion that the job user
  can neither rewrite nor unlink the hook.
- Weekly rebuild, so the base image's security updates reach the runner without
  anyone remembering to push.
