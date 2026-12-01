# 28. Run the API, messaging and plugins services on a base with no shell or package manager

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

So three of the six images carry curl, openssl, ncat, apt and the rest without
running them.

## Decision

Build `takserver-api`, `takserver-messaging` and `takserver-plugins` on
`dhi.io/eclipse-temurin:17-debian13`. On top of it they get:

- one static BusyBox binary from Debian's `busybox-static`, with links for the
  commands above, and its package record so scanners see it;
- `port-open SECONDS HOST PORT`, a script that uses BusyBox's `nc`, because
  BusyBox's `nc` has no `-z`. The two readiness scripts in these images call it
  where they called `nc -z`;
- the same server files, with the same modes, that `cluster-base` prepares.

`takserver-config`, `takserver-database-setup` and `takserver-ignite` stay on
the `-dev` variant for now. `takserver-config` is the image the init containers
and Jobs use, so it keeps curl, openssl and gettext.

The image build fails if curl, openssl, ncat, apt, dpkg or bash is present in
the three service images.

## Consequences

- The three service images should drop from 648 operating system findings to
  roughly the base's 126 plus BusyBox's. That number is an estimate until the
  scan job reports it.
- `kubectl exec` into these containers gives BusyBox's shell and applets, not
  bash, curl or openssl. Two tests changed for that: the DNS check runs
  `getent` from `takserver-config`, and the listening-port check uses
  `port-open`. Debugging network or TLS problems from inside these containers
  needs `kubectl debug` with another image.
- Inside BusyBox's shell every applet is a builtin, with or without a link.
  The links decide only what a probe or `kubectl exec` can start directly.
- BusyBox is GPL-2.0-only. `NOTICE.md` and `docs/licensing.md` say where it
  comes from.
- [ADR 0025](0025-temurin-runtime-candidate.md) asked to keep the full JDK,
  including Java process diagnostics. If `17-debian13` is a JRE, `jcmd`,
  `jstack` and `jmap` are not in these three images. The first CI build prints
  what the base contains.
- The base tag is not pinned by digest yet. No registry login for `dhi.io` was
  available where this was written, so the digest comes from the first CI run.

## Acceptance

Before this is accepted: both native builds with Copa and strict package
validation; all six images through install, upgrade and airgap on amd64 and
arm64; the scan comparison showing the three images' numbers; the base pinned
by digest. The mechanism was tried locally on a stand-in base with no shell
(`gcr.io/distroless/java17-debian12`), not on the DHI image.
