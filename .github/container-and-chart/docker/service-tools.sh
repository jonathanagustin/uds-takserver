#!/bin/sh
# Copyright 2026 uds-takserver authors
# SPDX-License-Identifier: GPL-3.0-only

# Usage: service-tools.sh <runtime root> <staging root> <port-open.sh>
#
# The api, messaging and plugins images run on a base that has no shell and
# no package manager. Their start scripts and probes need a shell and a few
# small commands. This puts one static BusyBox binary, a link for each of
# those commands and the probes' port check into the staging root, which the
# image build copies onto the base. It runs in a build stage that has apt.
# The runtime root is the base image, mounted read-only, and is only read.
set -eu
runtime="$1"; staging="$2"; port_open="$3"

# The commands the start scripts, the probes and the tests run in these
# containers. A link is what lets a probe or `kubectl exec` run one directly.
# Inside BusyBox's own shell every applet is a builtin and runs without a
# link, ahead of anything on PATH. That is why the port check is not called
# nc: a script's `nc` would reach BusyBox's applet, not a file of that name.
applets="sh cat grep sleep touch rm ls ps sed awk head tail mkdir chmod cp mv env id date sha256sum"

echo "== the runtime base"
for path in bin usr/bin usr/local/bin var/lib/dpkg/status var/lib/dpkg/status.d; do
    if [ -L "${runtime}/${path}" ]; then echo "${path} -> $(readlink "${runtime}/${path}")"
    elif [ -d "${runtime}/${path}" ]; then echo "${path}: directory, $(find "${runtime}/${path}" -mindepth 1 -maxdepth 1 | wc -l) entries"
    elif [ -e "${runtime}/${path}" ]; then echo "${path}: file"
    else echo "${path}: absent"
    fi
done
for name in sh bash busybox java keytool nc; do
    for dir in bin usr/bin usr/local/bin; do
        if [ -e "${runtime}/${dir}/${name}" ]; then echo "has /${dir}/${name}"; fi
    done
done

apt-get update > /dev/null
DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends busybox-static > /dev/null
busybox="$(command -v busybox)"
echo "== busybox-static $(dpkg-query -W -f '${Version}' busybox-static)"

# A merged /usr has /bin as a link to usr/bin. Follow what the base has, so
# the copy never replaces a link with a directory or the other way round.
if [ -L "${runtime}/bin" ] || [ ! -e "${runtime}/bin" ]; then bindir=usr/bin; else bindir=bin; fi
mkdir -p "${staging}/${bindir}"
if [ ! -e "${runtime}/bin" ] && [ ! -L "${runtime}/bin" ]; then ln -s usr/bin "${staging}/bin"; fi
install -m 0755 "${busybox}" "${staging}/${bindir}/busybox"
for applet in ${applets} nc timeout true; do
    "${busybox}" --list | grep -qx "${applet}" || { echo "busybox has no ${applet} applet" >&2; exit 1; }
done
for applet in ${applets}; do
    if [ -e "${runtime}/bin/${applet}" ] || [ -e "${runtime}/usr/bin/${applet}" ]; then
        echo "kept the base image's ${applet}"
        continue
    fi
    ln -s busybox "${staging}/${bindir}/${applet}"
done
install -m 0755 "${port_open}" "${staging}/${bindir}/port-open"

# The record image scanners read, so the image is scanned for what it holds.
mkdir -p "${staging}/var/lib/dpkg/status.d"
dpkg-query -s busybox-static > "${staging}/var/lib/dpkg/status.d/busybox-static"
if [ -f "${runtime}/var/lib/dpkg/status" ]; then
    { cat "${runtime}/var/lib/dpkg/status"; echo; cat "${staging}/var/lib/dpkg/status.d/busybox-static"; echo; } \
        > "${staging}/var/lib/dpkg/status"
fi
