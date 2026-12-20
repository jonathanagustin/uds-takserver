# CI workflows

## Choosing checks

Pushing commits or tags and opening, updating or labeling a pull request do not start workflows. Use **Actions → select a workflow → Run workflow** and select the branch to test. A local Git pull never sends a GitHub event. The tables below list active events. Older descriptions of PR and push behavior describe conditional logic retained for compatibility, not active triggers.

To run the four [required checks](branch-protection.md), mark a draft PR **Ready for review**. This starts Lint, CodeQL and Dependency Review. If the PR is already open for review, convert it to a draft first. Repeat after pushing more commits or rebasing. Manual dispatch is useful for diagnostics, but GitHub may exclude those results from required PR checks.

For local planning, run `python3 tests/manual_paths.py path/to/file another/file` to see suggestions based on [file patterns](../.github/manual-paths.json). This list is advisory and excludes general checks. Run `.github/scripts/act-list.sh` to list jobs with act 0.2.99. It omits unsupported queue and permission keys only from temporary copies for listing. To select one supported workflow directly use `act -l -W .github/workflows/docs.yaml`.

Nine timers remain active. On this public repository [standard hosted runners are free](https://docs.github.com/en/billing/concepts/product-billing/github-actions). Scheduled Benchmark and Full Core use standard runners even if a manual runner override is set. Larger runners, storage and third-party services have separate billing rules. Release events, workflow calls, workflow completion and branch protection events can also start jobs.

## Manual production qualification

Run `gh workflow run production-readiness.yaml --ref main` on a trusted
revision. The run summary records three required results. A skipped or failed
job fails qualification. The workflow uses standard hosted runners and adds
no scheduled, push or pull request trigger.

- **Signatures** verifies Docker's signature, the pinned digest and repository
  of each DHI base. Only this job receives DHI credentials.
- **Full Core** tests the selected revision on amd64 and arm64, restoring
  a matching GHCR bundle on main when available. For a partial Velero backup,
  compare the timestamped runner namespace reads and host pressure in the
  job log with Zarf's admission logs. The runner and agent use different
  network paths. A successful retry cannot establish the cause of a timeout.
- **Recovery** deploys the pinned amd64 Zarf package in
  `tests/reboot/guest.sh`. Refresh its digest from a trusted Package run
  before qualifying a new release. It checks device identity across reboot,
  a tile from the file store and the gateway certificate from another
  namespace. The authenticated API request uses port forwarding. The drill
  then shuts down the VM, restores the logical `cot` dump in a new k3d
  cluster and checks the marker again on a second worker after killing the
  first. It measures cold recovery without restoring cluster secrets, other
  databases or application services. It cannot certify automatic failover.

Run the recovery leg alone with
`gh workflow run guest-reboot.yaml --ref main -f qualify=true`.
The dump and credentials stay in the disposable runner's private temporary
directory. Never upload them as workflow artifacts.

## Reviewing major dependency changes

Renovate gives Ubuntu hosted runner majors a separate branch prefix. A
successful ATAK container build cannot qualify a runner change, and a runner
migration does not exercise the Docker bases. Follow
[#103](https://github.com/jonathanagustin/uds-takserver/issues/103) for
known image constraints. Check each changed job on its target image and
retain the demo browser and cluster planning assertions.

| Dependency | Evidence required before changing the pin |
| --- | --- |
| PostgreSQL | Align the entrypoint migration target, PostGIS packages for both architectures and build tag. Restore a copy of existing data and verify the previous major's upgrade path. |
| Velero | Match the server in the selected Core backup package, the node agent and the airgap image. Run Full Core with a filesystem restore. |
| Commander | Verify the new Lula archive metadata before changing its exact runtime pins. Run the installed crawler tests with the new lock. |
| ATAK builder JDK | Check every pinned ATAK Gradle wrapper. Java 25 requires [Gradle 9.1 or newer](https://docs.gradle.org/current/userguide/compatibility.html). Build the APK from source and run the device test. |

## Zarf CLI compatibility

The pinned UDS CLI 0.42.0 embeds Zarf 1.0.1. Direct Zarf package commands avoid `--no-progress`, which Zarf 1.x removed. Package publication also omits the removed `--confirm` flag; these archive-publication calls do not supply inline signing-key credentials. Release signing remains a separate prior step. Deployment variables use `--set-variables`. Create-time `--set` still selects package templates, while `uds run --set` and `uds run --no-progress` are separate UDS task options.

Package-schema migration remains separate. [Zarf 1.0 deprecates `v1alpha1`](https://github.com/zarf-dev/zarf/releases/tag/v1.0.0), which the root and common authored packages currently use implicitly (`atak/zarf.yaml` and `tests/upgrade-agent-gate/zarf.yaml` already use `zarf.dev/v1beta1`). All ten root inputs are exposed as Zarf package values and verified in `package-values` via [`tests/zarf_beta_contract.py`](../tests/zarf_beta_contract.py) (alpha/beta value parity, `chartOverrides`, `optional: true`, schema rejection, Cosign signing, and Next-mode bundle verification), [`tests/test_package_values.py`](../tests/test_package_values.py), and [`tests/test_zarf_beta_production_parity.py`](../tests/test_zarf_beta_production_parity.py) (production `v1alpha1` vs coordinated staged `zarf.dev/v1beta1` render parity, `actions.onDeploy.onSuccess` wait mapping, and `uds zarf dev lint`). In addition, [`zarf-next-qualification.yaml`](../.github/workflows/zarf-next-qualification.yaml) runs [`tests/zarf_next_live_qualification.py`](../tests/zarf_next_live_qualification.py) on a disposable `k3d` cluster to qualify signed Next-mode bundle deploy (`--set` values and wrong-key rejection), `optional_components` opt-out, live `v1alpha1` → `v1beta1` in-place upgrade, direct `v1beta1` `uds zarf package deploy` optional-component opt-in (`--components`), and a mixed signed `v1alpha1` + `v1beta1` Next-mode bundle. Moving production `zarf.yaml` and `common/zarf.yaml` to `zarf.dev/v1beta1` still awaits UDS Core bundle compatibility and direct-deploy `cloudtak` opt-in/opt-out cutover.

## Manual checks

| Workflow | File | Runs on | What it does |
| --- | --- | --- | --- |
| Lint | `lint.yaml` | Ready for review, manual | Runs `hk check` (the checks in [`hk.pkl`](../hk.pkl)) and the shared uds-common lint workflow |
| PR Title Check | `commitlint.yaml` | manual | Checks that the title follows Conventional Commits, with the shared uds-common commitlint workflow |
| Test | `test.yaml` | manual | Builds the CloudTAK and PostGIS images when their inputs changed, waits for the six TAK images, then runs the install test and the upgrade test from the last release, each on amd64 and arm64. On pushes to `main`, and on pull requests with the `upgrade-pg15` label, it also runs the upgrade from release 0.6.0 (PostgreSQL 15) on both architectures. `verify-test` reports the result. A superseded run skips `verify-test` instead of failing it |
| Unit tests | `unit-tests.yaml` | manual | Pepr module tests and the Python upgrade helper tests, with coverage in the job summary. Also the Loki query helper, CoreConfig cache listener, profile, benchmark harness, and Full Core summary tests, and the package values render. See [Coverage](../CONTRIBUTING.md#coverage) |
| Zarf Next live qualification | `zarf-next-qualification.yaml` | manual | Creates a disposable single-node `k3d` cluster and qualifies signed Next-mode bundle deploy (`--set` values, wrong-key rejection), `optional_components` opt-out, live `v1alpha1` → `v1beta1` in-place upgrade, direct `v1beta1` `uds zarf package deploy` `--components` opt-in, and a mixed signed `v1alpha1` + `v1beta1` Next-mode bundle |
| Package | `package.yaml` | manual | Waits for the images, then creates the dev package on amd64 and arm64, checks its architecture, and publishes it as `ghcr.io/jonathanagustin/uds-takserver/ci-packages/takserver:<arch>-<key>`. See [Package reuse](#package-reuse) |
| Scan | `scan.yaml` | manual | Compares every selected image against authenticated released SBOMs through the strict adapter, retains the report and receipt, and comments on same-repository pull requests |
| CodeQL | `codeql.yaml` | Ready for review, manual, schedule (0 6 * * 1 UTC) | CodeQL code scanning |
| Dependency Review | `dependency-review.yaml` | Ready for review, manual | GitHub dependency review of the changed dependencies |
| Docs | `docs.yaml` | workflow_call, manual, release | Builds the docs site and runs its browser tests. A broken internal link fails the build. On `main` it also deploys the site to GitHub Pages |

[Review rules for main](branch-protection.md) describes the applied solo-maintainer policy, its current ruleset readback, and the optional independent-review policy. Required approvals on `main` remain at zero while the repository has one maintainer.

### Scan results

A successful Scan comparison always uploads the complete `comment.md` as the
`scan-comparison` artifact and links it from the job summary. This applies to
small and large comparisons, before any optional conversation update. The exact
`receipt.json` is retained separately as `scan-comparison-receipt`. A failed
scan or comparison still fails the job.

Manual scans have no pull request payload, so use the uploaded evidence and job summary.
The [strict comparison adapter](../.github/test-infra/strict-scan-compare.md)
uses the union of upstream and common package images, exact native image digests
and authenticated released software bills of materials (SBOMs). Fork inputs use
the validated temporary candidate manifest with all eight full canonical image
references mapped to their exact loopback manifest digests. The caller captures
the consumer state hash after validation; the adapter checks those same bytes and
replays the consumer policy. Direct inputs use the canonical pinned `zarf.yaml`.
Acquisition, mapping, baseline and scanning errors fail the job without falling
back to the older discovery command. The pinned vulnerability comparison and
Markdown renderer remain `uds-pk compare-scans` 0.2.0; this adds no CVE threshold.

Docker config blobs may redirect to an exact approved distribution host,
including `docker-images-prod.s3.dualstack.us-east-1.amazonaws.com`. Its hostname
hash matches the bounded diagnostic retained in #736. Docker documents
[blob redirects](https://docs.docker.com/reference/api/registry/latest/operations/GetBlob/),
and AWS's [EKS proxy example](https://repost.aws/knowledge-center/eks-automate-http-proxy-worker-nodes)
records this specific Docker image-storage endpoint. This is one exact hostname
in the Docker-only policy, not an Amazon S3 suffix rule or a GHCR/API destination.
HTTPS on port 443 without userinfo remains required, registry Authorization is
removed before redirecting, and descriptor digest/size and source bindings still
apply. Unknown destinations continue to fail; signed URLs and tokens are not
added to diagnostics.

## API test suite

The amd64 install job runs the TAK Server API suite against the cluster it has just created, after the install test passes. The cluster is discarded with the job, so the suite's writes reach nothing that is kept. A second workflow, `api-suite-standalone.yaml`, builds one TAK Server from the submodule and runs the same suite against it with both logins. See [API test suite](api-testing.md).

## Airgap install check

Test includes an amd64 airgap install variant. It prepares the package and
bundle, blocks external egress inside the k3d nodes, then deploys the applications
and runs the core tests. The runner keeps its network access. Cleanup attempts to restore
the node firewall rules; check its result before reusing the test cluster. See [Airgap test boundaries](justifications.md).

The Hypertext Transfer Protocol (HTTP) control checks direct network reachability before and after blocking.
A passing control does not establish that the application suite passed. Full
airgap validation is still in progress; see [issue #256](https://github.com/jonathanagustin/uds-takserver/issues/256).

## Package reuse

The artifact key ignores the root `.codespellrc`, `.license_config.yaml`, and `hk.pkl`: they configure validation and do not change package contents. Editing them still receives lint validation. Tool pins, checkout attributes, charts, Pepr code, values, and runtime helpers remain key inputs. This artifact reuse rule does not change validation or execution trust checks.

The dev package is created once per architecture and set of inputs. `.github/scripts/dev-package.sh key` hashes the working tree after `pin-image-tags.sh` (so the image tags count) of every tracked file that can reach the package, plus the UDS CLI version, the create variables and the architecture. The Package workflow publishes it under that key; the tag is written once and never overwritten. Test and Benchmark deploy the slim checkpoint first, then `create-dev-package` pulls the published package, waiting up to 10 to 15 minutes for the Package workflow (stopping once that run finishes without the tag), and creates it locally only when no package appears. Fork pull requests cannot publish, so they create in-job as before. `DEV_PACKAGE_REUSE=false` or `KEY_SALT` forces a create.

The upgrade test deploys only the `takserver` package on the upgrade step when the branch's `core-base` bundle entry (ref and overrides) is the same as the released one; otherwise it redeploys Core too.

### Full Core bundle cache

To populate both architectures, manually dispatch **Package** on main with `cache_full_stack` enabled. A manual dispatch on a trusted repository branch can also prebuild its own inputs before merge. This uses the workflow's package token. Runner time and registry storage may incur charges. The default dispatch only publishes the dev package. No push or pull request starts a build.

The extra step pulls the published TAK Zarf package by digest, then assembles the standard Full Core bundle including CloudTAK and seven Core packages. It publishes to `ghcr.io/<owner>/<repo>/ci-packages/takserver-full:<arch>-<hash>`. Keep this namespace restricted to trusted publishers. Check package visibility before publishing. Treat the generated Pepr webhook material as disposable test credentials. Do not reuse this bundle in production or add deployment secrets to build inputs.

Full Core on main resolves the bundle tag to a digest, downloads into staging and checks its identity, architecture and package order. A hit skips image waits and package and bundle creation. The slim checkpoint, deployment, health probes and backup and restore tests still run. On a miss it checks the individual dev package with no wait for a concurrent Package run, then builds what is missing. Fork candidates and Core provider qualification use the fresh assembly path.

The key covers the architecture, UDS CLI, dev package reference, all eight registry manifest digests, bundle specification, shared test values and both UDS configuration files. Changing any of these selects a new key. Registry access is required to resolve inputs. Keep the source package tags available. With a clean upstream checkout and authenticated Docker credentials, use the following commands from the root on a native runner.

```bash
.github/scripts/pin-image-tags.sh
python3 .github/scripts/full-stack-cache.py ref
python3 .github/scripts/full-stack-cache.py restore
uds run test-full-core --set FLAVOR=upstream --set FULL_BUNDLE_PREBUILT=true --no-progress
```

Only set the prebuilt flag after a successful restore. The last command creates and tests a cluster. Run it on a disposable host. The cache contains build artifacts and excludes cluster state, databases and user certificates. The pinned UDS CLI uses the deprecated publish version flag to set the registry tag while preserving the dev filename. Check this behavior on CLI upgrades.

## Images

| Workflow | File | Runs on | What it does |
| --- | --- | --- | --- |
| Container | `container.yaml` | manual | Builds the six TAK images on native amd64 and arm64 runners when their inputs changed, scans them, writes software bills of materials (SBOMs), and joins the two architectures into one index. See [Building the images](building.md) |
| CloudTAK image | `cloudtak-image.yaml` | manual | Builds the CloudTAK image per architecture and writes the multi-arch index. See [CloudTAK](cloudtak.md#image) |
| PostGIS image | `postgis-image.yaml` | manual | Builds the PostGIS image per architecture and writes the multi-arch index. See [architecture decision record (ADR) 13](../adr/0013-build-the-postgis-image-here.md) |
| Federation Hub image | `fedhub-image.yaml` | manual | Builds the Federation Hub image per architecture, runs its smoke test and installs the chart in four configurations on a k3d cluster. On `main` it pushes the tested image, writes the multi-arch index and attests both. See [Federation Hub](federation-hub.md) |
| Cosign | `cosign.yaml` | manual | Signs the published TAK images with keyless Cosign |

The image workflows also attest the images they push. See [Verify a release](how-to/verify-a-release.md).

## ATAK test device

The device runs Android Tactical Assault Kit for Civilian Use (ATAK-CIV) in an Android virtual machine (VM) managed by KubeVirt.

| Workflow | File | Runs on | What it does |
| --- | --- | --- | --- |
| ATAK | `atak.yaml` | manual | Builds the ATAK-CIV APK and uploads it |
| ATAK device VM | `atak-vm.yaml` | manual | Builds the containerDisk and the viewer, boots Android under KubeVirt on k3d, reaches it over adb, and opens the phone view in a browser |
| ATAK e2e | `atak-e2e.yaml` | manual | Deploys UDS Core slim and TAK Server, then the device, and checks that it connects. The device images come from GitHub Container Registry (GHCR) when their inputs are unchanged. A push to `main` moves the `5.5.1.10` tags to the tested images. See [Reused build outputs](#reused-build-outputs) and [ATAK test device](atak-device.md) |
| ATAK uptime native | `atak-uptime-native.yaml` | manual | Runs the freshness check against Prometheus 3.16.0 on a standard runner. A fresh success passes. A success still inside the lookback, and a broken status, fail. It does not deploy the device |

Manual **ATAK e2e** runs accept an `uptime_probe` boolean. It adds only the Core
monitoring layer, leaves Grafana at zero replicas, and checks the authenticated
`/phone.html` target in Prometheus after the device test. The option is off by
default while its extra memory and central processing unit (CPU) footprint is measured beside the VM, so
a pull request run does not exercise it.
`tests/test_atak_uptime.py` is a stand-in for the query application programming interface (API), not a Prometheus
server. It also renders kube-prometheus-stack 92.14.0, the chart in Core
monitoring 1.20.0, and checks that `kubeStateMetrics.enabled: false` omits
the kube-state-metrics Deployment while Prometheus remains. ATAK uptime native runs the same check against Prometheus and records
a fresh success, a success still inside the lookback, and a broken status.
That job does not deploy Core monitoring, Blackbox, or the ATAK device, so it
does not prove the authenticated `/phone.html` probe.
See [Check the viewer uptime probe](atak-device.md#check-the-viewer-uptime-probe).

### Reused build outputs

The ATAK e2e run reuses anything whose inputs have not changed, so a typical run spends its time on the test, not on builds.

- **Device images.** [`atak/ci/device-images.sh`](../atak/ci/device-images.sh) tags each image with the ATAK version and a short hash of the files it is built from (including the script itself, which holds the build commands), for example `atak-civ-vm:5.5.1.10-e73f1e6f97ba`. When that tag is in GHCR, the run pulls it. The images are `atak-civ-apk` (the APK alone), `atak-driver`, `atak-civ-vm`, and `atak-viewer`. The `images` job builds and pushes only the missing ones, at the same time as the e2e job deploys UDS Core and TAK Server. Fork pull requests cannot push, so their e2e job builds the images itself before the deploy.
- **APK build cache.** [`atak/ci/build-apk.sh`](../atak/ci/build-apk.sh) writes each Dockerfile stage to `build-cache:atak-apk-<stage>-<hash>`. A stage whose tag exists is skipped, and a tag is never rewritten.
- **ATAK Zarf package.** After a passing run, the job publishes the package to `packages/atak-device:5.5.1.10-<hash>`. The next run with the same package inputs and images deploys it from GHCR instead of creating it.
- **UDS Core slim checkpoint.** [`deploy-slim-core.sh`](../.github/scripts/deploy-slim-core.sh) pulls `k3d-core-slim-dev` from this repository's mirror (`checkpoints/k3d-core-slim-dev`) and checks its digest. The `mirror-checkpoint.yaml` workflow copies new versions from upstream. When the mirror lacks a version, the script pulls from upstream (`ghcr.io/defenseunicorns/dev/uds/checkpoints`). ATAK e2e also keeps the 5.5 GB tarball in the Actions cache. Only `main` and manual runs save it.

For a Core version bump, dispatch the checkpoint mirror manually before running dependent jobs.

### Who can publish a keyed image

Only dispatch workflows with package write permissions on trusted refs. A manual image build may publish signed keyed tags to GHCR. Opening a pull request alone cannot publish packages.

A later run on `main` that finds a keyed tag for its inputs reuses it. It checks that the tag exists and that its digest and configuration match what it expects, but it does not check which run pushed it. The first push to a key wins and tags are not rewritten. So keyed images are trusted at the level of write access to this repository: someone who can push a branch here can pre-seed a key with other content.

This is accepted on purpose, because the alternatives cost more than the risk. An attestation from a pull request run carries a pull request ref, so it cannot tell a legitimate build from a malicious one (the workflow file that signed is the branch's own), and requiring a `main` signature would rebuild every image after every squash merge. What does protect a release: `release.yaml` verifies the published package against `release.yaml` at a release tag or `main` (`--certificate-identity-regexp`), so a signature from a pull request run does not pass it. This repository has one owner, and a token that can push a branch can already push to `main`. Revisit this if the repository gets other writers. The options that were considered are in [issue #1118](https://github.com/jonathanagustin/uds-takserver/issues/1118): rebuild what `main` promotes, or push pull request images under a separate prefix.

To force a rebuild of every keyed image, change `KEY_SALT` in `device-images.sh`.

## Scheduled and opt-in gates

| Workflow | File | Runs on | What it does |
| --- | --- | --- | --- |
| Full Core | `full-core.yaml` | manual, schedule (17 7 * * * UTC) | The `full-core` job reports success when the run passed or was not needed, so it can be a required check. A cancelled validation skips that job instead of failing it. Deploys full UDS Core and the package on amd64 and arm64, then runs `test:all` and `test:full-core`. See [ADR 15](../adr/0015-full-core-is-a-scheduled-gate.md) |
| Benchmark | `benchmark.yaml` | manual, schedule (41 9 * * 1 UTC) | Installs the current branch, runs the TAK load tester, and plots the results. Adding a different label does not start it and does not cancel a run already going. See [Benchmarks](benchmarks.md) |
| Scorecard | `scorecard.yaml` | branch_protection_rule, schedule (30 1 * * 6 UTC), manual | OpenSSF Scorecard, through the shared uds-common workflow |
| Native sanitizers | `native-sanitizers.yaml` | manual, schedule (30 4 * * 3 UTC) | AddressSanitizer and UndefinedBehaviorSanitizer on `takx/compat` `system-clock.c`, `clock-reference.c`, and `clock-routing-fixture.c`. The libLAS consumer sanitizer stays in the opt-in native-las proof. This job does not run on pull requests |
| Rerun runner port conflict | `rerun-runner-port-conflict.yaml` | workflow_run | Reruns the failed jobs once when a failed job's log shows `failed to bind host port for 0.0.0.0:443` (a runner that already had a listener on 443, [issue #928](https://github.com/jonathanagustin/uds-takserver/issues/928)). Does nothing on a second attempt or for any other failure, checks out only the default branch, and reads no secret |
| Install reuse report | `install-reuse-report.yaml` | workflow_run | Report-only step of [issue #419](https://github.com/jonathanagustin/uds-takserver/issues/419) (rollout set in #1098). Prints the real install results of the push next to the pull request run that would have been reused, with its receipt artifacts. A second step downloads the pull request run's signed receipts and the push's `install-prospective-*` snapshots, runs `install-reuse-shadow.py` per scenario and `install-reuse-decide.py` on the set, and prints the result (`install-reuse-report-shadow.sh`). The first step also compares the runner image and kernel that the pull request run's job and the push's job each report in their own annotation (`runner_image_comparison`; unknown counts as different), which the receipt does not record; every failure is recorded and nothing is skipped, `INSTALL_REUSE_ENABLED` is unset, so the decision is always `execute-fresh`, and it is not a required check. Reads run metadata only and checks out only the default branch |
| Mirror the UDS Core checkpoint | `mirror-checkpoint.yaml` | manual | Copies each `k3d-core-slim-dev` version that CI deploys into this repository's GHCR, with the same digest |
| Demo Video | `demo.yaml` | manual | Records the demo videos. Only a manual run from `main` publishes and signs them. See [Demo videos](../CONTRIBUTING.md#demo-videos) |
| CodeQL languages | `codeql-extended.yaml` | manual, schedule (0 5 * * 2 UTC) | CodeQL for Python, Java/Kotlin, and C/C++ with `build-mode: none`. A push runs only the languages whose paths changed. The Tuesday run scans all three. Pull requests do not start it. Checkout and CodeQL use the same pinned digests as `codeql.yaml` |
| Docker Hardened Images (DHI) TAK Server spike | `dhi-takserver-spike.yaml` | manual | Evaluation-only spike for [issue #852](https://github.com/jonathanagustin/uds-takserver/issues/852). Builds `takserver-api` on amd64 and arm64 using DHI Temurin 17 Debian 13 `-dev` base images and smoke-tests the entrypoint toolchain (`java`, `keytool`, `curl`, `nc`, `ps`, `openssl`). Does not change shipped images or replace full [ADR 25](../adr/0025-temurin-runtime-candidate.md) qualification |

## Concurrency

Scheduled and manual jobs use separate concurrency groups in Test, Benchmark and Full Core. In Lint and Dependency Review, a newer dispatch on the same ref cancels the previous run. PR title checks group by PR number.

## Releases

| Workflow | File | Runs on | What it does |
| --- | --- | --- | --- |
| Release Please | `release-please.yaml` | manual | Opens or updates the release pull request. Creates a draft with its exact Git tag, verifies charts, then calls the package publisher. Promotes the draft only after both signed architecture packages and provenance verify; Docs follows promotion |
| Release | `release.yaml` | release, workflow_call, manual | Builds the released package with its SBOM on amd64 and arm64, signs it keylessly, publishes it, and attests its build provenance. See [Verify a release](how-to/verify-a-release.md) |

## Other clusters

The EKS Test and AKS Test workflows cover Amazon Elastic Kubernetes Service (EKS) and Azure Kubernetes Service (AKS). RKE2 Test covers RKE2, Rancher's Kubernetes distribution. The workflow files (`test-eks.yaml`, `test-rke2.yaml`, `test-aks.yaml`) run only by hand, and only when the `enabled` input is set. Each one sets up OpenTofu and validates its scaffold in [`.github/test-infra/`](../.github/test-infra/). Per their inputs, they create nothing and only initialize OpenTofu.

## Runner setup

The cluster jobs run on the standard 4 CPU GitHub runners, so a few scripts make room before the deploy:

- `.github/scripts/trim-runner.sh` deletes preinstalled toolchains and Docker images the tests never use. The install job once ran out of disk inside the k3d node without it.
- `.github/scripts/add-runner-swap.sh` grows the runner's swap to 8G for Full Core. The full UDS Core layers plus TAK need more memory than the runner keeps free. Outside CI it changes nothing.
- `.github/scripts/deploy-slim-core.sh` turns off k3s datastore compaction (`etcd-compaction-interval=0`) on CI clusters. A compaction that ran past its 5 second timeout made k3s exit mid-deploy about every other run. A local cluster keeps the default.
- `uds run fit-runner` (`.github/scripts/fit-runner.sh`) scales down slim checkpoint pods the TAK tests do not need. That frees CPU for the `core-base` upgrade.

After a failed test, `.github/scripts/dump-memory.sh` prints runner memory and node allocatable. It also prints any kills caused by running out of memory (OOM), k3d node restarts, `kubectl top`, and each container's last state. The step has a 5 minute timeout so a dead API server cannot hang the job.

## Logs when an upload hangs

`actions/upload-artifact` has hung past its step timeout in the install, upgrade and Full Core jobs. Before the uploads, `.github/scripts/print-logs.sh` prints the last 300 lines of each log the job uploads (at most 60 files) in collapsed groups, so the job log keeps them. Upload steps time out after 5 minutes, and the job timeout stops a hang the step timeout misses.

### Hosted-runner routing stalls

After a failed install, upgrade, or Full Core deploy,
`.github/scripts/runner-wedge-probe.sh` checks `ip -4 route` before Docker,
Kubernetes, and Falco diagnostics. Routing has a five-second budget and a
one-second kill grace. Kernel evidence commands have separate two- or
three-second budgets and an eight-MiB complete-stream cap. If routing times out, those network diagnostics are skipped.
Local log sanitizing and printing still run. A missing command or permission
is reported as inconclusive and does not suppress diagnostics.
If the probe does not return within 20 seconds, the step still exits 0 and
records the route as stalled only if the routing probe has not reported yet.
A healthy route stays healthy when only the kernel-log probe hangs. Probe output
is spooled locally so blocked descendants cannot retain the step log pipes.
The wrapper signals the probe process group without waiting for stuck tasks.
That timeout is not the install or upgrade
failure; the failed deploy step above it is.

On a routing timeout, the probe claims a job-private marker before requesting
SysRq `w` once. This dumps blocked tasks; it does not reboot or repair the runner.
The probe records full `dmesg -T` streams before and after the request and `lsmod`.
It redacts each complete stream before printing it, preserving call traces rather
than only matching header lines. Timed-out, oversized or unsanitizable streams
are omitted with an explicit status. Repeated probes do not repeat SysRq.
A missing permission or collection failure is inconclusive. These two failure-only
probe scripts are tested in Unit without starting cluster matrices. Changes to
deployment, readiness or enforcement helpers still run the cluster gates. Failed-run artifact
uploads remain disabled because they can hang; evidence is printed in the job log.

This collects evidence for the runner failure investigated in [issue #300](https://github.com/jonathanagustin/uds-takserver/issues/300).
It does not repair the kernel, interrupt a process stuck in uninterruptible
kernel sleep, or guarantee that the runner can finish reporting to GitHub.
The deploy keeps its original failure result. Rerun the failed job once on a
fresh runner and retain the image and kernel notice for the investigation.

The cluster jobs temporarily compare `ubuntu-22.04` on AMD64 and
`ubuntu-22.04-arm` on native ARM64 for [#300](https://github.com/jonathanagustin/uds-takserver/issues/300)
and [#103](https://github.com/jonathanagustin/uds-takserver/issues/103).
Test, Full Core, Benchmark and Demo Video retain the AMD64 `TEST_RUNNER` override;
Demo Video uses the same Ubuntu 22 default as Test. Its terminal recorder is the
SHA-256-pinned, dependency-free asciinema 2.4.0 wheel in a separate virtual
environment. Before deployment, a real CLI check records a 132×34 cast and
verifies both the dimensions and the recorded command exit code. The distro
package is not used: Ubuntu 22 ships 2.1.0, which lacks the required size flags. A failed recording retains
a separate `demo-startup-diagnostics` artifact with redacted runner evidence and
current/previous TAK application and dependency-wait logs. Captures have time
and size limits; incomplete or oversized streams are omitted in full. Only a
finished sanitizer can upload that artifact. Image builds and other workflow
runners keep their existing labels.
The metadata-only [AMD64 comparison](https://github.com/jonathanagustin/uds-takserver/actions/runs/42528864369)
observed kernel `6.8.0-1070-azure` on Ubuntu 22 and `7.0.0-1017-azure`
on Ubuntu 24; the [ARM64 probe](https://github.com/jonathanagustin/uds-takserver/actions/runs/42529079902)
also observed `7.0.0-1017-azure` on Ubuntu 24. This is a temporary label
comparison, not a kernel root-cause finding or proof of a universal fix.
Ubuntu 22 is deprecated and [retires on 2027-04-17](https://github.com/actions/runner-images/issues/14254),
so retain this comparison only while the supported-runner investigation continues.
Cluster workflows select Python 3.12 explicitly before deployment and test virtual
environments. The pinned QUIC dependencies require a newer interpreter than the
Ubuntu 22 system Python 3.10; their package versions and assertions stay pinned.

After editing a PR title, dispatch PR Title Check with its number. Check the latest commit again after rebasing.

## Limits on supporting jobs

Build, index, scan, and reporting jobs have explicit job timeouts rather than
GitHub's six-hour default. Fast aggregate checks stop within five minutes;
manifest/index jobs within fifteen; lint within twenty; CodeQL and docs builds
within thirty; the native sanitizer job within ten; image scan comparison within sixty. OpenTofu scaffold validation
and Release Please stop within fifteen minutes. Existing cluster, image-build,
and release-publishing limits are unchanged. A timeout remains a failed check;
these limits do not suppress errors or automatically retry failed work.

The shared lint workflow receives only its automatic GitHub token. Container
image jobs keep package publication and attestation permissions, but Actions API
access is read-only. Scorecard uses a local reusable adapter that accepts only
the optional `SCORECARD_READ_TOKEN`. Its upstream call inherits that restricted context, rather
than all repository secrets. The pinned analysis still supplies SARIF artifacts,
code-scanning uploads and badge publication. The adapter retains the upstream
permission contract; it does not change the token fallback when the named secret
is unset. Neither reusable layer attaches an environment with additional secrets.

## Image producer queues

Test and the dedicated CloudTAK/PostGIS workflows resolve the same immutable
input tags before scheduling native architecture builds. Their build jobs share
one concurrency group per image key and architecture; index writers have a
separate group per image key. A queued job rechecks the published input label
before compiling. PostGIS smoke checks and attestations remain inside the build
job; publication and index validation retain their existing failure behavior.
Manual force rebuilds still rebuild explicitly, under the same queue.

These jobs use GitHub's [`queue: max` concurrency policy](https://docs.github.com/en/actions/how-tos/write-workflows/choose-when-workflows-run/control-workflow-concurrency),
with cancellation disabled inside the shared group. Unlike the default single
pending slot, this preserves up to 100 FIFO waiters; GitHub cancels overflow
rather than growing an unlimited queue. A failed producer releases its slot,
and the next producer can build the missing tag. Existing workflow/job limits
still bound execution; package/index consumers retain their bounded waits.
Different input keys and architectures do not share a global pending queue.
Fork token permissions and fallback behavior are unchanged.

Local tests validate the workflow queue contracts and run the real PostGIS build
script against a registry fixture to check reuse after serialization and retry
after a failed producer. Existing hosted runs also verify serialized publication,
post-admission reuse and failed-producer takeover; [issue #353](https://github.com/jonathanagustin/uds-takserver/issues/353)
records that evidence. This does not quantify minute savings or promise that
failed compilation is never repeated. No cold builds were dispatched solely to
demonstrate savings.

## Bounded dev-package publication

Dev-package publication retains the existing archive, input key, repository and
architecture checks. Existing input-key tags still skip publication before
requiring a local archive. A missing tag invokes the publisher once with
`--retries 3`; there is no outer rebuild or workflow retry. The pinned
[UDS CLI 0.42.0 module](https://github.com/defenseunicorns/uds-cli/blob/v0.42.0/go.mod)
embeds Zarf 1.0.1, whose
[publish command](https://github.com/zarf-dev/zarf/blob/v1.0.1/src/cmd/package.go)
accepts that flag. Its [Open Container Initiative (OCI) retry implementation](https://github.com/zarf-dev/zarf/blob/v1.0.1/src/pkg/zoci/retry.go)
uses three total attempts for the same publication, not three additional jobs.

The local wrapper owns the publication process group, allows 20 minutes, then
sends TERM with a 10-second grace before KILL. It also cleans up remaining
descendants after ordinary exit or wrapper termination. Timeout returns 124;
final nonzero exits propagate, and publisher stdout/stderr remain unchanged.
Input keys, verification, package creation and architecture validation are
unchanged. This bounds a publication reliability mitigation for #451; it does
not establish the cause of the observed registry tagging failure or authorize
repeating application acceptance.

## Documentation after release publication

Release Please creates releases with `GITHUB_TOKEN`, which does not start the
separate `release: published` Docs trigger. It calls the existing Docs workflow
once after the Release workflow succeeds, with the published tag as an input.
The call checks out the current main renderer, fetches all tags, and verifies
that the published tag exists in main before building. The latest guides can
therefore advance without depending on the earlier, concurrent main-push build.

Main, direct release events and reusable calls share one workflow publication
group, so an older running build cannot deploy after a newer release build.
Pull request previews retain their separate ref groups and cancellation policy.
Docs errors surface in the Release Please workflow's `docs` job; they do not
silently count as a successful dispatch. Only that job requests Pages and OpenID Connect (OIDC)
permissions for documentation; it cannot publish packages or modify releases.

## Released upgrade bootstrap compatibility

The upgrade test reads the exact verified release's `core-base` reference and
Pepr dependency and controller version as data. Both Pepr pins must match.
Known Core/Pepr pairs select a pinned checkpoint;
missing, duplicate or unknown metadata fails before deployment. Known releases
0.7, 0.10 and 0.11 use Core 1.16.0 and Pepr 2.0.7, so they bootstrap directly
on 1.16.0.
This removes only an unnecessary Core transition before the released app baseline.
It is not a kernel or runner-stall fix.

The pinned 0.6 PostgreSQL 15 test still starts on 1.15.0 to preload its required
Pepr 2.0.3 controller before its own Core 1.15.2 bundle. It retains the real older
Core and PostgreSQL 15-to-18 upgrade path. Checkpoint archive cleanup uses the
same selected version. The published package selection and upgrade assertions
remain unchanged.

The upgrade test also builds a local actions-only Zarf package as an admission
readiness barrier. It runs after checkpoint restoration and again between the
released Core and TAK packages in the same bundle deployment. Native Zarf waits
require the agent Deployment to be Available, a ready Endpoint address referencing
a Pod, and the Hypertext Transfer Protocol Secure (HTTPS) target port 8443. Their successive deadlines total at most
360 seconds; a failed wait stops deployment without restarting the agent or
weakening its webhook. Failure diagnostics use bounded requests and redact the
current and previous agent logs. This gate reports infrastructure readiness; it
does not establish the cause of a runner kernel failure.

The local barrier leaves the released signed package bytes and verification rules
unchanged. Keeping one baseline bundle deployment preserves package order and
cross-package imports and exports. Normal deployment runs the barrier even after
its standalone deployment; `--resume` is deliberately not used.

## Manual staged failure categories

Manual staged failures publish a small `failure-categories.json` alongside
progress. It contains only source/run identity, an allowlisted failed step,
fixed diagnostic pattern IDs and counts capped at 32. The publisher reads at
most the existing 64 KiB private command tail, refuses nonregular files,
symlinks, oversized files and invalid text, and classifies the entire retained
stream before selecting output. It never publishes private tail text, matching
strings, command arguments, URLs, environments or exception messages. Private
evidence remains excluded from artifact copying.

If receipt generation or sanitized-proof verification fails, the publisher also
retains `receipt-failure.json`. It records the validation operation, an
allowlisted exception type and call-site lines hashed against the staged helper.
For identity journals, it reports only fixed boolean predicates for completion,
source bindings and requested package phases. It omits observed values, private
paths, exception messages and unknown fields. Its file hash is bound into the
unaccepted receipt. A successful trial job or completed progress stage cannot
replace the required receipt and public phase proofs.

Private identity transcripts have a separate 16 MiB byte limit and 4,096-stage
limit, enforced by both writer and reader. These are complete multi-phase
journals, not individual phase proofs. The reader refuses links, duplicate JSON
fields, and files changed while reading. Individual phase snapshots and public
JSON proofs retain their 256 KiB bounds and full semantic/hash verification.
Large private transcripts are never copied into public artifacts; diagnostic
companions alone cannot establish acceptance.

The command runner retained this tail **before** redaction; it may begin inside
a credential or omit the original error. It is therefore unsafe to publish even
a subsequently redacted excerpt. Categories are diagnostic signatures, not
causal proof: unrelated output can match a pattern, and `unclassified` means
no approved signature was present in the retained tail. Missing evidence or a
category cannot count as acceptance or authorize retries, rollback, bypasses or
changes to ownership. The structured progress journal remains authoritative
only for the stage and its recorded result.

The runner creates its first private failure capture exclusively with mode
0600. Existing files and symlinks are never followed or overwritten, so later
failed observations cannot replace that retained tail. This still does not
recover discarded output or establish a causal explanation for that failure.

### Optional encrypted private failure capture

The manual Staged migrations workflow accepts `diagnostic_recipient`, an optional
age X25519 **public** recipient (`age1…`). Its empty default downloads and installs
nothing. A successful trial also performs no encryption. Only after the selected
trial fails can the helper encrypt the fixed regular, non-symlink
`staged-migrations/owner/PRIVATE-command-failure.txt`, bounded to 64 KiB. It cannot
select another input file, take a private key or invoke an age plugin. The
existing fixed JavaScript Object Notation (JSON) categories and all acceptance requirements remain unchanged.

The helper requires this repository's manual main run and a matching checkout
SHA and failed owner-journal source/run/attempt identity. It verifies the official
age v1.3.2 release archive and extracted executable,
and checks executable integrity before and after encryption. HTTPS acquisition
preserves runner proxy settings and certificate authority (CA) trust; the encryption child receives no inherited
credentials or loader flags. Execution is bounded to 15 seconds, ciphertext to
72 KiB and private stderr to 4 KiB. No captured stderr or exception text is
printed. Only successful encryption and postchecks mark the separate ciphertext
artifact ready; failed/partial output is removed. The uploaded path is exactly
`staged-encrypted-diagnostic/first-failure.age`, with seven-day retention.

Official [age v1.3.2](https://github.com/FiloSottile/age/releases/tag/v1.3.2) pins:

| Linux architecture | Archive SHA-256 | Executable SHA-256 |
| --- | --- | --- |
| amd64 | `cbe24006683f8eb669266162894b9a522a1af52f2665fbc63a4bb032ed26ac10` | `eb7dd1b518f0a307c99cd97782623c5321da049154b04acd2d98d21aa7bc9b2c` |
| arm64 | `6b8dc4333c53a5a57c9e5834e3a48f92605d7154014cd07269ff3327db5d37f4` | `41b072352f4561018949623c674d16ef704019b9108a9bbdbd21292efebfc94f` |

Generate and retain any identity with official `age-keygen` outside repositories,
with restrictive permissions. Supply only its public recipient to the workflow.
Keep decrypted evidence private as well: for example, use `umask 077` and redirect
`age --decrypt --identity /secure/identity.txt downloaded.age` to a private file,
never the terminal or an issue. Verify the artifact's run, attempt and source
through GitHub metadata before interpreting its contents. Encryption protects
confidentiality; it does not turn diagnostics into acceptance, recover discarded
tail bytes, establish a causal explanation or authorize another trial.

### Release readiness

The supplementary release-binding metadata and predicate contain public
provenance: repository name; release tag, numeric ID and application commit;
workflow commit, run ID, attempt and ref; and package index and architecture
digests. The predicate also carries its schema version. These values are
intended for the published attestation. `GH_TOKEN` and the anonymous registry
token are transport credentials, never provenance fields. Other environment
variables and extra release API fields are excluded; unknown metadata fields
fail validation before any preparation output is written.

Each serialized JSON payload is limited to one MiB. The metadata and original
index are staged as owner-only files (mode `0600`) in the runner's temporary
directory, replacing existing files without following their links. The
predicate is emitted on standard output for the workflow's attestation step;
verification diagnostics remain fixed verdicts rather than API response or
credential dumps. Sentinel regression tests cover the environment/API field
boundary and rejected extra fields. This describes the serialization policy;
it does not establish the disposition of an unread code-scanning alert.

Release Please creates a draft and its Git tag together. Charts publish first;
then the existing native publisher signs and verifies both architecture packages
and verifies provenance for their final index. Only then does its existing
release writer publish the source-bound draft. A failed stage leaves the draft
unpublished. Upgrades continue to select published stable releases and still
refuse an invalid selected baseline; they never fall back after a failure.

Native jobs check the expected tag/source before building. The readiness helper
comes from the invoking workflow SHA, including when backfilling an older tag.
An isolated metadata job checks draft visibility before native jobs start;
GitHub requires its `contents: write` permission to view these drafts, but the
checker refuses API writes. Native builders keep read access to repository
contents and must match the checked source.
Already-public releases can be verified again without changing their metadata.
Manual draft recovery must supply the exact trusted `release_id` and `source_sha`
as well as `tag`; incomplete, mismatched or unavailable identity fails before
building. If Release Please returns a branch name instead of a commit SHA,
publication stops and requires explicit recovery. No tag is moved. If recovery
needs a repaired workflow, dispatch the repaired main branch with the original
release identity; rerunning an old job retains its old workflow code.

The first complete draft-to-public recovery passed for
[v0.13.0](https://github.com/jonathanagustin/uds-takserver/releases/tag/v0.13.0):
both native packages and provenance verified before promotion, followed by
[release-bound Docs publication](https://github.com/jonathanagustin/uds-takserver/actions/runs/42957480283).
Its [publisher run](https://github.com/jonathanagustin/uds-takserver/actions/runs/42956280412)
used workflow commit `3b66fdc7` to build application commit `8a4566ab`.
The default SLSA provenance records the workflow commit, so these two identities
must remain distinct when checking a recovered release.

### Package render evidence

Unit tests may skip only the Pepr chart build and package-values render after
verified non-runtime Git evidence. For PRs, the gate binds the actual checkout to
`GITHUB_SHA` and requires the exact ordered base/head parents. GitHub documents
that [the PR context SHA identifies the merge-ref commit](https://docs.github.com/en/actions/reference/workflows-and-actions/events-that-trigger-workflows#pull_request);
the cached event `merge_commit_sha` is therefore not used as an authority.
The gate classifies the union of base-to-source and base-to-checkout changes,
including both rename endpoints, so neither merge-only runtime changes nor source
runtime changes reverted by the merge disappear. Missing objects, malformed or
empty diffs, exceeded bounds, or uncertain identities retain rendering. All other
Unit validation steps remain unconditional. Fixed diagnostic codes describe
unavailable evidence without printing payloads, paths, or exception text.

### Bounded APT acquisition

Demo and any required Docs dependency installation prepare APT with
`sudo python3 .github/scripts/ci-apt.py update`.
One signed update has a 60-second deadline. If it fails, the helper changes only
recognized public Canonical Ubuntu HTTP endpoints to
`https://mirrors.edge.kernel.org/ubuntu` (including security suites),
then attempts one more signed update. Legacy lists, Deb822 `URIs` fields and the
runner's standard mirror lists are supported. Suites, components, architectures,
`Signed-By`, third-party sources and authenticated URLs keep their existing
values. Unknown endpoints are not redirected. Symlinks are rejected and source
replacements are atomic, with rollback if a later replacement fails.

Both failed updates stop the job as an infrastructure acquisition failure; stale
indexes do not count as success. Demo installs its package list once, with a
120-second deadline. The helper retains signature and Transport Layer Security (TLS) checks. Its owned
`99zz-uds-ci-acquisition` configuration also gives Playwright's later APT calls
zero acquisition retries, ten-second network timeouts and strict update errors;
the Docs browser step has its own outer deadline. Complete package-manager logs
are scrubbed and redacted before display; incomplete or oversized captures are
omitted. A failed capture reports only fixed error-category counts, allowlisted
endpoint names and command/timeout metadata. A timeout's bounded terminated
capture can be classified without printing its incomplete prefix; oversized
captures are not scanned. These are observations, not proof of a network cause
or a successful update. Local verification of the mirror's `jammy`,
`jammy-updates`, `jammy-security` and `jammy-backports` InRelease signatures used
Ubuntu's signer `F6ECB3762474EDA9D21B7022871920D1991BC93C`, independently sourced
from [Canonical's immutable key configuration](https://github.com/canonical/chisel-releases/blob/a442b2e7208128df6366f859b7a858c0d3fce925/chisel.yaml).
Production imports no keys: the runner's trusted keyring and `Signed-By` still
control acceptance. Mirror registration was not independently confirmed; local
signature verification does not establish hosted CI reachability or package
installation success.

Docs and Demo setup helpers are excluded by exact path from install, upgrade, and
package triggers. Unit tests still cover them, and their own workflows still run.
Shared diagnostics, redaction, and node firewall scripts remain runtime inputs.

## Install input comparison before application deployment

Issue #419's read-only shadow checker can compare a successful historical
receipt with the actual inputs acquired for a new push. It always requests
fresh execution; no install or upgrade is skipped.

The optional collector operation is:

```sh
python3 -B .github/scripts/collect-install-receipt.py prospective
```

Use the ordinary install job's existing source capture, pinned-input capture,
and run-bound checkpoint selection. Run this operation after
`create:test-bundle` and before `deploy:test-bundle`. It validates the actual
package archives and generated bundle, using the same resolver as the final
receipt collector. It writes `install-prospective.json` in `RUNNER_TEMP`, without
asserting application success or emitting a reusable execution receipt.

Pass that file as `--prospective` to `install-reuse-shadow.py`, alongside its
existing receipt, attestation bundle, PR, target commit and reviewed policy ref.
The checker first qualifies the authenticated historical receipt, then checks
that the prospective snapshot names the current push's target checkout,
workflow, scenario and architecture. It compares the package key/archive hash,
checkpoint and Core digests, all eight image digests and actual UDS CLI version.
A mismatch or unavailable input requires fresh execution. Matching inputs also
require fresh execution: runner policy, complete producer dependency trust,
prospective acquisition qualification and enforcement remain open gates.

This is an explicit diagnostic operation, without automatic workflow wiring or
historical-artifact selection. Current install tasks deploy slim Core before
acquiring the application package and bundle. The available comparison point
therefore precedes application deployment but follows cluster creation. Saving
those cluster minutes needs a separately reviewed acquisition/deployment split;
this comparison does not establish that optimization or change air-gap ordering.
