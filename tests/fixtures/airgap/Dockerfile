# syntax=docker/dockerfile:1
# Copyright 2026 uds-takserver authors
# SPDX-License-Identifier: GPL-3.0-only

FROM alpine:3.25@sha256:deacde40308b959536d03736c06b3d40e090189155a25fe244ec5c606cf9dc2e
RUN --mount=type=secret,id=ca,required=true SSL_CERT_FILE=/run/secrets/ca apk add --no-cache iptables=1.8.11-r1 curl=8.14.1-r4 busybox-extras=1.37.0-r20
CMD ["sleep", "infinity"]
