# Test results

## Model name

The Dec 14 `system.img` (`3e594a0b…9bdf`) repacked with the model name change; GSF-first GApps `super` SHA-256 `0186a8db3282551c7db6dcef60b515dc151e9bed2f345ea8cf26d6b95637e274`. Flashed `super` only; the enforcing boot image and userdata were kept.

| Scope | Result |
| --- | --- |
| Repack | The only change to the product `build.prop` was `ro.product.product.model=AOSP TV on ARM64` → `X88 Pro 13`; the packed `system` and `product` images both carry it. |
| Boot | Boot completed under enforcing. `ro.product.model` is `X88 Pro 13`; `ro.product.brand` (`Android`), `ro.product.device` (`generic_arm64`), `ro.product.manufacturer` (`unknown`) and `ro.build.fingerprint` are unchanged. The user's device name setting was kept. |

## Software decoders kept on 8-bit output (#7)

`system.img` SHA-256 `3e594a0b4bbc2112633e2aa5973b51a39163faf83f9c9ba0db5d24352b169bdf`, built with [`codec2-no-software-p010.patch`](../patches/codec2-no-software-p010.patch); GSF-first GApps `super` SHA-256 `8cb1ae83e622408e0957b78815c21c3d72814c165b7db217f883abf037288e34`. Flashed `super` only; the enforcing boot image and userdata were kept. Boot completed under enforcing.

| Scope | Result |
| --- | --- |
| Before | The same 1080p 10-bit AV1 file in Kodi: with both MediaCodec options on, SurfaceFlinger aborted on a P010 buffer and the UI restarted; with Surface off there was sound but no picture. |
| After, Surface on | With both MediaCodec options on, Kodi used `c2.android.av1-dav1d.decoder` and the tester confirmed picture and sound, with no crash. The log had no SurfaceFlinger abort or `UpdateTexImage` error. |
| After, Surface off | With MediaCodec on and MediaCodec (Surface) off, the case that gave sound but no picture before, the tester confirmed picture and sound on the same image. |
| Performance | Playback is laggy in both modes. The RK3528 has no AV1 hardware decoder, so four Cortex-A53 cores decode and convert each 10-bit frame; dav1d started with 2 threads. This is a hardware limit, not a fault in the patch. |
| Hardware decoders | Not affected by the patch; 10-bit HEVC through `c2.rk.hevc.decoder` played on the previous image and uses the same path. |

## SELinux enforcing from boot (#2)

`super` SHA-256 `0294deb69310f58ae569278ad10fe13eb181a07e0305b7d29d2679f0fc54c3a1` (the recipe plus [`vendor-hals.cil`](../patches/sepolicy/vendor-hals.cil)) and `boot` from `make-boot.py --country LT`, SHA-256 `c3c5758ca97889e2edfa2d289f96c6242b1f4e3b24e18119642beb773e65def0`. Userdata kept; `persist.adb.tcp.port=5555` was set as root before the first enforcing boot.

