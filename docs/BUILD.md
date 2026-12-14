# Build

Building a flashable image takes up to five steps, plus an optional boot image. Each step reads the previous step's output and checks its SHA-256 first.

| Step | Script | Output | Needed |
| --- | --- | --- | --- |
| 1. Build the system image | [`gsi-recipe/build.sh`](../gsi-recipe/build.sh) | Patched LineageOS TV `system.img` | Yes |
| 2. Extract the stock `super` | [`scripts/rkfw-extract.py`](../scripts/rkfw-extract.py) | Stock `super.raw.img` | Yes |
| 3. Verify and repack | [`scripts/repack.sh`](../scripts/repack.sh) | Flashable `super`, no GApps | Yes |
| 4. Merge `system` | [`scripts/repack-merged-system.sh`](../scripts/repack-merged-system.sh) | `super` without unused partitions | For step 5 |
| 5. Add GApps | [`scripts/repack-gapps-test.sh`](../scripts/repack-gapps-test.sh) | `super` with MindTheGapps | Optional |
| Boot image | [`scripts/make-boot.py`](../scripts/make-boot.py) | `boot.img` with SELinux enforcing and your Wi-Fi country | Recommended |

The [reference image](STATUS.md) runs all five steps. Every step works offline and never modifies its inputs. The checks are not a boot test. To flash the result, see [flashing](FLASHING.md).

## Requirements

**Build tools.** One command downloads both from Google into `out/tools/` and checks their pinned SHA-256:

```bash
bash scripts/fetch-tools.sh
```

| Tool | Used for | Source |
| --- | --- | --- |
| `aapt2` | Listing the apps in each image | Android SDK Build Tools 35.0.0 for Linux. The zip also matches the SHA-1 in Google's SDK repository index. |
| `r8-8.9.35.jar` | Building the front-panel service | Google Maven. `repack.sh` looks for it in `out/tools/`; set `X88_R8_JAR` to use another path. |

**Inputs you download yourself** (not redistributable):

| Input | Where to get it |
| --- | --- |
| Black 2025-03-06 stock firmware | The seller's page; see [flashing](FLASHING.md#stock-firmware-and-backups). SHA-256 in [`inputs.sha256`](../inputs.sha256). |
| MindTheGapps 15 ARM64 ATV minimal `20261128_212610` | MindTheGapps releases. Pinned by SHA-256. Only needed for step 5. |

**Repack host:** Linux with `curl`, `unzip`, `sudo`, `rsync`, `debugfs`, `mke2fs`, `e2fsck`, `getfattr`, `setfattr`, Python 3 and JDK 17. You also need the Android tools `lpmake`, `lpunpack`, `lpdump` and `simg2img`, for example from your distribution's `android-tools` package. The scripts run `sudo -n` for loop mounts and for copies that keep ownership and SELinux labels, so run `sudo -v` first.

Keep inputs and outputs under `out/`, which git ignores. A suggested layout:

```
out/
  inputs/
    system.img        # step 1 output
    FIRMWARE.img      # stock Black 20250306 RKFW image
    MindTheGapps-15.0.0-arm64-ATV-minimal-20261128_212610.zip   # step 5 only
  tools/              # filled by scripts/fetch-tools.sh
    aapt2
    r8-8.9.35.jar
```

The build scripts refuse to write into an existing output directory. `fetch-tools.sh` is the exception: `out/tools/` is a cache, and files already there with the right hash are kept.

## 1. Build the system image

The [GSI recipe](../gsi-recipe/README.md) syncs the pinned LineageOS 22.2 manifest ([`upstream.xml`](../gsi-recipe/inputs/upstream.xml)), applies the three patches as separate commits and builds `lineage_gsi_tv_arm64-bp1a-userdebug`. It needs a large x86-64 Linux host; see the recipe README for host requirements.

```bash
bash gsi-recipe/build.sh /path/to/ssd/lineage-tv-build
```

