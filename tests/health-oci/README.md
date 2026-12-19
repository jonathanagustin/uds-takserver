# Reusable TAK health test image

This Linux amd64 fixture runs the chart's Health.java against synthetic data. It checks /healthz and stale and fresh /api responses. It excludes TAK binaries, deployment credentials, persistent volumes and VM memory. The server stays running so Kubernetes can collect its logs.

Run from the repository root with Docker. Use a trusted private OCI repository where you already have permission to publish. Review redistribution terms for the Java runtime and source before sharing. Keep the content tag retained in the registry.

    tests/health-oci/image.sh build
    tests/health-oci/image.sh publish "$PRIVATE_REPOSITORY" > health.ref

Save the printed repository@sha256 reference in a trusted project lock file or artifact store. On another runner with the matching checkout, restore without a Java compiler or building the image again.

    tests/health-oci/image.sh restore "$(cat health.ref)" > health.env

The helper runs the test without networking and prints LAB_IMAGE and LAB_IMAGE_ID for a local lab. Export those values for the standard codex-k8s lab. Offline MCPBs only run their preloaded workloads. The registry manifest digest and local Docker image ID serve different purposes.

Only restore trusted references. Tags alone are refused. A changed Dockerfile, pinned base, probe or Health.java invalidates the fixture. Publish a fresh image after input changes. Always rerun tests against the target cluster. The cached image cannot replace a full TAK deployment test.
