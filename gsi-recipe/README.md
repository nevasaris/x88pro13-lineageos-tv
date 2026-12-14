# Patched LineageOS 22.2 TV GSI

This recipe builds an Android 15 ARM64 `system.img` with the SeekWave SV6160 Bluetooth fix, the AVC bitrate overflow fix and a codec fix that keeps the software video decoders on 8-bit output. The target is `lineage_gsi_tv_arm64-bp1a-userdebug`. The output is a GSI without GApps.

Run it from a clone of this repository, on a local build PC or a cloud machine, after installing the host dependencies. The patches in `inputs/` are the same files as in the top-level `patches/` directory, pinned by SHA-256.

## Prepare the build host

Use an x86-64 Linux host with network access to the manifest remotes and Linux filesystem support for symlinks, executable files and case-sensitive paths. Ubuntu 22.04 is the reference host. Plan on at least 64 GB RAM and a 500 GB or larger SSD with at least 400 GB free before sync. The capacity checks also require 180 GB free before compilation by default.

Install a trusted Android Repo launcher as `repo` on your `PATH`. On Ubuntu 22.04, install the build dependencies with the following command.

```bash
sudo apt-get update
sudo apt-get install -y --no-install-recommends \
    git git-lfs gnupg flex bison build-essential zip curl zlib1g-dev libc6-dev-i386 \
    x11proto-core-dev libx11-dev lib32z1-dev libgl1-mesa-dev libxml2-utils xsltproc \
    unzip fontconfig python3 ca-certificates file util-linux procps lz4 xz-utils
```

## Build

Run as your build user. The workspace path must have an existing parent and no whitespace. The recipe creates a new workspace for each run. Git LFS initializes its configuration for the build user.

```bash
bash gsi-recipe/build.sh --check-inputs
SYNC_JOBS=8 BUILD_JOBS=8 bash gsi-recipe/build.sh /path/to/ssd/lineage-tv-build
```

Lower the job counts for smaller hosts. The script prints the image path. It also writes the checksum, resolved source manifests, patch commits and stage logs under `diagnostics/` in the workspace.

## Source inputs

- `inputs/upstream.xml` records the upstream project revisions from the first GSI build. It is the source baseline for the patched build.
- `inputs/bluetooth-seekwave-sv6160.patch` applies to `packages/modules/Bluetooth` at `91f49c7bd4d27d157a6a57970cd2331dbd440a78`.
- `inputs/avc-bitrate-source.patch` and then `inputs/codec2-no-software-p010.patch` apply to `frameworks/av` at `c312a7accf37b3651974b6aac5a85a097705b82f`.

The recipe checks the SHA-256 of all four inputs, checks the synced revisions, applies each patch as a separate commit and verifies that the resolved manifest changed only for those two projects. Commit timestamps and the build environment can change the resulting image hash.

## Files in this recipe

| File | Role |
| --- | --- |
| `build.sh` | Local and remote entry point |
| `prepare-patched-source.py` | Verify hashes, prepare the pinned Repo manifest and apply the source patches |
| `run-build-stage.sh` | Run and log the guarded sync or compile stage |
