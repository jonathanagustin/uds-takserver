# 28. Run five of the six TAK images on a base with no shell or package manager

Date: 2026-12-01

## Status

Proposed. Not qualified: see Acceptance.

## Context

All six TAK images build on `dhi.io/eclipse-temurin:17-jdk-debian13-dev`
([ADR 0027](0027-docker-hardened-images-temurin.md)). Grype 0.120.1 reports 648
operating system findings in the published `takserver-api` image. By source
package:

| Source | Findings |
| --- | --- |
| glibc and GCC runtime libraries | 210 |
| openssl | 84 |
| curl and what it pulls in (krb5, gnutls, openldap, cyrus-sasl) | about 116 |
| ncat and libpcap | 29 |
| util-linux, sqlite, systemd, PAM, Perl, GnuPG, tar, apt, dpkg and others | about 200 |

DHI's variant without `-dev`, `17-debian13`, has 126: glibc and the GCC runtime
libraries, nothing else. It has no shell and no package manager.

The findings follow the packages, and the packages follow what each container
runs:

- `takserver-api`, `takserver-messaging` and `takserver-plugins` each run one
  JVM. Their start scripts and probes use a shell, `cat`, `grep`, `sleep`,
  `touch`, `rm` and a port check.
- curl and openssl are used by the init containers and Jobs: waiting on other
  Deployments through the Kubernetes API, issuing and publishing certificates,
  importing trust. All of those run from the `takserver-config` image.

- `takserver-database-setup` runs one script and `SchemaManager.jar`. The
  script waits for a port, and calls curl only to tell an Istio sidecar to
  exit.
- `takserver-ignite` runs Ignite's launcher, which is written for bash and
  calls `sed`, `awk`, `dirname`, `uname` and `rm`.

So five of the six images carry curl, openssl, ncat, apt and the rest without
needing them.

## Decision

Build five images on `dhi.io/eclipse-temurin:17-debian13`, pinned by index
digest. On top of it each gets:

- one static BusyBox binary, with links for the commands above, and its
  package record so scanners see it;
- `port-open SECONDS HOST PORT`, a script that uses BusyBox's `nc`, because
  BusyBox's `nc` has no `-z`. Scripts in these images call it where they
  called `nc -z`.

Per image:

- `takserver-api`, `takserver-messaging`, `takserver-plugins`: the same server
  files, with the same modes, that `cluster-base` prepares.
- `takserver-database-setup`: upstream's script, with its shebang changed to
  `/bin/sh`, its port wait changed to `port-open`, and its two curl calls
  changed to BusyBox's `wget`. The build checks each replacement.
- `takserver-ignite`: also `bash` and `libtinfo6`, unpacked from their Debian
  packages and recorded the same way. BusyBox's shell cannot parse Ignite's
  launcher (a here-string, `type -p`). The build runs the launcher's own Java
  check under that bash.

`takserver-config` stays on the `-dev` variant. It is the image the init
containers and Jobs use, so it keeps curl, openssl and gettext.

The image build fails if curl, openssl, ncat, apt or dpkg is present in any
of the five, and bash in any but Ignite.

## Consequences

- Measured by the scan job on the first version of this change, which covered
  the three services: each went from 476 findings on `main` to 155 (operating
  system packages and Java libraries together). `takserver-database-setup`
  (438) and `takserver-ignite` (505) are not measured yet.
- `17-debian13` is a Java runtime, not a JDK. `keytool` is there; `jcmd`,
  `jstack` and `jmap` are not. [ADR 0025](0025-temurin-runtime-candidate.md)
  asked to keep Java process diagnostics, and this gives them up in five
  images. A thread or heap dump needs `kubectl debug` with a JDK image that
  shares the process namespace.
- `kubectl exec` into these containers gives BusyBox's shell and applets, not
  bash, curl or openssl. Two tests changed for that: the DNS check runs
  `getent` from `takserver-config`, and the listening-port check uses
  `port-open`. Debugging network or TLS problems from inside these containers
  also needs `kubectl debug`.
- Inside BusyBox's shell every applet is a builtin, with or without a link.
  The links decide only what a probe, `kubectl exec` or bash can start.
- BusyBox is GPL-2.0-only and bash GPL-3.0-or-later. `NOTICE.md` and
  `docs/licensing.md` say where they come from.
- The schema Job prints nothing when there is no Istio sidecar, as before.
  With a sidecar it sends the same `POST /quitquitquit`, now with `wget`.

## Acceptance

Before this is accepted: both native builds with Copa and strict package
validation; all six images through install, upgrade and airgap on amd64 and
arm64; the scan comparison for all five images.

Shown so far: the three service images build on the DHI base on amd64 and
arm64 and the scan job reported the numbers above. Ignite and the three
services were also run on a local cluster on stand-in bases with no shell
(`gcr.io/distroless/java17-debian12` and `java17-debian13`).
