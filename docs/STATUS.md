# Current status

The reference image is the optional GApps variant built with the repack recipe in [build](BUILD.md#5-add-gapps-optional): LineageOS 22.2 TV from source with both patches, merged `system`, corrected audio policy, front-panel service, `a604:0715` remote key layout and the app storage property, plus MindTheGapps ATV minimal with `--gsf-first --no-google-setup`. F-Droid and VLC are not bundled. Reference `super` SHA-256: `abfc086745be12a5563113f1780add7cbd58bf37c6d78e61047f6ee16f0bb21d`. The box also runs a boot image identical to stock except for the Wi-Fi country (`CN` → `LT`); see [flashing](FLASHING.md#what-gets-written). Evidence for every item is in [test results](TESTS.md).

## Component status

Evidence is from the reference image unless the row names an earlier build; details are in [test results](TESTS.md).

| Component | State | Evidence or limitation |
| --- | --- | --- |
| Clean setup and reboot | 🟢 Working | Reference image: `super`-only flash and factory reset; LineageOS setup completed and reboot returned to Home. Google's 32-bit wizard is omitted. |
| Google sign-in and Play Store | 🟢 Working | Sign-in from Settings and account persistence after reboot confirmed. GApps variant only. |
| Play services | 🟡 Partial | One restart after unlock on tested boots with 23.48.16; sign-in and Store use continued. Retest after updates (#3). |
| App-specific storage | 🟢 Working | Fix confirmed active on the reference image after the wipe. Own-directory access and cross-app denial were tested on the earlier storage-fix build (`b1461870…dafe`). |
| USB remote and keyboard | 🟢 Working | Dongle OK selects; ordinary keyboard arrows and Enter work. Physical IR buttons untested. |
| Clock and network indicators | 🟢 Working | Rewritten helper visually confirmed; clock remained correct through display sleep. |
| Sleep and wake | 🟢 Working | Remote restored the picture. Display sleep only; the kernel does not suspend. |
| Ethernet | 🟢 Working | Ethernet preferred when connected; Wi-Fi reconnected after unplugging. Throughput unmeasured. |
| Wi-Fi | 🟢 Working | 5 GHz with region `LT` on DFS channel 104 (earlier build) and non-DFS channel 36 (reference image), reconnecting after reboot. 2.4 GHz and throughput unmeasured. |
| Bluetooth controller | 🟢 Working | No recurrence of the SeekWave startup abort in the recorded check. |
| Bluetooth audio | 🟡 Partial | A2DP worked with the temporary audio policy; listening and reconnect with the permanent policy remain open. |
| H.264 hardware decoding | 🟢 Working | Earlier source-fixed build (`1079e5a6…3816`): short 4K and 1080p High 10 clips, about 22 minutes of Kodi hardware decoding. |
| 4K HDMI output, HDR and CEC | ⚪ Untested | The tested monitor exposes 1080p; 4K decoding is not proof of 4K output. |
| Release configuration | 🟡 Partial | SELinux enforcing from boot works on the test image with the [boot image](BUILD.md#boot-image) from `make-boot.py`; the reference image above still runs permissive. Network ADB is unauthenticated when enabled (#2). |

## Known issues

- **Play services restarts once per boot** (GApps variant). Play services 23.48.16 claims the `com.google.android.gsf.gservices` provider authority on Android 15; `--gsf-first` gives it to GSF instead, so the Play services copy is registered without an authority and its process crashes once after unlock. No lasting effect was observed in the tested sign-in, Store and reboot flows. Without `--gsf-first`, Play services crash-loops and sign-in is unusable. Keep GSF-first as the tested configuration; this is a GApps-only watch item for newer Play services or MindTheGapps, tracked in #3.
- **Development security settings.** Network ADB is unauthenticated when enabled, and the reference image still runs SELinux permissive (enforcing works with the new boot image; see [tests](TESTS.md)). Not suitable as a daily-driver or release configuration; tracked in #2.
- **10-bit AV1 video is slow** (#7). Android's software decoder used to hand 10-bit frames to a GPU that can't draw them, which restarted the UI or gave sound with no picture. [`codec2-no-software-p010.patch`](../patches/codec2-no-software-p010.patch) keeps the software decoders on 8-bit output; with it, 10-bit AV1 plays in Kodi but lags, because the RK3528 has no AV1 hardware decoder. 10-bit HEVC uses the hardware decoder and is unaffected.
- **App storage relies on a workaround.** The stock 5.10.157 kernel advertises FUSE-BPF, but Android 15's program does not load; the image sets `ro.fuse.bpf.enabled=false` so Android uses bind mounts. Retest storage isolation after any kernel, vendor or Android update.
- **Trust's security alert switches can't be reached with the remote.** LineageOS's Trust screen (opened from its notification in the quick settings panel) uses its phone layout: the remote's down button stops at the *Security alerts* text, and the *SELinux status* and *Build signature* switches below it are only reachable by touch scrolling (for example `adb shell input swipe 960 900 960 300`). Both are on by default, so the alerts still show; they just can't be turned off with the remote. This is in LineageOS, not in this repository's changes. The build-signature alert itself is the public test keys warning, tracked in #10.
- **Google's TV setup wizard is omitted.** The MindTheGapps build ships a 32-bit-only wizard; Android 15 showed an ABI compatibility warning and setup then failed in testing. The LineageOS wizard is used instead and Google sign-in is done from Settings.

## Not yet verified

Bluetooth audio with the permanent audio policy (pause, reconnect, switching back to HDMI), the separate Rockchip BLE remote microphone path, 4K HDMI output, HDR, HDMI-CEC, VP9 and HEVC Main 10 playback, sustained 4K decoding, and long idle periods. Avoid the **All Files Access** settings screen until it is checked on this build; it restarted the framework on the earlier ODS image.
