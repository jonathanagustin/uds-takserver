# Copyright 2026 uds-takserver authors
# SPDX-License-Identifier: GPL-3.0-only

FROM eclipse-temurin@sha256:1d0ac6d98a063ae0e3971141faa815077dbf7a76aff7759fd1123d7256307ca9 AS build
COPY Health.java Probe.java /tmp/
RUN javac -d /tmp /tmp/Health.java /tmp/Probe.java && jlink --add-modules jdk.httpserver --no-header-files --no-man-pages --strip-debug --output /opt/runtime
FROM scratch
COPY --from=build /opt/runtime /runtime
COPY --from=build /tmp/*.class /app/
COPY --from=build /lib /lib
COPY --from=build /lib64 /lib64
ENTRYPOINT ["/runtime/bin/java","-cp","/app","Probe"]
