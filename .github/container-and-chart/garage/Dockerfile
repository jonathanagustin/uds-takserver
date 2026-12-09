# syntax=docker/dockerfile:1.29
# Copyright 2026 uds-takserver authors
# SPDX-License-Identifier: GPL-3.0-only

# Garage, built from the upstream source in upstream/garage (the pinned tag).
#
# Upstream publishes docker.io/dxflrs/garage: one static binary on scratch, built
# with Nix. A scanner can read nothing from it, because it has no package
# database and no embedded dependency list. This build is the same shape (one
# static musl binary on scratch, `/garage server`) but is compiled with
# cargo-auditable, which stores the dependency tree in the binary, so Syft and
# Grype list its crates. The source is not changed. See adr/0028.
ARG RUST_IMAGE=rust:1.100.1-alpine3.24@sha256:18f976945a72e7862f00f6aa3b3c96e4abb0db4316dbb098498b0eb1b936c915

FROM ${RUST_IMAGE} AS build
# build-base: the C compiler that the bundled SQLite and zstd need.
RUN apk add --no-cache build-base
# cargo-auditable is a build tool only; it is not in the final image.
RUN cargo install --locked --version 0.7.8 cargo-auditable
WORKDIR /src
COPY upstream/garage /src
# A static musl binary, with the lockfile enforced and Garage's default features
# (bundled libraries, metrics, lmdb, sqlite, k2v). The explicit --target keeps
# crt-static to the final binary: without it the flag also reaches build scripts
# and proc-macros, which have to be dynamic ("cannot produce proc-macro").
RUN --mount=type=cache,target=/usr/local/cargo/registry,sharing=locked \
    --mount=type=cache,target=/src/target,sharing=locked \
    set -eu; \
    triple="$(rustc -vV | sed -n 's/^host: //p')"; \
    RUSTFLAGS="-C target-feature=+crt-static" \
    cargo auditable build --release --locked --bin garage --target "${triple}"; \
    install -D "target/${triple}/release/garage" /out/garage

FROM scratch
COPY --from=build /out/garage /garage
ENV RUST_BACKTRACE=1 RUST_LOG=garage=info
CMD ["/garage", "server"]
