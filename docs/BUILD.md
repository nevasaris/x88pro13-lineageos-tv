# Build

The image is LineageOS 22.2 Android TV built from source (`lineage_gsi_tv_arm64-bp1a-userdebug`, `systemimage`), without GApps. The source build runs on a separate, large build host with the recipe in [`gsi-recipe/`](../gsi-recipe/README.md). This repository holds the device-specific patches and the **repack recipe**: starting from a locally supplied patched `system.img` (SHA-256 in [`inputs.sha256`](../inputs.sha256)), it verifies the image and repacks it into an X88 `super`. Rebuilt images get different hashes. See [status](STATUS.md) for the reference image and [rollback](FLASHING.md#rollback).

## Source build

Build from the pinned LineageOS `lineage-22.2` manifest of the first build ([`gsi-recipe/inputs/upstream.xml`](../gsi-recipe/inputs/upstream.xml)). Apply each patch as its own commit, and don't upgrade branches. [`gsi-recipe/build.sh`](../gsi-recipe/build.sh) does all of this and verifies the result; see its [README](../gsi-recipe/README.md) for host requirements.

| Patch | Repository | Base revision | SHA-256 |
| --- | --- | --- | --- |
| [`bluetooth-seekwave-sv6160.patch`](../patches/bluetooth-seekwave-sv6160.patch) | `packages/modules/Bluetooth` | `91f49c7bd4d27d157a6a57970cd2331dbd440a78` | `47b9d656475894b52efe9da7d45468197aef59b5a53a54af1a61245cdfcf1d19` |
| [`avc-bitrate-source.patch`](../patches/avc-bitrate-source.patch) | `frameworks/av` | `c312a7accf37b3651974b6aac5a85a097705b82f` | `1d677ebec6fbbc9a5874a233b7fc5bdf55b4343df6aa4f87615c009930025f30` |

Both pass `git apply --check` against their pinned sources. The AVC patch is [AOSP review 4043384](https://android-review.googlesource.com/c/platform/frameworks/av/+/4043384): it computes `BR` in 64 bits and clamps to `INT32_MAX`. The Bluetooth patch is explained in [BLUETOOTH.md](BLUETOOTH.md). The builder returns `system.img`, its SHA-256 and the resolved manifest showing both patched commits.

## Patched source build (Dec 12)

Compared with the first build's resolved manifest, the only project revisions changed in the patched build were Bluetooth (`27425b9ab3a444e5b813a3e4b29ab15c8aec0ab1`) and `frameworks/av` (`54d6769d9155df9a3780756a125750bb896defe1`). The builder reported the bases above; the binary checks alone cannot prove source ancestry.

| Artifact | SHA-256 |
| --- | --- |
| Returned `system.img` | `ee6d326bae3bda8d120bcfc8b3637244468febcd3be74a0acb41561ebdcb67ea` |
| Flashed `out/lineage/source-fixed-remote-apps-v2/lineage-source-fixed-remote-apps-rockchip-super.raw.img` | `d5403bf89601101d5b2f3e6b32ea77ace0f45351914464799a1a35f8c2f6c106` |

The historical `source-fixed-remote-apps-v2/` repack superseded the first attempt. The first repack (`source-fixed-remote-apps/`) stopped at a busy local mount and is incomplete. The retry passed the offline checks. The `super`-only flash reached 100%; UART recorded `sys.boot_completed=1` at 60.2 s. No wipe or change to LT `boot`.

## Verify and repack

```bash
bash scripts/verify-gsi-image.sh --expect-bt-fix --expect-avc-source-fix SYSTEM.img
bash scripts/repack.sh --source-fixes --system-sha256 HASH \
  SYSTEM.img out/black-stock/super.raw.img out/vanilla/preflight/aapt2 out/lineage/NEW_DIR
```

The hardware source is the Black stock firmware's own `super`, extracted once. By default the repack applies the audio policy fix to a copy of the verified `vendor` partition; it never edits the input `super`:

```bash
python3 -I scripts/rkfw-extract.py Black-20250306.verified.RKFW.img out/black-stock
simg2img out/black-stock/super.img out/black-stock/super.raw.img
```

- **`verify-gsi-image.sh`** is read-only. It checks the filesystem; Catapult, LineageOS Setup Wizard and TV Provision present; known GApps paths absent; both AVC libraries different from the vulnerable baseline; and the Bluetooth APEX containing the SeekWave log string while the codec handler remains.
- **`repack.sh --source-fixes`** requires those offline checks to pass before repacking.
- **Partition layout.** The Black boot ramdisk and vendor fstab list `product` and `system_ext` as separate logical partitions, so the script still creates them from the GSI's own embedded trees (and compares contents and metadata). On the running box, however, `/product` and `/system_ext` are symlinks into `system.img` (`/system/product`, `/system/system_ext`) and neither partition is mounted, so what Android actually uses is inside `system.img`. `repack-merged-system.sh` removes the unused duplicates.
- **Front panel (default).** `front-panel/build.sh` compiles the clock helper with Java 17 for Java 8 bytecode and D8 and extracts the SHA-256-pinned `libled.so` from the same Black stock super. Place Google's [R8 8.9.35 jar](https://dl.google.com/dl/android/maven2/com/android/tools/r8/8.9.35/r8-8.9.35.jar) at `out/tools/r8-8.9.35.jar` or set `X88_R8_JAR`. The boot service uses the dedicated clock jar and stock library, not the third-party ROM's remote or CEC helpers. It starts as `shell` after boot completion with the class name, JNI methods and init service unchanged. One background worker caches Android's time zone and 12/24-hour preference, reading them at startup and about once a minute; the display loop never starts a subprocess. A timeout or non-zero exit keeps the last good value for that setting; a successful `null` is a valid answer meaning the locale default, while any other 12/24 value is treated as a failed read. An empty or invalid time zone keeps the last good zone, or the runtime default at startup. Digits follow the current wall time and are re-sent at every minute boundary. Wi-Fi and LAN link state is polled every 5 s and written only when it changes, with both icons reapplied on every digit redraw, including startup, minute rollover, detected resume and preference changes. Resume or clock steps are detected by comparing wall time with monotonic `nanoTime` (2 s threshold); this cannot distinguish a suspend from a forward step, and a smaller jump is only corrected at the next minute. Use `--no-front-panel` to omit it. The temporary clock advanced correctly with Wi-Fi on and LAN off; the tester confirmed the clock and both LAN and Wi-Fi indicators on the previous original-helper image. The tester confirmed the rewritten helper's clock and both indicators, and the clock kept correct time through display sleep; precise rollover timing, link latency and same-minute resume were not measured. SELinux mode is unchanged.
- **Front-panel host tests.** `bash front-panel/run-tests.sh` compiles the helper and `front-panel/tests/` against Java 8 and runs plain-Java checks for preference fallback, snapshot formatting, carrier/redraw scheduling, resume detection, icon writes and query timeouts. It needs only a JDK, creates its output under the ignored `out/` directory and removes it afterwards. A D8 smoke build is the normal `build.sh` invocation into an output directory under `out/`, for example:

  ```bash
  d=$(mktemp -d -p out front-panel-smoke.XXXXXXXX)
  bash front-panel/build.sh out/black-stock/super.raw.img out/tools/r8-8.9.35.jar "$d/build"
  ```
- **Hardware partitions.** `repack.sh` extracts `vendor`, `vendor_dlkm`, `odm`, `odm_dlkm` and `system_dlkm` from the input and verifies all five against pinned Black 2025-03-06 hashes. The four partitions other than `vendor` are copied byte-for-byte. Use the original Black stock super as input, not a super with a patched vendor.
- **Audio policy (default).** [`black-audio-policy.py`](../patches/black-audio-policy.py) pins both original XML hashes and the exact output tested on the box. It moves the Rockchip `blehid` module inside `<modules>` and declares its input as `AUDIO_DEVICE_IN_BUILTIN_MIC`, retaining the stock HDMI, Bluetooth media and USB routes. Inspired by [BigShoots' UR02 mic policy](https://github.com/BigShoots/X88_Pro_13_AOSP_AndroidTV_ROM/blob/main/release/v58-notes.md). The repack checks the XML's owner, mode and SELinux label, runs a vendor filesystem check and compares the vendor trees excluding only the edited file. `--no-audio-policy-fix` retains the stock vendor unchanged for historical repacks.
- **Output checks.** It checks partition fit, `e2fsck`, both metadata slots and per-partition hashes. It inventories every APK by package ID, requires the native TV components and fails on GApps. The two Google-named Lineage overlays are allowed because they only target the absent Google wizard.
- **Remote keymap (default).** Adds `Vendor_a604_Product_0715.kl`: the image's `Generic.kl` with Linux key 28 mapped to `DPAD_CENTER`, using `Generic.kl`'s owner, mode and SELinux label. It only affects USB dongle `a604:0715`, including its real Enter key. `--no-remote-keymap` leaves it out.

- **App storage (default).** Appends `ro.fuse.bpf.enabled=false` to `/system/build.prop`, keeping the file's owner, mode and SELinux label. The stock 5.10.157 kernel reports `fuse_bpf` as supported, but Android 15 never loads the `fuseMedia` BPF program. vold then skips the `Android/data` and `Android/obb` bind mounts, and MediaProvider's FUSE rejects every app's own directory. With the property, vold uses the bind mounts. The repack refuses a `build.prop` that already sets `ro.fuse.bpf.*` and checks the line in the packed image. `--keep-fuse-bpf` leaves it out. The same behavior was confirmed at runtime with `persist.sys.fuse.bpf.override=false`, which upstream vold checks before `ro.fuse.bpf.enabled` (the order is not verified in this binary). Clear that persist property before testing the built-in fix.

- **App bundles.** The repack no longer adds F-Droid or VLC. The merged-system and GApps steps carry forward what's in their input; start from a fresh repack, not an older image that already includes them.

Output names are `lineage[-avc-fixed][-source-fixed][-audio-fixed][-panel][-remote][-storage]-rockchip-super.raw.img`. Use a new output directory; the script uses `sudo -n` only for local loop mounts and metadata-preserving copies. `aapt2` comes from the official Android SDK Build Tools 35.0.0 archive, checked against the SDK repository checksum. Filesystem timestamps and UUIDs vary between runs; use the emitted hash. These are offline checks, not a boot test.

## Merged-system layout test

`bash scripts/repack-merged-system.sh RAW_SUPER SHA256 NEW_OUTPUT_DIR` creates an experimental no-GApps image from a verified no-GApps baseline. It removes only the duplicate `product` and `system_ext` logical partitions. It checks that the active symlinks, directories, and GSI `skip_mount.cfg` are present, and compares all six retained images byte-for-byte in both metadata slots. `system` is not resized. The first test image reached Android boot completion at 41.5 s, with no separate `product` or `system_ext` mapper devices and the active symlinks intact. Keep the baseline `super` for rollback. The test did not reclaim the freed space for use by `system`; that requires growing its filesystem in a separate build.

## Optional MindTheGapps test image

`bash scripts/repack-gapps-test.sh [--gsf-first] [--no-google-setup] MERGED_RAW_SUPER SHA256 MINDTHEGAPPS_ZIP AAPT2 NEW_OUTPUT_DIR` grows the merged `system` by 640 MiB and adds the official, SHA-256-pinned MindTheGapps Android 15 ARM64 ATV minimal payload dated `20261128_212610`. It copies files offline; it does not execute the ZIP's recovery installer. Keep the ZIP local. The script refuses overlapping files, checks the resulting files and labels, inventories the APKs, verifies the filesystem, and compares packed images in both metadata slots. `Tubesky.apk` in this release is the TV Play Store (`com.android.vending`). The normal build remains no-GApps. Keep a locally verified no-GApps baseline for rollback; the merged no-GApps boot test is recorded in [test results](TESTS.md#previous-merged-system-builds). The image on the box uses both `--gsf-first` and `--no-google-setup`; without them the script reproduces the earlier variants with Google's wizard.

Repack recipe for the reference image. It starts from the locally supplied patched `system.img`; each stage takes the previous stage's raw output and the digest from its `SHA256SUMS`. Use a new directory under the ignored `out/`:

```bash
bash scripts/repack.sh --source-fixes --system-sha256 SYSTEM_HASH \
  SYSTEM.img out/black-stock/super.raw.img out/vanilla/preflight/aapt2 out/reference-01/base
bash scripts/repack-merged-system.sh out/reference-01/base/lineage-source-fixed-audio-fixed-panel-remote-storage-rockchip-super.raw.img BASE_HASH out/reference-01/merged
bash scripts/repack-gapps-test.sh --gsf-first --no-google-setup \
  out/reference-01/merged/lineage-merged-system-test-rockchip-super.raw.img MERGED_HASH MINDTHEGAPPS_ZIP out/vanilla/preflight/aapt2 out/reference-01/gsf-first-no-google-setup
```

The final GApps inventory requires Play Store, Play services, GSF, the LineageOS TV launcher, LineageOS Setup Wizard and TV Provision in the active `/system` tree, matched by exact package ID. Repacks of images that predate the storage fix need `--keep-fuse-bpf` to reproduce them.

`--no-google-setup` omits `SetupWraithPrebuilt.apk`, Google's TV setup wizard, from the staged payload and the generated `addon.d` list, then requires the package to be absent and LineageOS Setup Wizard present. The APK contains only 32-bit (`armeabi-v7a`) native code; after a wipe Android 15 warns that it is incompatible, and the tester reports it then fails. Its privileged-permission and default-permission entries stay; they are inert without the package.

The initial GApps image booted after a factory reset, but Play services 23.48.16 repeatedly crashed during startup: it queries `com.google.android.gsf.gservices` before setting up its application context, and Package Manager resolves that authority to Play services itself. The bundled Google Services Framework also declares the authority. `--gsf-first` prepares a diagnostic variant that moves the original signed GSF APK and its unchanged allowlist entry to the earlier-scanned `system` location. The previous GSF-first build booted after a reset, GSF owned the authority, and Play Store sign-in and app installation worked. On the current image (`abfc0867…b21d`), Google sign-in from Settings, the Play Store and a reboot with the account present were confirmed after a clean wipe; one Play services exception at boot remains (#3). See [test results](TESTS.md#current-image-gsf-first-gapps-without-google-setup-wizard).

## Earlier images

Hashes of superseded images are kept for reference.

| Image | SHA-256 | State |
| --- | --- | --- |
| First source build `system.img` (Dec 12, unmodified) | `23b5e4bc…d328` | Reference input. Contains the AVC bug and lacks the Bluetooth fix. |
| `out/vanilla/candidate-05/vanilla-rockchip-super.raw.img` | `dbaf4be6…cb58` | Repack of the unmodified build. Never flashed. |
| `out/vanilla/avc-fixed/vanilla-avc-fixed-rockchip-super.raw.img` | `3574e346…c866` | Same, plus the binary AVC fix. Flashed and later superseded. |
| `out/lineage/avc-fixed-remote-apps/lineage-avc-fixed-remote-apps-rockchip-super.raw.img` | `fc56964f…d299` | Remote keymap plus apps in the separate `product` partition. Flashed (super only, no wipe) and booted in 41 s, but Android never saw the apps, because that partition isn't mounted. Replaced by v2. |
| `out/lineage/avc-fixed-remote-apps-v2/lineage-avc-fixed-remote-apps-rockchip-super.raw.img` | `2e4093f4…c1d5` | Same, with the apps inside `system.img` (grown; 137 MiB free after). Flashed (super only, no wipe); boot completed at 47 s. Historical test image. |

The earlier binary-fix artifacts keep their original names because their `SHA256SUMS` files and the flash record refer to them. Variants with preinstalled F-Droid and VLC are recorded for comparison only; their bundling tooling is not included. The first build's hash is in [`archive.sha256`](../archive.sha256). For the earlier build without those apps:

```bash
src=FIRST_BUILD/system.img   # SHA-256 23b5e4bc…d328
bash scripts/repack.sh --no-audio-policy-fix --no-front-panel --no-remote-keymap --keep-fuse-bpf "$src" \
  out/black-stock/super.raw.img out/vanilla/preflight/aapt2 out/lineage/NEW_DIR
```

To add the hash-gated binary AVC fix, also pass `--avc-fix`; it only works with that exact first build.
