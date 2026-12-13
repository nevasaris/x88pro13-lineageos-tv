# Bluetooth: SeekWave SV6160 codec reply

**Status: Bluetooth works on the [source-fixed image](BUILD.md#patched-source-build-dec-12).** After boot, `dumpsys bluetooth_manager` over UART reported `enabled: true`, `state: ON` and zero crashes. The tester also confirmed Bluetooth works. Later, the HP 435 BLE mouse and Denon PerL Pro paired, and Denon A2DP playback worked with the *temporary* audio policy; listening with the permanent policy, pause/reconnect and switching back to HDMI are not yet tested (see [hardware](HARDWARE.md)). On `abfc0867…b21d`, Bluetooth was ON with no HCI aborts or Bluetooth crash entries since boot.

## Before the fix

The framework advertised Bluetooth and BLE, but `bluetooth_manager` reported `OFF` and six Bluetooth process crashes. Remotes & Accessories was blank. Each crash was a native abort at `read_local_supported_codecs_v1_handler: complete_view.IsValid()` (`system/gd/hci/controller.cc:447`). The same crash happened on the ODS trial; both images use byte-identical Black `vendor` and `vendor_dlkm`.

## Hardware

SeekWave SV6160 over SDIO (the DTB declares `seekwave,sv6160`), driven by the Black HIDL vendor HAL `libbt-vendor-seekwave.so`. The controller reports manufacturer `0x0C4D` (SeekWave), HCI/LMP 5.0, revisions `0x0017`.

## Evidence

The vendor HAL already keeps an HCI trace at `/data/misc/bluedroid/btsnoop_hci.cfa`. It was read with rooted network ADB, without reproducing the crash. The filtered result is `out/vanilla/bt-evidence.yisfoZTv/codec-response.txt`; keep the raw trace local.

- Six queries `01 0b 10 00` (Read Local Supported Codecs v1, `0x100B`), six identical replies `04 0e 06 01 0b 10 00 05 00` (H4 Command Complete).
- The reply claims success (`00`) and five standard codecs (`05`), but only one byte follows. Five codec IDs plus a vendor count are required, so at least five bytes are missing.
- The supported-commands bitmap advertises v1 (octet 29 = `0xf8`) but not v2 (octet 45, bit 2 clear), so there is no v2 fallback.
- The trace is taken after SeekWave's transport reassembly, just before the HAL hands packets to Android. It shows the reply is malformed at that boundary. It cannot tell whether the firmware or the SDIO transport produced it.

## Ruled out

- **A legal short error.** The status byte is success.
- **Disabling the query** with `bluetooth.hci.disabled_commands=295`. At this revision, Android has no v2 fallback, so both codec lists end up empty. The tester preferred to keep the query.
- **Firmware swaps.** Public SeekWave firmware found online (TinkerBoard SWT6621S, an Armbian X88 build) has different sizes from the installed SV6160 images; none is a validated substitute.
- **Newer LineageOS/AOSP.** Lineage 23.2/24.0 and AOSP 16/17 keep the same fatal check.

## Patch

[`patches/bluetooth-seekwave-sv6160.patch`](../patches/bluetooth-seekwave-sv6160.patch) applies to `packages/modules/Bluetooth` at `91f49c7bd4d27d157a6a57970cd2331dbd440a78`. It keeps sending v1 and parses valid replies normally. Only for the exact controller identity above and the exact payload `00 05 00`, it logs `SeekWave SV6160: codec capability unavailable (incomplete list)` and continues startup with empty codec lists. Any other malformed reply still aborts. It invents no codec IDs. It also adds regression cases to the upstream Controller test fixture. Linux handles invalid codec lists the same way: it frees them and continues init.

**Impact:** the codec list only drives hardware offload of headset call audio (eSCO). Pairing, remotes, keyboards and A2DP music do not use it.

## Verification so far

- `git apply --cached --check` passes against the pinned source.
- A host harness (`out/bluetooth-seekwave-test/`) compiles the real handler with the upstream generated HCI packet views. Before the patch, the captured reply hits the original assertion. After it, all six tests pass: the capture is handled, both codec lists survive a valid reply, and mismatched identities or other malformed replies still abort.
- The patched GSI passed offline inspection and booted. The Bluetooth APEX contains the expected log string, but we did not capture the warning at runtime. The builder did not produce a Linux host binary for the upstream test target, so that suite did not run.
- Startup and general use are confirmed. We did not record separate scan, pairing or Bluetooth audio results.
