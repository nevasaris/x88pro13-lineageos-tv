# LineageOS 22.2 TV for X88 Pro 13

An unofficial [LineageOS](https://lineageos.org/) 22.2 (Android 15) Android TV port for the **X88 Pro 13** TV box (Rockchip RK3528). It pairs a LineageOS TV generic system image (`lineage_gsi_tv_arm64`), built from source with three small patches, with the box's own stock hardware partitions. This is **not** an official LineageOS release, and this repository contains **tools and documentation only**: no firmware, images or APKs.

> **Experimental.** Flashing needs Rockchip Loader access and, for recovery, a UART console. A wrong write can leave the box unbootable until you restore stock firmware. Flashing from stock is being retested on the current image. Read [flashing and rollback](docs/FLASHING.md) first.

> **Development configuration.** The image is `userdebug`, and network ADB is unauthenticated when enabled. SELinux is enforcing only with the boot image from [`make-boot.py`](scripts/make-boot.py); the stock boot image runs permissive. Do not use it where that matters.

**Tested hardware:** X88 Pro 13 "Black" variant, DDR4 V10 board, 4 GiB / 32 GB, SeekWave SV6160 Wi-Fi/Bluetooth, stock firmware dated 2025-03-06. Other boards sold under the same name may differ.

## Status

Working on the tested box (see [status](docs/STATUS.md) and [test results](docs/TESTS.md)):

- Clean setup through the LineageOS wizard; Google sign-in from Settings and the Play Store (optional GApps variant)
- Hardware H.264 decoding (4K and High 10 clips, a 22-minute film session), HDMI picture and sound
- Wi-Fi including 5 GHz with the LT region, Ethernet, Bluetooth (controller fix included)
- USB remote dongle with a corrected OK button, ordinary USB keyboards
- Front-panel clock and Wi-Fi/LAN indicators
- Apps' own `Android/data` storage, with isolation between apps
- Display sleep and remote wake

Known issues and open work are tracked in [Issues](https://github.com/nevasaris/x88pro13-lineageos-tv/issues): Play services restarts once per boot on the GApps variant, the debug setup is development-only (network ADB unauthenticated), and 10-bit AV1 video plays only in software and lags (#7).

## What this repository provides

- **Source patches** for LineageOS: a SeekWave SV6160 Bluetooth workaround, the upstream AVC bitrate overflow fix, and 8-bit output for the software video decoders (#7).
- **A GSI build recipe** ([`gsi-recipe/`](gsi-recipe/README.md)) that syncs the pinned LineageOS 22.2 manifest, applies the patches and builds `system.img`.
- **Repack tooling** that verifies a built `system.img`, combines it with the verified stock hardware partitions, applies the device fixes (audio policy, front-panel service, remote key layout, app storage property) and produces a flashable `super` image, with optional MindTheGapps.
- **A front-panel clock service** (Java, host-tested) that drives the stock display library.
- **Documentation** of every test, the hardware, and how to flash and roll back.

## Not included

You must obtain these yourself; they are not redistributable here:

- The stock firmware (`Black-20250306` RKFW image, from the seller's [X88 series firmware page](https://boxput.notion.site/X88-Series-Fireware-6f707e5e9b06413aac2df3dc291e67aa)) and anything extracted from it, including the vendor partitions and the front-panel library `libled.so`
- MindTheGapps and any Google apps
- Built `system.img` or `super` images

The two build tools, `aapt2` and Google's R8 jar, are downloaded and checked by `scripts/fetch-tools.sh`. Where to get each input and where to put it: [build requirements](docs/BUILD.md#requirements).

Pinned SHA-256 hashes of the expected inputs are in [`inputs.sha256`](inputs.sha256).

## Documentation

- [Current status](docs/STATUS.md)
- [Build, verify and repack](docs/BUILD.md)
- [Flashing and rollback](docs/FLASHING.md)
- [Hardware inventory](docs/HARDWARE.md)
- [Test results](docs/TESTS.md)
- [Bluetooth investigation](docs/BLUETOOTH.md)
- [Earlier ODS trial (archived)](docs/archive/ODS.md)

## License

Apache License 2.0; see [LICENSE](LICENSE) and [NOTICE](NOTICE). Third-party firmware, libraries and apps referenced here keep their own licenses and are not included.
