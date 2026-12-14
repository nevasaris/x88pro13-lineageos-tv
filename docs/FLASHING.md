# Flashing and rollback

> **WIP** Flashing from stock needs to be retested.

Flashing replaces system software on your box. Keep a verified stock firmware image and a working rollback image before you start, and back up anything you want from userdata. A `super` write does not touch boot, recovery or userdata, but a factory reset erases accounts, apps and settings.

## What gets written

- **`super`**: a 4 GiB raw image holding `system` and the stock hardware partitions (`vendor`, `vendor_dlkm`, `odm`, `odm_dlkm`, `system_dlkm`). In the current merged layout, the `product` and `system_ext` trees live inside `system`. It contains no boot, recovery or userdata. It is not an RKFW factory image, Fastboot update ZIP or recovery ZIP.
- **`boot`** (recommended): the stock 2025-03-06 boot image with two changes in the boot header command line, made by [`make-boot.py`](../scripts/make-boot.py) (see [build](BUILD.md#boot-image)): `androidboot.selinux=permissive` is removed, so Android boots with SELinux enforcing, and `androidboot.wificountrycode=CN` is set to your country (the tested box uses `LT`, EU rules). A `super`-only flash leaves boot alone. Keep a copy of the boot image you are replacing.
  - **Before the first enforcing boot**, if you use network ADB: with root ADB run `setprop persist.adb.tcp.port 5555`. Under enforcing, the UART shell may not set the ADB port, so this persistent setting is the way back in. Under enforcing, the UART shell also cannot run `ip`; `dumpsys connectivity | grep LinkAddresses` shows the address.
  - **Write it** from Loader like `super`: `sudo rkdeveloptool ppt` must show `boot` at `0000C800` on the tested board, check the image with `(cd out/boot && sha256sum -c SHA256SUMS)`, then `sudo rkdeveloptool wlx boot "$img"` with the full path. To go back, write the saved image the same way. U-Boot on this box ignores keys on UART, so if Android does not start, reach Loader with the hidden button.

## Loader writes

Requires [`rkdeveloptool`](https://github.com/rockchip-linux/rkdeveloptool) on the host and a USB connection to the box's OTG port.

1. Enter Loader. From a running Android shell, `reboot loader` works. The hidden button can reach either Loader or Recovery, so trust the tool, not the button.
2. `sudo rkdeveloptool ld` must show exactly one `2207:350c` device in Loader. `sudo rkdeveloptool ppt` must show `super` at `001E5000` and `userdata` at `009E5000` (512-byte LBAs) on the tested board. Stop if yours differs. Android Recovery and locked-bootloader Fastboot are not Loader.
3. Verify the image against its `SHA256SUMS`, then `sudo rkdeveloptool wlx super "$img"` with the full path. Keep USB and power connected.
4. After the write reports 100% with no errors, reboot with `sudo rkdeveloptool rd`. A UART console at 1500000 baud, 8N1 shows boot progress.

## Factory reset

After switching between GApps and no-GApps images, or when setup misbehaves, reset userdata:

- **TV menu:** Settings → Device Preferences → About → Factory reset.
- **From Recovery** (used for the clean-install tests): `reboot recovery` from Android reaches stock Recovery's "No command" screen, whose adbd runs on USB. Run `adb root`, mount `/dev/block/by-name/cache` on `/cache`, check that `/cache/recovery/command` does not exist, write `--wipe_data` to it, read it back, `sync` and unmount. Then `adb reboot recovery`. Recovery logs `Formatting /data`, `/cache`, `/metadata` and `Data wipe complete`, then boots Android.

## Rollback

A `super` rollback restores system and vendor partitions only; it **does not restore wiped accounts, apps or settings**. Switching to an older image with newer userdata has not been tested; reset if the older image misbehaves.

### Tested images

Built with the repack scripts in this repository from the inputs in [`inputs.sha256`](../inputs.sha256). No images are distributed; the hashes identify what was tested. Rebuilt images will normally have different hashes (filesystem timestamps and UUIDs vary), so keep your own builds and their `SHA256SUMS`.

| Image | SHA-256 | Notes |
| --- | --- | --- |
| GApps (`--gsf-first --no-google-setup`), app storage fix | `abfc086745be12a5563113f1780add7cbd58bf37c6d78e61047f6ee16f0bb21d` | Reference image; clean setup verified |
| GApps (`--gsf-first`) with Google's wizard, app storage fix | `b1461870d6593eac7aabbf04a214d34bb78c17b56dcdcb003824a5f83729dafe` | Booted on existing userdata; Google's wizard fails after a reset |
| GApps (`--gsf-first`) without the app storage fix | `1079e5a68ee33476b17d9f7c5095babfc1e43d3254fe647ed5feee53369a3816` | Video, HDMI and panel checks; apps cannot use `Android/data` |

### Stock firmware and backups

- **Full stock restore:** the Black 2025-03-06 RKFW factory image (`Black-20250306.verified.RKFW.img`, SHA-256 in [`inputs.sha256`](../inputs.sha256)) via Loader. Download `X88 PRO 13 Black RK3528 20250306 img.zip` (under "X88 PRO 13 Black RK3528", version 1) from the seller's [X88 series firmware page](https://boxput.notion.site/X88-Series-Fireware-6f707e5e9b06413aac2df3dc291e67aa); the ZIP holds one image whose SHA-256 matches the pin. Check it before use. It was tested on this box and may erase userdata.
- **Back up before changing boot.** Read partitions with rooted ADB (`dd` from `/dev/block/by-name/…`) and hash them on the box and on the host. Don't rely on Loader `rl` readbacks: on this box, reads of boot reported success but returned `0xCC` after the first 7 MiB.
- The `security` partition may hold device-specific secrets; never publish partition backups.

## Debug access (development only)

These settings were used for development on a trusted home network. They are **not safe** on other networks and are not a release configuration.

- **UART:** 1500000 baud, 8N1, gives an Android shell.
- **Network ADB without pairing:** the test images use `ro.adb.secure=0`. With the permissive boot image, from the UART shell: `setprop service.adb.tcp.port 5555`, then `setprop ctl.restart adbd`; on the host, `adb connect <box-ip>:5555`. It does not survive a reboot. With the enforcing boot image, set `persist.adb.tcp.port` instead, as root and before switching (see [what gets written](#what-gets-written)). Never expose the port beyond a trusted LAN or forward it to the internet; use paired wireless debugging elsewhere.
- **Root:** after a reset, enable **Settings → System → Developer options → Rooted debugging** before `adb root`, and check `id -u` returns `0`.