| Patch | Project | Base revision | SHA-256 |
| --- | --- | --- | --- |
| [`bluetooth-seekwave-sv6160.patch`](../patches/bluetooth-seekwave-sv6160.patch) | `packages/modules/Bluetooth` | `91f49c7b…0a78` | `47b9d656…1d19` |
| [`avc-bitrate-source.patch`](../patches/avc-bitrate-source.patch) | `frameworks/av` | `c312a7ac…b82f` | `1d677ebe…5f30` |
| [`codec2-no-software-p010.patch`](../patches/codec2-no-software-p010.patch) | `frameworks/av`, after the AVC patch | `c312a7ac…b82f` | `e4a4a7a5…e127` |

- **Bluetooth:** stops the Bluetooth stack from crashing on the SV6160 controller's incomplete codec list. See [Bluetooth](BLUETOOTH.md).
- **AVC:** [AOSP review 4043384](https://android-review.googlesource.com/c/platform/frameworks/av/+/4043384). It computes the H.264 bitrate in 64 bits and clamps it to `INT32_MAX`.
- **Codec2 8-bit output:** the vendor graphics driver claims the Mali-450 can draw 10-bit P010 frames, but it can't. Android's software AV1 and VP9 decoders then hand it 10-bit frames, and SurfaceFlinger crashes (#7). The patch reports P010 and RGBA_1010102 as unsupported, so the software AV1, VP9 and APV decoders convert 10-bit video to 8-bit. The check is shared, so the software AV1 (`aom`) and APV encoders also stop advertising P010 input; 10-bit software encoding is out of scope for this box. Hardware decoders don't use this check; 10-bit HEVC through `c2.rk.hevc.decoder` already works.

Each rebuild gives a different `system.img` hash. Use the hash the recipe prints in the steps below.

## 2. Extract the stock `super`

Do this once. It reads the firmware and writes the stock `super` as a raw image:

```bash
python3 -I scripts/rkfw-extract.py FIRMWARE.img out/stock
simg2img out/stock/super.img out/stock/super.raw.img
```

Use this original stock `super` as the hardware input for step 3. Don't use a `super` whose `vendor` has already been patched.

## 3. Verify and repack

```bash
bash scripts/verify-gsi-image.sh --expect-bt-fix --expect-avc-source-fix SYSTEM.img
bash scripts/repack.sh --source-fixes --system-sha256 SYSTEM_HASH \
  SYSTEM.img out/stock/super.raw.img out/tools/aapt2 out/base
```

`verify-gsi-image.sh` is read-only. It checks:
- the filesystem is clean
- the TV launcher, LineageOS Setup Wizard and TV Provision are present, and no GApps are present
- both AVC libraries differ from the vulnerable build
- the Bluetooth module contains the SeekWave fix

With `--source-fixes`, `repack.sh` runs these checks itself and stops if any fail.

### What the repack changes

`repack.sh` takes `vendor`, `vendor_dlkm`, `odm`, `odm_dlkm` and `system_dlkm` from the stock `super` and checks them against pinned hashes. It copies them unchanged, except for three files in `vendor`: the audio policy, the SELinux policy and the file labels. Every change below is on by default, keeps the original file's owner, mode and SELinux label, and is checked again in the packed image.

| Change | What and why | Turn off with |
| --- | --- | --- |
| Audio policy | [`black-audio-policy.py`](../patches/black-audio-policy.py) moves Rockchip's `blehid` remote-microphone module into the main policy and declares it a built-in mic, which LineageOS recognizes. HDMI, Bluetooth and USB routes are unchanged. Input and output hashes are pinned. Based on [BigShoots' UR02 mic policy](https://github.com/BigShoots/X88_Pro_13_AOSP_AndroidTV_ROM/blob/main/release/v58-notes.md). | `--no-audio-policy-fix` |
| Front-panel clock | Adds the clock and Wi-Fi/LAN indicator service and the stock `libled.so` it drives. It runs in its own SELinux domain: [`front-panel.cil`](../patches/sepolicy/front-panel.cil) is appended to the vendor policy, and `/dev/LED_HT1628` and the two network `carrier` files get their own labels. See [front-panel service](#front-panel-service). | `--no-front-panel` |
| Vendor log rules | [`vendor-logs.cil`](../patches/sepolicy/vendor-logs.cil) keeps the SeekWave Wi-Fi driver's `/data/log000`, `log001`, … and the Bluetooth HAL's `skwlog.log` writes denied and out of the audit log. Both retry several times a second and would otherwise use up the kernel's 5 audit messages per second, hiding every other denial. Only matters once SELinux is enforcing. A `skwlog.log` created before these rules keeps its old label: delete it once with root ADB (`rm /data/misc/bluedroid/skwlog.log`). Old `/data/log00*` files can be deleted too, to free space. | `--no-log-rules` |
| Vendor service rules | [`vendor-hals.cil`](../patches/sepolicy/vendor-hals.cil) lets Rockchip services that the stock policy blocks run under enforcing SELinux: the HDMI-CEC service gets its own `/dev/rk_cec` label and its version property, the HDMI and USB cable-state (extcon) files get the label Android expects, the audio service may follow its `remote.txt` link, and KeyMint may read the serial number. Only matters once SELinux is enforcing. | `--no-hal-rules` |
| Remote OK button | Adds `Vendor_a604_Product_0715.kl`, a copy of `Generic.kl` that maps Enter to `DPAD_CENTER`. It affects only the USB remote dongle `a604:0715`. | `--no-remote-keymap` |
| App storage | Appends `ro.fuse.bpf.enabled=false` to `/system/build.prop`. The stock 5.10.157 kernel reports FUSE-BPF support, but Android 15 never loads the program. Without the property, apps can't open their own `Android/data` and `Android/obb` folders. | `--keep-fuse-bpf` |
| Model name | Changes `ro.product.product.model` in the GSI's `product/etc/build.prop` from `AOSP TV on ARM64` to `X88 Pro 13`, the model shown in Settings → About and in Google's device list. Android reads the model from `product` first. Brand, device, manufacturer and the build fingerprint are unchanged. | `--no-model-name` |

If you tested the storage workaround at runtime with `persist.sys.fuse.bpf.override=false`, clear that property before testing the built-in fix; Android checks it first.

The stock boot files still mount `product` and `system_ext` as separate partitions, so the repack recreates them from the GSI's own copies. Android actually uses the copies inside `system.img`; step 4 removes the duplicates.

### Output checks

Before writing the image, the repack:
- runs `e2fsck` on every rebuilt partition
- checks that the partitions fit and are identical in both metadata slots
- lists every APK by package ID and requires the TV launcher, LineageOS Setup Wizard and TV Provision
- fails if any GApps are present (two LineageOS overlays with Google package names are allowed; they contain no apps)

The output is named `lineage-source-fixed-audio-fixed-panel-logs-hals-remote-storage-model-rockchip-super.raw.img`; turned-off changes drop out of the name. Its hash is written to `SHA256SUMS` in the output directory. Filesystem timestamps and UUIDs change on every run, so each repack gets a different hash.

### Check the SELinux policy

Init compiles the vendor policy together with the system policy at every boot, so a policy that does not compile stops the box from booting. Before flashing, compile the new vendor policy on a box that runs the same system image (root ADB), with init's options:

```bash
M=$(mktemp -d); T=$(mktemp -d)
sudo mount -o loop,ro,noload out/base/work/vendor.img "$M"
cp "$M"/etc/selinux/vendor_sepolicy.cil "$M"/etc/selinux/plat_pub_versioned.cil "$T"/
sudo umount "$M"
adb root
adb push "$T"/vendor_sepolicy.cil "$T"/plat_pub_versioned.cil /data/local/tmp/
adb shell 'cd /data/local/tmp && secilc -m -M true -G -N -c 30 \
  /system/etc/selinux/plat_sepolicy.cil /system/etc/selinux/mapping/33.0.cil \
  /system/etc/selinux/mapping/33.0.compat.cil \
  /system_ext/etc/selinux/system_ext_sepolicy.cil /system_ext/etc/selinux/mapping/33.0.cil \
  /product/etc/selinux/product_sepolicy.cil /product/etc/selinux/mapping/33.0.cil \
  plat_pub_versioned.cil vendor_sepolicy.cil -o check.pol -f /dev/null && echo COMPILES
  rm -f check.pol vendor_sepolicy.cil plat_pub_versioned.cil'
```

## 4. Merge `system`

```bash
bash scripts/repack-merged-system.sh BASE_SUPER BASE_HASH out/merged
```

Removes the unused `product` and `system_ext` partitions; the six remaining partition images are copied byte-for-byte. The script first checks that `system.img` holds both trees, with the symlinks and `skip_mount.cfg` that point Android to them. It doesn't resize `system`, so the freed space stays unused. A test image completed boot in 41.5 s.

## 5. Add GApps (optional)

```bash
bash scripts/repack-gapps-test.sh --gsf-first --no-google-setup \
  MERGED_SUPER MERGED_HASH MINDTHEGAPPS_ZIP out/tools/aapt2 out/gapps
```

The script grows `system` by 640 MiB and copies in the MindTheGapps files. It never runs the ZIP's installer. It refuses files that would overwrite existing ones and checks file labels and the filesystem. It also requires Play Store, Play services, Google Services Framework (GSF), the TV launcher, LineageOS Setup Wizard and TV Provision. (`Tubesky.apk` is the TV Play Store.)

The reference image uses both options:
- **`--no-google-setup`** leaves out Google's TV setup wizard. It has only 32-bit code, so Android 15 warns it is incompatible and it then fails. LineageOS Setup Wizard runs instead; sign in to Google from Settings afterwards.
- **`--gsf-first`** moves GSF from `system_ext` to `system`. Without this, Play services claims GSF's data provider and keeps crashing at startup; Android scans `system` first, so GSF keeps it. GSF stays byte-identical, with its original signature and permissions.

Without these options the script builds the earlier variants that include Google's wizard. One Play services exception at boot remains ([#3](https://github.com/nevasaris/x88pro13-lineageos-tv/issues/3)). Test results are in [tests](TESTS.md#current-image-gsf-first-gapps-without-google-setup-wizard).

## Boot image

The stock boot image starts Android with SELinux permissive (`androidboot.selinux=permissive`) and the Wi-Fi country set to `CN`. `make-boot.py` copies the stock `boot.img`, checks its pinned SHA-256, and changes only the boot header's command line: it removes the permissive setting and sets the country you give. Kernel and ramdisk are unchanged.

```bash
python3 -I scripts/rkfw-extract.py FIRMWARE.img out/stock-boot boot
mkdir -p out/boot
python3 -I scripts/make-boot.py --country LT out/stock-boot/boot.img out/boot/boot-enforcing.img
(cd out/boot && sha256sum boot-enforcing.img >SHA256SUMS)
```

With `--country LT` the hash is `c3c5758ca97889e2edfa2d289f96c6242b1f4e3b24e18119642beb773e65def0`, the tested image.

Use your own two-letter country code. `--permissive` keeps SELinux permissive (development only). Before you flash it, read [flashing](FLASHING.md#what-gets-written): under enforcing, the UART shell can no longer turn on network ADB.

## Reference image, all steps

Each command uses the previous step's output and the hash from its `SHA256SUMS`:

```bash
bash scripts/repack.sh --source-fixes --system-sha256 SYSTEM_HASH \
  SYSTEM.img out/stock/super.raw.img out/tools/aapt2 out/ref/base
bash scripts/repack-merged-system.sh \
  out/ref/base/lineage-source-fixed-audio-fixed-panel-logs-hals-remote-storage-model-rockchip-super.raw.img BASE_HASH out/ref/merged
bash scripts/repack-gapps-test.sh --gsf-first --no-google-setup \
  out/ref/merged/lineage-merged-system-test-rockchip-super.raw.img MERGED_HASH MINDTHEGAPPS_ZIP out/tools/aapt2 out/ref/gapps
```

Keep a verified no-GApps image for rollback.

## Front-panel service

[`front-panel/`](../front-panel/) holds a small Java service that drives the four-digit clock and the Wi-Fi and LAN icons through the stock `libled.so`. `repack.sh` builds it with `front-panel/build.sh`, which:
- compiles the service to Java 8 bytecode and converts it with D8 from the R8 jar
- extracts `libled.so` from the stock `super` and checks its pinned hash

The service starts once boot completes, as user `shell` in its own SELinux domain `x88_front_panel`, with ART's JIT turned off. The domain can open only the panel device, read the `carrier` link-state file of `wlan0` and `eth0`, and query the time zone and the 12/24-hour setting. To run `settings` it may start other platform programs, but they stay in the same restricted domain. It has been tested under enforcing SELinux.

- **Clock:** the display follows wall time and redraws at every minute boundary. A background worker reads the time zone and the 12/24-hour setting at startup and then about once a minute. If a read fails, the last good value is kept.
- **Icons:** Wi-Fi and LAN link state is checked every 5 s. An icon is rewritten only when it changes, and on every clock redraw.
- **Resume:** if wall time jumps more than 2 s against the monotonic clock, after sleep or a clock change, the display redraws at once. Smaller jumps are corrected at the next minute.

Host tests need only a JDK:

```bash
bash front-panel/run-tests.sh
```

On-device results are in [tests](TESTS.md).

## Build history

### Codec2 8-bit output build (Dec 14)

The recipe at `06e1b19`, with all three source patches. This is the `system.img` pinned in [`inputs.sha256`](../inputs.sha256). `verify-gsi-image.sh` passed; its checks don't cover the codec2 patch, which was tested on the box (see [tests](TESTS.md)). It was built from the first version of `codec2-no-software-p010.patch` (SHA-256 `bdc94b72…7944`); the current version changes only its comments and commit message, so the compiled code is the same.

| Artifact | SHA-256 |
| --- | --- |
| `system.img` | `3e594a0b4bbc2112633e2aa5973b51a39163faf83f9c9ba0db5d24352b169bdf` |
| `lineage-source-fixed-audio-fixed-panel-logs-hals-remote-storage-rockchip-super.raw.img` | `4dc040aebc151a60e97633bc8b3e6c529c6dcdf6746015feeabdc7b5f3e7f51d` |
| Merged `system` | `0ed3bf782b2afd45bbd84d0ea36f578ebedaaddb4d5f5e02e1d999ab90950a22` |
| Flashed GSF-first GApps `super` | `8cb1ae83e622408e0957b78815c21c3d72814c165b7db217f883abf037288e34` |

### Patched source build (Dec 12)

The first build with both source patches. Compared with the first build's manifest, only two projects changed revision: Bluetooth (`27425b9a…0ab1`) and `frameworks/av` (`54d6769d…defe1`). The binary checks show both fixes are present; they can't prove which base revision was used.

| Artifact | SHA-256 |
| --- | --- |
| `system.img` | `ee6d326bae3bda8d120bcfc8b3637244468febcd3be74a0acb41561ebdcb67ea` |
| Flashed `lineage-source-fixed-remote-apps-rockchip-super.raw.img` | `d5403bf89601101d5b2f3e6b32ea77ace0f45351914464799a1a35f8c2f6c106` |

The image was flashed `super`-only, with no wipe and the existing boot image. Boot completed at 60.2 s. An earlier repack attempt stopped at a busy mount and was discarded.

### Earlier images

| Image | SHA-256 | State |
| --- | --- | --- |
| First source build `system.img` (Dec 12, unpatched) | `23b5e4bc…d328` | Has the AVC bug; lacks the Bluetooth fix. Full hash in [`archive.sha256`](../archive.sha256). |
| `vanilla-rockchip-super.raw.img` | `dbaf4be6…cb58` | Repack of the unpatched build. Never flashed. |
| `vanilla-avc-fixed-rockchip-super.raw.img` | `3574e346…c866` | Same, plus the binary AVC fix. Flashed, later replaced. |
| `lineage-avc-fixed-remote-apps-rockchip-super.raw.img` (v1) | `fc56964f…d299` | Remote keymap, with apps in the separate `product` partition. Booted in 41 s, but Android never saw the apps because that partition isn't mounted. |
| `lineage-avc-fixed-remote-apps-rockchip-super.raw.img` (v2) | `2e4093f4…c1d5` | Same, with the apps inside a grown `system.img`. Boot completed at 47 s. |

The "remote-apps" images bundled F-Droid and VLC. The tooling for that is not included, and the current repack no longer adds them.

To reproduce the earliest no-apps repack from the first build:

```bash
bash scripts/repack.sh --no-audio-policy-fix --no-front-panel --no-log-rules --no-hal-rules --no-remote-keymap --keep-fuse-bpf --no-model-name \
  FIRST_BUILD/system.img out/stock/super.raw.img out/tools/aapt2 out/first
```

Add `--avc-fix` to patch the AVC libraries in the binary. This works only with that exact first build.
