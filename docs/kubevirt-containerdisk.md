<!-- Copyright 2026 uds-takserver authors -->
<!-- SPDX-License-Identifier: GPL-3.0-only -->

# KubeVirt 1.9.1 containerDisk

This page explains why KubeVirt 1.9.1 did not start the Android Tactical
Assault Kit (ATAK) test device disk, what the October 2026 checks found, and
the change that is in the package now. Read it when a launcher pod reports a
missing `container-disk` binary, or before you turn a KubeVirt feature gate
back on. It is an explanation, not a procedure. To deploy the device, follow
[Connect the ATAK test device](how-to/connect-atak-test-device.md). For the
images and custom resource in the package today, see
[ATAK test device](atak-device.md).

## The failure

[Commit 76bb3b1](https://github.com/jonathanagustin/uds-takserver/commit/76bb3b1ddb36c79b89f690fe88a1c333c3cbe356)
pinned the device at KubeVirt v1.8.4. The comment in that commit's
`atak/zarf.yaml` gave two reasons.

v1.6.6 and v1.7.4 publish the kernel and containerDisk checksums as 32-bit
signed integers (int32). Kubernetes 1.37 rejects a checksum above 2^31. The
virtual machine instance (VMI) then stays `Scheduled` while the guest runs.
v1.8.4 publishes those fields as 32-bit unsigned integers (uint32). v1.9.1
keeps those bounds. That is why those older releases stay out. The comment
in [`atak/zarf.yaml`](../atak/zarf.yaml) says the same thing.

The same v1.8.4 comment said v1.9.1 fails to start a containerDisk virtual
machine (VM). A containerDisk is a VM disk that comes from a container image.
The recorded error is that the `container-disk` binary is missing from the
launcher. The ATAK test device is the only consumer. A normal Team Awareness
Kit (TAK) install does not deploy KubeVirt.

## What v1.9 turns on

Since v1.9.0, every Beta feature gate is on unless the KubeVirt custom
resource (CR) lists it under `disabledFeatureGates`
([kubevirt#17405](https://github.com/kubevirt/kubevirt/pull/17405)).
Two Beta gates affect this device. The file
[`atak/deploy/kubevirt-cr.yaml`](../atak/deploy/kubevirt-cr.yaml) turns both
off. [Pull request #225](https://github.com/jonathanagustin/uds-takserver/pull/225)
is the change that added that list.

### ImageVolume

With `ImageVolume` on, the launcher pod gets three Kubernetes image volumes.
They are the containerDisk, the kernel boot image, and the virt-launcher
image. That last image is where
`/container-disk-binary/usr/bin/container-disk` lives. KubeVirt then drops
the init container that copies the binary. A container runtime without
Container Runtime Interface (CRI) image-volume support mounts those volumes
empty. The pod fails with:

```text
/container-disk-binary/usr/bin/container-disk: no such file or directory
```

That is the missing-binary error named in the v1.8.4 pin. The same failure
is reported in
[kubevirt#17460](https://github.com/kubevirt/kubevirt/issues/17460) and
[k3s#14323](https://github.com/k3s-io/k3s/issues/14323). With the gate off,
KubeVirt copies the binary with an init container, and virt-handler mounts
the disk, as v1.8 did.

### Template

With `Template` on, KubeVirt deploys `virt-template-apiserver` and
`virt-template-controller`. On v1.9.1 the failed pulls asked for tag
`v0.2.3`. The other KubeVirt images in the package use tag `v1.9.1`. The
upstream operator manifest does not name those images. The device does not
use the workloads. Zarf still rewrites their
pull addresses to the internal registry. If the package does not contain
the images, the pull returns not found. The KubeVirt CR stays
`Available=False`, and no VM is created.

## What the checks found

The checks ran on 29 October 2026, before pull request #225 merged. The
guest was `quay.io/kubevirt/cirros-container-disk-demo`, packaged the same
way as `atak-civ-vm`. The Android disk was not booted in these runs. The
workflow files stayed on a branch that was not merged. The logs are still
on GitHub.

| Run | What it shows |
| --- | --- |
| [40838044037](https://github.com/jonathanagustin/uds-takserver/actions/runs/40838044037) | Passed. Jobs `k3s-191-default` and `kind-191-default` started a containerDisk VMI on v1.9.1 with `ImageVolume` left on. The clusters were k3d with `rancher/k3s:v1.37.1-k3s1` and kind node `v1.37.0`. There was no Zarf and no policy engine. The same run also passed v1.8.4 and v1.9.1 with `ImageVolume` off. |
| [40840789467](https://github.com/jonathanagustin/uds-takserver/actions/runs/40840789467) | Failed. A Zarf deploy without the virt-template images left the CR `Available=False`. The cluster could not pull `virt-template-apiserver:v0.2.3` or `virt-template-controller:v0.2.3` from the internal registry. `virt-operator`, `virt-api`, `virt-controller`, and `virt-handler` were already running. |
| [40843977960](https://github.com/jonathanagustin/uds-takserver/actions/runs/40843977960) | Failed after those two images were added. Namespace `atak` had been created with kubectl, so it had no Zarf pull secret. The rewritten pulls failed with `authorization failed: no basic auth credentials`. Turning `ImageVolume` off hit the same pull error. |
| [40845544294](https://github.com/jonathanagustin/uds-takserver/actions/runs/40845544294) | Passed. Jobs `zarf-init-191` and `uds-core-191` both reported the VMI `Running` and `Ready`. The package contained the two virt-template images, and secret `private-registry` was in namespace `atak`. |

On the passing Zarf runs, the init package was `v0.87.0`. Its agent rewrote
`volumes[].image.reference` from `quay.io` to the internal registry. The
init container `volumecontainerdisk` ran
`/container-disk-binary/usr/bin/container-disk --no-op` and exited 0.
UDS Core's policy engine allowed the launcher. The exemption matches
`virt-launcher-atak-device-*`. The retry that turns `ImageVolume` off did
not run. The default gates had already reached `Ready`.

The Core cluster in `uds-core-191` used the slim checkpoint tag `1.15.2`.
The run used that tag. The test bundle on main has since moved
to a later Core release.

The runs separate two blockers.

The `Template` gate asks for images the package did not contain. Without
them, KubeVirt never becomes `Available`, so no VM starts. Run 40840789467
failed that way.

`ImageVolume` can also fail, on a runtime that mounts image volumes empty.
The k3s v1.37.1 and kind v1.37.0 jobs in run 40838044037 did start a
containerDisk with that gate left on. The empty-mount failure remains a
risk on a runtime without CRI image-volume support.

A namespace that kubectl creates does not receive Zarf's `private-registry`
secret. The `atak-device` manifest in `atak/zarf.yaml` sets namespace
`atak`, which is what copies the secret in. The package deploy uses that
manifest.

## The change that shipped

Pull request #225 merged on 1 November 2026. It moves the device to KubeVirt
v1.9.1 and turns both gates off. `atak/deploy/kubevirt-cr.yaml` is the
upstream release CR plus:

```yaml
disabledFeatureGates:
  - ImageVolume
  - Template
```

`atak/zarf.yaml` applies that file after the v1.9.1 operator manifest. The
package image list is the seven `quay.io/kubevirt` images at tag `v1.9.1`:

- `virt-operator`
- `virt-api`
- `virt-controller`
- `virt-handler`
- `virt-launcher`
- `virt-exportproxy`
- `virt-exportserver`

The ATAK device VM workflow applies the same CR. With `ImageVolume` off,
the launcher uses the init-container copy and the virt-handler mount. With
`Template` off, KubeVirt does not deploy the virt-template workloads, so
their images are not required. The current
[`atak/zarf.yaml`](../atak/zarf.yaml) image list matches that.

## Another approach that was considered

Run 40845544294 reached `Ready` with a different package change. It added
these images and left `ImageVolume` on:

- `quay.io/kubevirt/virt-template-apiserver:v0.2.3`
- `quay.io/kubevirt/virt-template-controller:v0.2.3`

On those k3s v1.37.1 nodes, Zarf agent v0.87.0 rewrote the image volumes,
and the containerDisk VMI started. The merged package leaves those images
out. The gates in `atak/deploy/kubevirt-cr.yaml` are the configuration the
package uses. That choice avoids the extra images and the dependency on
CRI image-volume support. The October runs used the cirros demo disk.
The device workflow on main boots the Android containerDisk with both
gates off.

## Related documentation

- [ATAK test device](atak-device.md) lists the current images and the CR.
- [Connect the ATAK test device](how-to/connect-atak-test-device.md) has the
  check to run when the VM does not start.
- [KubeVirt test device decision](../adr/0014-atak-test-device-in-kubevirt.md)
  records why the device runs under KubeVirt.
- [Policy exemptions](justifications.md#kubevirt) lists the KubeVirt exemption.
