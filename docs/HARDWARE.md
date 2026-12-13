# X88 Pro 13 Black — DDR4 V10 hardware

This inventory is for the project’s **4 GiB RAM / 32 GB eMMC** unit, not every box sold as X88 Pro 13. The live device tree identifies it as `Rockchip RK3528 X88PRO DDR4 V10 Board`. The ROM pairs LineageOS 22.2 TV (Android 15, ARM64) with the Black 2025-03-06 stock hardware partitions and Rockchip Linux `5.10.157+` boot kernel. See the [status](STATUS.md) for the flashed image and [test results](TESTS.md) for earlier builds.

**Observed** means measured on this unit or confirmed by the tester; **advertised** means a product listing or codec declaration, not a passed test. A detected driver or port does not establish that it works end to end.

## Board and storage

| Item | What we know |
| --- | --- |
| SoC and CPU | **Observed:** Rockchip RK3528; four ARM Cortex-A53 cores (`CPU part 0xd03`). The ROM runs ARM64. |
| GPU | **Observed:** SurfaceFlinger reports `ARM, Mali-450 MP, OpenGL ES 2.0`. **Advertised:** Mali-450 MP2. The renderer string does not confirm the MP2 core count. |
| RAM | **Observed:** the board identifies as DDR4 V10 and Linux reports `4003212 kB` of usable RAM on this 4 GiB unit. |
| Internal storage | **Observed:** eMMC (`mmcblk2` reports `MMC`); the 32 GB SKU exposes 31,268,536,320 bytes (29.12 GiB) at block-device level, before partition and filesystem overhead. |
| Other SKUs | **Advertised:** Black models also come in 2 GB / 16 GB and 4 GB / 64 GB. Do not assume their board, firmware, or radio is interchangeable. |

## Ports, radio and controls

| Interface | What we know |
| --- | --- |
| HDMI | **Observed:** monitor picture and HDMI sound work. The connected monitor exposes 1080p modes. **Advertised:** HDMI 2.0b and up to 4K60. 4K HDMI output, HDR, and HDMI-CEC have not been verified. Decoding a 4K stream is a separate test. |
| Analog AV | The round jack next to Ethernet is labeled **AV**, not a standard headphone jack. Linux exposes a Rockchip analog codec, but usable analog audio/video and the V10 breakout pinout are **unverified**. Use a known-compatible breakout for testing. |
| Optical S/PDIF | **Advertised:** optical digital audio output. **Observed:** the ALSA S/PDIF device exists; optical playback and passthrough are untested. |
| USB Type-A | **Observed:** the blue port enumerated a hub at SuperSpeed (5 Gbit/s), and USB 2 devices worked via that hub. The black USB 2 port was used for Rockchip Loader. Android USB ADB did not bind to a gadget controller; Loader working does not establish USB ADB works. |
| microSD | **Advertised:** microSD/TF slot. Card read/write and boot from card are untested. |
| Ethernet | **Advertised:** 10/100 RJ45. **Observed:** with a cable connected, Ethernet worked and the front-panel LAN indicator lit; Android prefers it over Wi-Fi and Wi-Fi reconnects when it is unplugged. Throughput is unmeasured. |
| Wi-Fi | **Observed:** SeekWave SV6160 (EA6521QF profile), connected with regulatory country `LT` at 5520 MHz (DFS channel 104) on an earlier LineageOS build and at 5180 MHz (non-DFS channel 36) on the reference image, as 802.11ac at 40 MHz and 200 Mbit/s. **Advertised:** Wi-Fi 6. 802.11ax link mode and 2.4 GHz have not been verified. |
| Bluetooth | **Observed:** SeekWave SV6160, HCI/LMP 5.0. The HP 435 BLE mouse and Denon PerL Pro pairing worked. Denon A2DP playback worked with the temporary audio-policy fix; the permanent image loads the corrected policy, but post-flash listening is not recorded here. Bluetooth pause/reconnect behavior remains open. See [Bluetooth investigation](BLUETOOTH.md). |
| Remote and IR | **Observed:** the `a604:0715` USB-dongle remote works with the bundled device-specific mapping (`Vendor_a604_Product_0715.kl`), confirmed after a clean wipe with no live override; ordinary USB keyboards keep `Generic.kl`. The USB receiver exposes an ALSA capture device. The tester confirmed remote mic operation with the temporary policy; that does not verify Rockchip’s separate Bluetooth BLEHID mic path. **Advertised:** IR receiver; it loads the stock vendor layout `ffa90030_pwm.kl`, but no stock IR remote was available to press buttons. |
| Front panel | **Observed:** `/dev/LED_HT1628` drives the four-digit clock and colon. The temporary clock advanced correctly with Wi-Fi lit and LAN dark while unplugged. The flashed service starts after boot. The tester confirmed the clock and both LAN and Wi-Fi indicators on the previous original-helper image. The tester confirmed the clock and both indicators with the rewritten helper too, and the clock kept correct time through display sleep. Exact rollover timing and true kernel suspend are not tested (the box does not deep-suspend). |
| Power and service access | **Advertised:** 5 V / 2 A DC supply. **Observed:** UART console works at 1,500,000 baud, 8N1; network ADB works when enabled. See [flashing and rollback](FLASHING.md) for Loader access. |

## Video decode on LineageOS

Android’s MediaCodec API can expose either hardware or software decoders. Vendor XML limits and OMX compatibility names do not prove a separate hardware path or sustainable playback.

| Format | Evidence |
| --- | --- |
| AVC / H.264 | Rockchip `c2.rk.avc.decoder`. **Verified with the source AVC fix (`1079e5a6…3816`):** VLC used the hardware decoder for 4K High and 1080p High 10 test clips, and Kodi decoded about 22 minutes of a 1080p film in hardware. Sustained 4K playback is a separate, untested performance check. |
| HEVC / H.265 | Rockchip `c2.rk.hevc.decoder`, with `OMX.rk.video_decoder.hevc` as an alias. **Observed on the previous GApps image:** MediaCodec metrics show the hardware component used for a 1920×1080 stream. Sustained playback, 4K and 10-bit HEVC are unverified. |
| VP9 | Rockchip `c2.rk.vp9.decoder` is declared in vendor XML. Hardware playback and 4K performance have not been tested here. |
| AV1 | No vendor AV1 hardware decoder was found in the inspected build’s codec declarations. Android ships software AV1 components, including `c2.android.av1-dav1d.decoder`; AV1 playback speed has not been measured. This describes the inspected build, not a claim about undocumented silicon capability. |

## References and limits

- [Boxput Black model listing](https://boxput.com/product/x88-pro-13-black-rockchip-rk3528-android-13-tv-box/) — advertised variants, specifications, and ports; not a V10 board manual.
- [Rear-panel photo](https://androidtvbox.eu/wp-content/uploads/2023/04/X88-Pro-13_2.jpg) — AV label, not a pinout.
- [BigShoots X88 AOSP ROM](https://github.com/BigShoots/X88_Pro_13_AOSP_AndroidTV_ROM) — related front-panel and BLE remote work; its test results do not carry over to this image.
- Device evidence: device tree, CPU and memory reports, block-device capacity, SurfaceFlinger renderer, ALSA and DRM enumeration, and Android vendor codec declarations and MediaCodec metrics. Raw logs and firmware stay local.

No verified V10 schematic, board-specific kernel source, or analog AV pinout is available in this repository. Remaining tests are tracked in [GitHub Issues](https://github.com/nevasaris/x88pro13-lineageos-tv/issues).