| Scope | Result |
| --- | --- |
| Boot | `getenforce` is `Enforcing` from the start and `/proc/cmdline` has no `androidboot.selinux`. Boot completed normally. `/dev/rk_cec` is `x88_cec_device`; the HDMI and USB extcon nodes are `sysfs_extcon`. |
| Tester checks | On this image, all passed: remote buttons, remote voice search, HDMI sound, HDMI unplug and replug during playback (picture and sound return), Bluetooth audio, front-panel clock and Wi-Fi icon, Play Store, and an ordinary YouTube video. |
| Fixed denials | Without `vendor-hals.cil`, the audio HAL's reads of `/data/vendor/HBG/remote.txt` were denied about 20 times a second, and `audit_lost` reached 11243. The CEC service could not open `/dev/rk_cec` or set `vendor.sys.hdmicec.version`; `system_server` could not read the extcon cable names; KeyMint could not read `ro.serialno`. With it, a live load showed the CEC service running with the property set and no denials; after a full boot no audit messages were lost. |
| Remaining denials | All logged, none tied to a visible fault: LineageOS lookups for display, touch and charging HALs the box doesn't have; vendor init settings for defaults (time zone, locale, orientation) and a few `chmod`/`chown`s; the Mali driver recording its version in a property; Bluetooth's state property and snoop log; `system_suspend` wakeup statistics; Rockchip's DRM service copying the serial number; `tee-supplicant` setting `vendor.security.tee_supplicant`, a property nothing reads. |
| Not tested | HDMI-CEC with a CEC TV. |
| Debug access | Under enforcing the UART shell may not set `service.adb.tcp.port` and gets no output from `ip`; `persist.adb.tcp.port` brings network ADB up on its own, and `dumpsys connectivity` shows the address. U-Boot ignores Ctrl+C on UART, so it is not a way into Loader. |
| Kodi | *Root filesystem* in the file browser is denied (`untrusted_app` reading `/`), as on any enforcing Android device. A 10-bit AV1 file crashed the display; that is not SELinux, and is fixed in the section above (#7). |

## SELinux test image: front-panel domain and vendor log rules (#2)

The reference recipe plus [`front-panel.cil`](../patches/sepolicy/front-panel.cil) and [`vendor-logs.cil`](../patches/sepolicy/vendor-logs.cil); `super` SHA-256 `2de2e3227670298c939ac2b661f24d0b6234aa7d60210c315cc4c19ba5efd8c6`. Flashed `super` only, so boot (still permissive) and userdata were kept.

| Scope | Result |
| --- | --- |
| Before the change | With `setenforce 1` on the reference image, only the front-panel clock broke: the service ran as `shell`, which may not use the unlabelled `/dev/LED_HT1628`, and init could not restart it. Remote, YouTube, Play Store, Bluetooth audio and Wi-Fi kept working. |
| Boot | `sys.boot_completed=1`. Init compiled the vendor policy with the GSI policy; the box ignores the stock precompiled policy in `/odm` because its hash does not match the GSI. The vendor policy was also checked on the box before flashing, as in [Check the SELinux policy](BUILD.md#check-the-selinux-policy). Init started the service in `x88_front_panel` as `shell`; `/dev/LED_HT1628` is labelled `x88_led_device`, the `wlan0` and `eth0` `carrier` files `x88_net_carrier` (their `carrier_changes`, `carrier_up_count` and `carrier_down_count` stay `sysfs`). The Wi-Fi SDIO host is `mmc0` on some boots and `mmc1` on others; both were checked, with no front-panel denials from boot, and `skwlog.log` `x88_skw_bt_log_file`. |
| Enforcing | After `setenforce 1`: 70 s with no audit messages lost to the rate limit and the service still running. The only denial was Play services reading `/data/local`, which the platform policy already tags `bug=b/146166941`. On the previous build (same policy apart from the three counter files above) the tester confirmed the front-panel clock, Play Store, Wi-Fi and Bluetooth audio (an MP3 played in Kodi to a Bluetooth speaker), with no further denials apart from Kodi's below. On the previous test image the remote also worked and 12-hour mode changed the panel to `08:25`, so the time zone and `settings` queries work in the domain. |
| Kodi | Kodi's file browser cannot list `/` (`untrusted_app` read of `rootfs`, denied); this is standard Android policy. Browsing *External storage* works. |
| YouTube | Encrypted videos stutter or fail above 480p; the same happens under permissive, so it is not SELinux. See #5. |
| Audit flooding | Before the `dontaudit` rules, the SeekWave Wi-Fi driver (`/data/log000`, `log001`, …) and Bluetooth HAL (`skwlog.log`) used up the kernel's 5 audit messages per second; `audit_lost` reached 5037 and other denials were dropped. Under permissive both logs keep growing (35 MB and 68 MB on this box). |
| Not yet done | This image still booted permissive; for enforcing from boot see the section above. Network ADB is still unauthenticated. |

## Current image: GSF-first GApps without Google setup wizard

The GSF-first GApps build without `SetupWraithPrebuilt` (`--no-google-setup`); see [status](STATUS.md). Paths under `out/` are the author's local build outputs; firmware, APKs and raw logs are not published.

| Scope | Result |
| --- | --- |
| Flash and clean boot | Loader wrote `super` to 100%. Recovery's `--wipe_data` command formatted `/data`, `/cache` and `/metadata` and reported `Data wipe complete`. UART recorded `sys.boot_completed=1` at 142.6 s. LT boot and stock recovery unchanged. |
| Setup | LineageOS Setup Wizard ran, with no `DeprecatedAbiDialog` in the log; the tester completed it. `device_provisioned`, `user_setup_complete` and `tv_user_setup_complete` are all 1. `pm path` finds no SetupWraith; only the inert LineageOS overlay that targets it remains. |
| Google | The tester connected Wi-Fi and signed in from Settings, and the Play Store works. After a reboot the TV Home screen returned; Play services running, one Google account present. |
| Crashes (#3) | One `com.google.android.gms.persistent` `NullPointerException` per boot: `String.split` in `ActivityThread.installProviderAuthoritiesLocked`, reached via `handleInstallProvider` (the provider install sent to already-running processes after user unlock). The process restarts; sign-in, Play Store and reboot to Home work. Cause: Play services 23.48.16 declares `.gservices.provider.GservicesProvider` in `com.google.android.gms.persistent` with `authorities=@string/checkin_gservices_authority` and `enabled=@bool/platformIsAtLeastV`; on API 35 those resolve to `com.google.android.gsf.gservices` and `true`. With `--gsf-first`, GSF (14-10342258) owns that authority, so Package Manager registers the Play services copy without one, and the null authority is passed to the process. Without `--gsf-first` (first GApps image, logs in `out/gapps-flash.9D0AXW6Y/`), Play services owned the authority and crash-looped instead: `Unable to instantiate application co.g.App ... Unable to get provider com.google.android.gms.gservices.provider.GservicesProvider: java.lang.NullPointerException`. The current single restart is the lesser failure. Removing GSF would likely restore the crash loop; not tested. Recheck if Play services updates from 23.48.16. |
| App storage | `ro.fuse.bpf.is_running=false` after the wipe. |
| Sleep and wake | The tester put the box to sleep and woke it with the remote; the picture returned and the front-panel clock kept the correct time. The kernel never suspended: `/sys/power/suspend_stats` showed 0 successes and 0 failures, and kernel uptime kept advancing. Android turns the display off and the Wi-Fi driver enters power-save (`SETSUSPENDMODE 1`/`0`). Deep suspend is not pursued; on mains power its saving is small and it is a common source of wake and Wi-Fi faults. |
| Ethernet | With a cable connected, the tester confirmed Ethernet worked and the front-panel LAN indicator lit. Android preferred Ethernet and Wi-Fi had no address meanwhile; after unplugging, Wi-Fi reconnected and the tester confirmed everything works. Throughput was not measured. |
| Wi-Fi non-DFS (#1) | With the router's `namai-5G` network moved from channel 104 to channel 36 (5180 MHz, non-DFS) and Ethernet unplugged, the box followed it: 802.11ac, 40 MHz, VHT-MCS 9, 200 Mbit/s each way, −47 dBm. After a reboot it rejoined channel 36 on its own (checked 197 s after boot: 200 Mbit/s, −59 dBm). Throughput was not measured. |
| Bluetooth | Bluetooth `ON` with no Bluetooth crash-buffer entries or HCI aborts since boot; the SeekWave codec-reply abort is fixed by the source patch (see [Bluetooth](BLUETOOTH.md)). |
| Input | InputReader loads `Vendor_a604_Product_0715.kl` only for the `a604:0715` dongle interfaces. The Logitech USB keyboard (`046d:c328`) and the HP 435 Bluetooth mouse use `Generic.kl`; the stock IR receiver `ffa90030.pwm` (`524b:0006`) uses the stock vendor `/vendor/usr/keylayout/ffa90030_pwm.kl`. The tester confirmed the keyboard's arrow keys and Enter work in menus. No stock IR remote is available, so IR buttons were not pressed; its layout comes from the stock vendor partition, which the repack checks is unchanged apart from the audio policy file. |

## Previous image: GSF-first GApps with app storage fix

Same as the previous image, plus `ro.fuse.bpf.enabled=false` in `/system/build.prop`; see [status](STATUS.md).

| Scope | Result |
| --- | --- |
| Flash and boot | `persist.sys.fuse.bpf.override` was cleared first. Loader wrote `super` to 100%; no wipe and no change to LT boot or stock recovery. UART recorded `sys.boot_completed=1` at 41.8 s. |
| App storage | `ro.fuse.bpf.enabled=false` (from the image), `ro.fuse.bpf.is_running=false`, override empty. `Android/data` bind mounts were present, with no `Rejected access` lines. The fuseMedia BPF program is still not loaded, as expected. In-process Termux test: its own directory allowed create, write, read and delete; Kodi's directory refused listing, reading and writing. Kodi started, stayed in the foreground and wrote its log; no fatal signals. |
| Carried over | Userdata kept: Play Store account, Kodi, VLC and Termux. Other user checks were not repeated; `system` differs from the previous image only in `build.prop`. |

## Previous image: GSF-first GApps with rewritten front panel and default remote keymap

See [status](STATUS.md) for the exact artifact and [rollback](FLASHING.md#rollback) for alternatives.

| Scope | Result |
| --- | --- |
| Flash and boot | Loader wrote `super` to 100%; no wipe and no change to LT boot or stock recovery. UART confirmed `sys.boot_completed=1`, Catapult focused, and setup and provisioning flags both set. |
| Remote keymap | Android loaded `/system/usr/keylayout/Vendor_a604_Product_0715.kl` on three dongle interfaces. The tester confirmed the dongle's OK button works as intended. Ordinary USB keyboard and stock IR behavior were not rechecked. |
| Front panel | Rewritten service running after boot. The tester confirmed the clock and both LAN and Wi-Fi indicators work. Rollover timing, preference changes and suspend/resume were not measured. |
| Apps | Offline APK inventory matches the preceding image: GSF-first GApps without bundled F-Droid or VLC. The tester confirmed Play Store sign-in works. Voice search was not retested. |
| HDMI | The tester confirmed picture and sound over HDMI. |
| H.264 playback | The three `out/h264-test/` clips were pushed to `/sdcard/Movies` with matching SHA-256 sums. VLC was installed from the Play Store and given standard media access, not All Files Access. The tester confirmed all three play smoothly. VLC's own process created `c2.rk.avc.decoder` for the 3840×2160 clip and for the 10-bit 1080p clip (`C2RKMpiDec` logged `10bit profile tag`), and the resource manager recorded `hw-video-codec` for VLC's UID. The software decoder `c2.android.avc.decoder` appeared only in `mediaserver32`, not VLC. The clips last about five seconds, so this is not a sustained-playback test. The crash buffer had no `system_server` or `mediaserver32` entries. |
| App storage | Cause found and runtime workaround confirmed. Before: `ro.fuse.bpf.is_running=true` because the kernel reports `fuse_bpf: supported`, so vold skipped the `Android/data` and `Android/obb` bind mounts. `/system/etc/bpf/fuseMedia.o` is present, but `/sys/fs/bpf/prog_fuseMedia_fuse_media` was never loaded, so MediaProvider ran FUSE without BPF and `FuseDaemon` rejected every app's own directory (VLC uid 10103: 82 rejections; Kodi 21.2 from Play Store, uid 10105: 273 rejections, then SIGABRT opening `kodi.log`). The UART boot log shows `NetBpfLoad: Android V requires 5.10 kernel to be 5.10.199+` for kernel 5.10.157, followed by 339 rate-limited lines; that the same kernel check stops `fuseMedia.o` loading is likely but not confirmed. Workaround: `setprop persist.sys.fuse.bpf.override false` and reboot. After the reboot `ro.fuse.bpf.is_running=false`, Kodi's process has ext4 bind mounts for `Android/data` and `Android/obb`, `kodi.log` exists in its own directory, Kodi opens, and the log had no `Rejected access` lines. Isolation test with Termux 0.118.3 (official GitHub debug build, SHA-256 verified against the release's sums; uid 10106), run inside the app's own process (groups 3003, 9997, 20106, 50106; no `ext_data_rw`): after `termux-setup-storage` and the standard media permission, Android created `Android/data/com.termux` (owner `u0_a106`, mode `drwxrws---`). Termux created, wrote, read back and deleted a file there; listing, reading and writing Kodi's directory all failed with `Permission denied`. `run-as` is not a valid isolation test, because it adds `ext_data_rw` and other shell groups. Key Mapper is out of scope. |
| Sustained H.264 | In Kodi 21.2, the tester watched a 77-minute 1920×1038 H.264 High@L4.0 MKV with AC-3 5.1 audio and reported it plays well. Kodi's log shows `CDVDVideoCodecAndroidMediaCodec::Open Using codec: c2.rk.avc.decoder` at 14:16 and again at 14:22, probably after a seek; the resource manager recorded `hw-video-codec` for Kodi's UID. That gives about 22 minutes of hardware decoding, with no fatal signals and no `system_server` or `mediaserver32` crash. At 14:38 Kodi logged a buffer timeout and 10 `ReleaseOutputBuffer` errors, consistent with stopping playback. |
| Other crashes | At 13:30, about 20 minutes before playback, `com.google.android.gms.persistent` and `com.google.android.gms` each threw a `NullPointerException` (`String.split` on null). Play Store sign-in still works. Cause not investigated. |

## Previous image: GSF-first GApps without remote keymap

| Scope | Result |
| --- | --- |
| Flash and clean boot | Only `super` was flashed. Stock Recovery formatted `/data`, `/cache`, and `/metadata` and reported completion. UART confirmed `sys.boot_completed=1`; a compatibility dialog was focused at first check. LT boot and stock recovery were not flashed. |
| Offline inventory | GSF-first MindTheGapps ATV minimal; no bundled F-Droid, VLC, or device-specific keymap. |
| Input | The USB keyboard and dongle interfaces that load key layouts used `Generic.kl`, with no device-specific override active. The tester confirmed keyboard Enter works; Escape did not respond on the screen tested, where its expected behavior is unknown. Dongle OK was not separately reported. Leave input unchanged for now. |
| Front panel | Service running after boot. The tester confirmed the clock and both LAN and Wi-Fi indicators work on this image with the original helper. Precise rollover and link-update timing, preference changes, and suspend/resume were not measured. |
| GApps and voice search | Setup completion, GSF provider ownership, Play services persistence, Google sign-in, Play Store installation and remote voice search have not been rechecked on this image. |

## Front-panel helper verification

The helper in `front-panel/` now keeps the JNI class and method names, the pinned stock `libled.so` and `x88-front-panel.rc` unchanged, but moves time zone and 12/24-hour reads to one background worker (startup, then about once a minute). The display loop polls Wi-Fi and LAN link state every 5 s, writes an icon only when it changes, and re-sends enable, colon, digits and both icons at startup, every minute boundary and after a detected resume or wall-clock jump. See [build](BUILD.md#front-panel-service).

| Scope | Result |
| --- | --- |
| Host tests | PASS: 14 checks for explicit and `null` 12/24 modes, locale fallback, independent last-good values on failures, time-zone fallback, wall-time digit formatting, carrier cadence, minute-boundary and resume redraws, icon writes, query timeout/stderr handling, and non-overlapping worker refreshes. Run with `bash front-panel/run-tests.sh`; output stays under the ignored `out/`. |
| Offline D8 build | PASS: `front-panel/build.sh` with `out/black-stock/super.raw.img` and `out/tools/r8-8.9.35.jar` produced the jar (all generated classes included in `classes.dex`) and the pinned library (`b51a9f…`). The current repack was also checked for the rewritten helper jar. |
| Device | Boot and service startup confirmed. The tester confirmed the clock and both indicators on `1079e5a6…3816`, and the clock kept correct time through display sleep on `abfc0867…b21d`. |

**Not yet measured:** clock digits advance within about 1 s of the minute boundary; Wi-Fi/LAN icon changes appear within about 5 s while awake; a 12/24 or time-zone change appears within about 1 min (or immediately after resume); a hung or missing preference query does not kill or stall the clock; and a same-minute resume redraws even when the digits are unchanged.

## Previous merged-system builds

- **GSF-first GApps with the bundled keymap:** Booted after a factory reset. GSF owned `com.google.android.gsf.gservices`, persistent Play services ran without matching crashes, and the tester confirmed Google sign-in, a Play Store install, and remote-mic voice search. The capture route was not identified.
- **Merged no-GApps:** Booted in 41.5 s with no separate `product` or `system_ext` mapper devices and with both active symlinks intact. The saved images are listed in [rollback](FLASHING.md#rollback); compatibility with current userdata is untested.

## Earlier source-fixed image: `source-fixed-remote-apps-v2`

The [flashed image](BUILD.md#patched-source-build-dec-12) includes both source patches. Only `super` was written; LT `boot`, setup and user data were retained. This was not a clean-install test.

| Scope | Result |
| --- | --- |
| Boot | Loader write reached 100%. UART recorded `sys.boot_completed=1` at 60.2 s. Network ADB reconnected at the new DHCP address. |
| Bluetooth | ON, zero crashes in `bluetooth_manager`; the tester confirmed it works. The warning was not captured at runtime. No separate scan, pairing or audio test recorded. See [Bluetooth](BLUETOOTH.md). |
| Packages (offline) | Repack inventory: 87 unique package IDs, including Catapult, TV Provision, LineageOS Setup Wizard, F-Droid and VLC. No GApps detected. |
| USB remote | The tester confirmed the remote works. The bundled keymap is present, but the live data override was not removed, so the bundled layout alone has not been tested. |
| HP 435 mouse (`03f0:134c`) | Left-click and scrolling work. Right and middle presses and releases arrive as `BTN_RIGHT` and `BTN_MIDDLE`, not Back/Home. No remap applied. |
| Key Mapper 4.7.2-foss | Repeated crashes opening its `starter` file for writing (`ENOENT`). Accessibility service enabled but crashed. Out of scope; not pursued. |

**Still open:** repeat VLC playback with the source AVC fix; test Bluetooth audio, suspend/wake and front-panel display. HDMI-CEC is untested, not failed: the monitor setup lacks a confirmed CEC peer.

## Earlier LineageOS builds

These results predate the source-fixed flash. Setup was tested after a wipe; the app tests used `avc-fixed-remote-apps-v2` with the binary AVC fix. See the [archive](archive/ODS.md) for the ODS trial.

| Scope | Status |
| --- | --- |
| Clean boot and setup | After a stock Recovery wipe (`/data`, `/cache`, `/metadata` formatted), boot completed by 107 s and opened TV Settings' accessory pairing. Back (sent over UART) returned to the LineageOS welcome screen, and the tester finished setup. `device_provisioned=1`, `user_setup_complete=1`, Catapult focused. Whether pairing would have timed out by itself is unknown. |
| Reboot persistence | After a user-initiated reboot: boot completed, setup state kept, Catapult focused, Wi-Fi back on 5 GHz with `LT`. |
| HDMI | The tester confirmed the monitor picture works. Decoding a 4K file does not establish 4K HDMI output. |
| Packages | 85 unique package IDs; Catapult, LineageOS Setup Wizard and TV Provision present; no Play Store, Play services or other GApps. |
| AVC/H.264 | Upstream Android bug: AVC High 10 Level 6.2 overflows `int32_t` (800,000 × 3,000) and aborts before vendor limits apply. The binary patch was used for these tests. The hardware decoder `c2.rk.avc.decoder` advertises up to High 10 Level 6.2 (the overflow trigger), and media services ran without crashes. With local `ffmpeg` test clips (`out/h264-test/`), `stagefright -t` extracted a correct 3840×2160 High L5.1 frame through `c2.rk.avc.decoder` (the software decoder is limited to 1080p) and a correct 1080p High frame. The High 10 frame failed in the thumbnail byte-buffer path (`format must have stride for byte buffer mode`), which says nothing about surface playback. `stagefright`'s full decode loop reports 0 frames even with the software decoder, so it is not usable here. On-screen playback was later confirmed with VLC; see VLC playback. |
| Wi-Fi and LT | The LT boot image differs from Black stock only in `androidboot.wificountrycode=CN` → `LT`. Framework and driver both report `LT`, with a live connection at 5520 MHz (DFS channel 104) that reconnects after reboot. Non-DFS channel 36 was later confirmed on the current image. |
| Remote dongle `a604:0715` | OK sends Linux `KEY_ENTER` (28), which Android maps to Enter. A device keylayout mapping it to `DPAD_CENTER` is installed live as a data-partition override (`/data/system/devices/keylayout/Vendor_a604_Product_0715.kl`). After replugging, three of the dongle's four interfaces loaded it, and the tester confirmed OK activates the focused item. Arrows and Back not retested. A factory reset removes the override; repacks include the same layout by default. |
| Preinstalled apps | After the binary-fix v2 flash, Package Manager listed `org.fdroid.fdroid` 2.0.3 and `org.videolan.vlc` 3.7.2 from `/system/product/app`. VLC uses `primaryCpuAbi=arm64-v8a` and the pre-extracted `/system/product/app/VLC/lib`, and libvlc initialised. F-Droid's two tiles correspond to its TV activity and phone launcher alias, not duplicate installs. |
| VLC playback | After VLC's first-run setup, the tester confirmed the 1080p, 1080p High 10 and 4K test clips from `/sdcard/Movies` play. With Hardware acceleration on Automatic, during 4K playback the media resource manager recorded a `hw-video-codec` resource for VLC's process and the Rockchip decoder service (`C2RKMpiDec`) logged the stream ending, so 4K H.264 plays through the hardware decoder. Before the first-run setup, VLC showed no hardware decoder use. Which decoder the High 10 clip used was not checked. |
| VLC audio | The tester heard local FLAC playback. At one point VLC reported STOPPED while Android showed its audio track active. Play/Pause events reached VLC. Later both reported paused, but the on-screen icon still did not update. Cause unresolved. |
| PipePipe 5.6.2 | ExoPlayer logged repeated HTTP 403 responses while loading a stream. No app crash observed; this does not establish a decoder fault. |
| Bluetooth | OFF after six native aborts on the malformed SeekWave reply. Fixed in the later source-patched build. |
| All Files Access | On the ODS trial, toggling All Files Access in TV Settings made `system_server` restart (`Main thread not allowed to quit`, after ActivityManager logged `Exiting empty application process` for its own PID). The LineageOS 22.2 source matches that sequence, so it may affect this image too. Not retested here; avoid that toggle until it is. |
| Debug access | UART works as a non-root shell. The USB ADB gadget fails to bind. Network ADB works, and with Rooted debugging `adb root` gives uid 0. |
