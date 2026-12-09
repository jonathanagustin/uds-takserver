# Upstream lockfiles for images the scanner cannot read

An image that is one static binary has no package database, so Grype reports nothing about it
(see `.github/scan-unscannable-repositories.txt`). For those images the strict scan can read the
`Cargo.lock` of the upstream source at the image's tag instead.

`.github/scan-lockfiles.txt` lists one entry per line: `repository version sha256 path [exclusions]`.

- The file is a byte-for-byte copy of the upstream lockfile at that tag. For
  `docker.io/dxflrs/garage` that is
  `https://git.deuxfleurs.fr/Deuxfleurs/garage/raw/tag/<version>/Cargo.lock`.
- The digest pins it, so the scan needs no network and a changed file is rejected.
- The version must equal the tag of the image in `zarf.yaml`. A test fails when an image is bumped
  without the lockfile of its new tag.
- A lockfile lists the crates of every feature and target, and the tag's lockfile is assumed to be the
  one the published image was built from. The result is a possible exposure, not a verdict on the
  shipped binary, and it is not compared with a baseline.

- The optional exclusions file lists crates that the lockfile names but the shipped binary does not contain,
  one `crate version` per line with its reason after a `#`. The scan drops those packages before it runs and
  says how many it dropped. An entry that matches nothing in the lockfile fails the scan. Use it only for a
  reason you can state from the upstream manifests (for example a `[dev-dependencies]` entry); the Garage file
  records its reason.
