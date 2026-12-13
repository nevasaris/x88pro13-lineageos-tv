# ODS trial (archived)

Before building LineageOS ourselves, we tried a prebuilt third-party image: the [ODS LineageOS 22.2 `tv_arm64` GSI (2026-12-07)](https://github.com/ods-releases/tv_arm64/releases/tag/lineage-22.2-20261207-UNOFFICIAL-tv_arm64-gsi) ([archive](https://github.com/ods-releases/tv_arm64/releases/download/lineage-22.2-20261207-UNOFFICIAL-tv_arm64-gsi/lineage-22.2-20261207-UNOFFICIAL-tv_arm64-gsi.img.tar.gz)). It shipped Google TV Home, Play Store, Play services and the Google TV Setup Wizard. We dropped it in favour of our own build without GApps. Thanks to ODS for publishing it.

This page is history. The current build is in [BUILD.md](../BUILD.md); current results are in [TESTS.md](../TESTS.md).

## What carried over

- **AVC/H.264 overflow.** Found here first: `mediaserver32` and `system_server` aborted in the AVC High 10 bitrate calculation. It is an upstream Android bug, present byte-for-byte in our own build. The hash-gated binary fix [`patches/avc-overflow.py`](../../patches/avc-overflow.py) was boot-tested here and is reused by `scripts/repack.sh --avc-fix`.
- **Black hardware partitions.** The verified no-wizard super (`out/no-wizard/ods-no-wizard-super.raw.img`, SHA-256 `bd9b88597a20a0091f7d06ea170909c2aaaf87b128c3715aaa06734b59594a0e`) supplied the five hardware partitions for the first repacks. They are byte-identical to the Black stock firmware's, which `scripts/repack.sh` now uses directly. This super still boots as a fallback (with GApps).
- **LT Wi-Fi boot image, remote keymap, Loader readback caveat.** First tested on this image. They are documented in the current docs.

## Repack workflow

[`scripts/archive/repack-ods.sh`](../../scripts/archive/repack-ods.sh) starts from the local preassembled ODS/Black raw super, not the downloadable archive. That base combines ODS system, system_ext and product with Black's five hardware partitions; recreating it from the original archive was never automated.

```bash
f=FIRMWARE_DIR
bash scripts/archive/repack-ods.sh avc "$f/experiments/ods-22.2/ods-super.raw.img" out/avc
bash scripts/archive/repack-ods.sh no-wizard "$f/experiments/ods-22.2-avc-fix/ods-avc-fixed-super.raw.img" out/no-wizard
```

- `avc` applies the binary AVC fix to both `libmedia_codeclist_capabilities.so` copies, keeping their SELinux label.
- `no-wizard` removes both copies of `SetupWraithPrebuilt` (hash-checked) and confirms TvProvision and TV Home are unchanged.

Both check the input digest, filesystem integrity and both metadata slots. Allow about 25 GiB per build.

## Results

| Scope | Result |
| --- | --- |
| Original repack | Framework restarted after boot; tombstones showed the AVC High 10 overflow in `mediaserver32` and `system_server`. |
| AVC-patched | Flashed super only, no wipe. Boot completed at 37.2 s; same main process PIDs around 98 and 120 s; no sampled overflow recurrence. |
| TV Home | Google TV Setup Wizard won Home resolution and crashed on `WifiManager.getCurrentNetwork()` with Permission denied, even with setup flags set. The built-in launcher worked when started manually over UART. |
| No-wizard | Removing SetupWraith fixed Home: booted with LT boot and existing userdata to `com.google.android.tvlauncher/.MainActivity` without a manual launch; a later reboot reached it by 46 s via TV Settings FallbackHome. Clean first boot was never tested on this image. |
| Google sign-in | Add account first showed a black screen while bundled Play services (`com.google.android.gms.persistent`, 23.48.16) repeatedly crashed initializing `GservicesProvider` with `NullPointerException`; cause unknown. After a reboot, the tester confirmed sign-in worked. VLC installed and ran; playback was untested. |
| Framework restart | `system_server` crashed with `IllegalStateException: Main thread not allowed to quit` while TV Settings' All Files Access screen was open. This is a LineageOS code path, so it may affect the current build too; see [TESTS.md](../TESTS.md). |
| HDMI | The tester reported a black, sometimes flickering picture while Android reported the display on and HDMI connected. UART was briefly unresponsive; a power cycle recovered it. Not reproduced since. |

Raw boot logs, tombstones and codec-crash notes are not published.
