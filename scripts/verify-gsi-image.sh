#!/usr/bin/env bash
# Offline, read-only acceptance checks for a rebuilt LineageOS TV GSI system.img.
# Usage: verify-gsi-image.sh [--expect-bt-fix] [--expect-avc-source-fix] SYSTEM.img
set -euo pipefail
umask 077
expect_bt=false
expect_avc=false
while [[ ${1:-} == --* ]]; do
  case "$1" in
    --expect-bt-fix) expect_bt=true ;;
    --expect-avc-source-fix) expect_avc=true ;;
    *) echo "Unknown option $1" >&2; exit 2 ;;
  esac
  shift
done
[[ $# == 1 ]] || { echo "Usage: $0 [--expect-bt-fix] [--expect-avc-source-fix] SYSTEM.img" >&2; exit 2; }
image=$(realpath -e -- "$1")
for cmd in debugfs e2fsck unzip sha256sum grep; do command -v "$cmd" >/dev/null; done

repo=$(cd -- "$(dirname -- "$0")/.." && pwd)
mkdir -p -- "$repo/out"
work=$(mktemp -d "$repo/out/verify-gsi.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
fail=0
check() { # description, command...
  local what=$1; shift
  if "$@" >/dev/null 2>&1; then printf 'PASS  %s\n' "$what"; else printf 'FAIL  %s\n' "$what"; fail=1; fi
}
dump() { debugfs -R "dump $1 $2" "$image" >/dev/null 2>&1 && [[ -s $2 ]]; }
# debugfs exits 0 even when a path is missing, so parse its stat output instead.
# Pass only for a nonempty regular file; any lookup or filesystem error fails closed.
regular_file() {
  local out size
  out=$(debugfs -R "stat $1" "$image" 2>&1) || return 1
  if grep -qiE 'not found|error|bad magic|corrupt|short read' <<<"$out"; then return 1; fi
  grep -qE '^Inode: [0-9]+ +Type: regular ' <<<"$out" || return 1
  size=$(grep -oE '(^|[[:space:]])Size: [0-9]+' <<<"$out" | head -1 | grep -oE '[0-9]+$') || return 1
  (( size > 0 ))
}

printf 'Image: %s\nSHA-256: %s\n' "$image" "$(sha256sum -- "$image" | cut -d' ' -f1)"
check 'ext filesystem is clean (e2fsck -fn)' e2fsck -fn "$image"

# Required native TV components, by path in the bundled trees.
for p in /system/system_ext/priv-app/Catapult/Catapult.apk \
         /system/system_ext/priv-app/LineageSetupWizard/LineageSetupWizard.apk \
         /system/product/priv-app/TvProvision/TvProvision.apk; do
  check "present: $p" regular_file "$p"
done
# Prior GApps indicators must be absent (the repack script does the full APK-ID inventory).
for p in /system/product/priv-app/Phonesky /system/product/priv-app/PrebuiltGmsCore \
         /system/product/priv-app/SetupWraithPrebuilt /system/product/priv-app/TVLauncher; do
  if debugfs -R "stat $p" "$image" 2>&1 | grep -q 'File not found'; then
    printf 'PASS  absent: %s\n' "$p"
  else
    printf 'FAIL  unexpected: %s\n' "$p"; fail=1
  fi
done

# AVC library state.
vulnerable_32=908b52cf0e57bd4b9e675f0fb1ad67c9b2acba3732fc51d52d7fead5c176b33c
vulnerable_64=cb13d843d07bf3f5732a310520dd73d5f27aa462a0da9d19cac8cef6b6d259d6
for pair in lib:$vulnerable_32 lib64:$vulnerable_64; do
  dir=${pair%%:*}; bad=${pair#*:}
  out="$work/avc-$dir.so"
  if dump "/system/$dir/libmedia_codeclist_capabilities.so" "$out"; then
    digest=$(sha256sum -- "$out" | cut -d' ' -f1)
    printf 'INFO  %s libmedia_codeclist_capabilities.so sha256 %s\n' "$dir" "$digest"
    if $expect_avc && [[ $digest == "$bad" ]]; then
      printf 'FAIL  %s AVC library is still the vulnerable baseline\n' "$dir"; fail=1
    elif $expect_avc; then
      printf 'PASS  %s AVC library differs from the vulnerable baseline\n' "$dir"
    fi
  else
    printf 'FAIL  cannot read %s AVC library\n' "$dir"; fail=1
  fi
done

# Bluetooth patch: payload of the btservices APEX is a plain ext image.
apex="$work/bt.apex"
if dump /system/apex/com.android.btservices.apex "$apex" &&
   unzip -o -q "$apex" apex_payload.img -d "$work" &&
   debugfs -R "dump /lib64/libbluetooth_jni.so $work/jni.so" "$work/apex_payload.img" >/dev/null 2>&1 &&
   [[ -s $work/jni.so ]]; then
  printf 'INFO  libbluetooth_jni.so sha256 %s\n' "$(sha256sum -- "$work/jni.so" | cut -d' ' -f1)"
  patched=false
  if grep -aqF 'SeekWave SV6160: codec capability unavailable (incomplete list)' "$work/jni.so"; then patched=true; fi
  if $expect_bt; then
    if $patched; then echo 'PASS  SeekWave Bluetooth patch string present'; else echo 'FAIL  SeekWave Bluetooth patch string missing'; fail=1; fi
    # The query itself must still exist: only the handler changed.
    if grep -aqF 'read_local_supported_codecs_v1_handler' "$work/jni.so"; then echo 'PASS  codec v1 handler still present'; else echo 'FAIL  codec v1 handler missing'; fail=1; fi
  else
    printf 'INFO  Bluetooth patch string present: %s\n' "$patched"
  fi
else
  echo 'FAIL  could not read libbluetooth_jni.so from the btservices APEX'; fail=1
fi

if (( fail )); then echo 'RESULT: FAILED'; exit 1; fi
echo 'RESULT: PASSED (offline checks only; not a boot test)'
