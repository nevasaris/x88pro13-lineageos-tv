#!/usr/bin/env bash
# Offline experiment: add the pinned Android TV minimal payload to a merged-system super.
set -euo pipefail
umask 077
gsf_first=false
google_setup=true
while [[ ${1:-} == --* ]]; do
  case "$1" in
    --gsf-first) gsf_first=true ;;
    # SetupWraith ships only 32-bit code: Android 15 warns, then the wizard fails on this box.
    # Without it, LineageOS Setup Wizard runs; sign in to Google from Settings afterwards.
    --no-google-setup) google_setup=false ;;
    *) echo "Unknown option $1" >&2; exit 2 ;;
  esac
  shift
done
if [[ $# != 5 || ! $2 =~ ^[0-9a-f]{64}$ ]]; then
  echo "Usage: $0 [--gsf-first] [--no-google-setup] MERGED_RAW_SUPER SHA256 MINDTHEGAPPS_ZIP AAPT2 NEW_OUTPUT_DIR" >&2
  exit 2
fi
input=$(realpath -e -- "$1")
zip=$(realpath -e -- "$3")
aapt2=$(realpath -e -- "$4")
[[ $(stat -c %s -- "$input") == 4294967296 ]]
printf '%s  %s\n' "$2" "$input" \
  b7d6bcac233fa40bca0144b8d790b720baf65c8b37d85cff875a54d3aed233d6 "$zip" | sha256sum -c -
mkdir -- "$5"
cd -- "$5"
mkdir -p work/{source,verify,mnt,payload}
cd work

mounted=false
cleanup() { if $mounted; then sudo -n umount -- mnt; fi; }
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

parts=(system vendor vendor_dlkm odm odm_dlkm system_dlkm)
lpunpack --slot=0 "$input" source >extract.log 2>&1
[[ $(find source -maxdepth 1 -type f -name '*.img' | wc -l) == "${#parts[@]}" ]]
[[ ! -e source/product.img && ! -e source/system_ext.img ]]
for p in "${parts[@]}"; do [[ -s "source/$p.img" ]]; done

# Stage only installer payload files. Never execute the ZIP's recovery script or toybox.
python3 -I - "$zip" "$gsf_first" "$google_setup" <<'PY'
import re
import shutil
import stat
import sys
import zipfile
from pathlib import Path

with zipfile.ZipFile(sys.argv[1]) as archive:
    assert archive.read('build.prop').splitlines()[:2] == [b'arch=arm64', b'version=35']
    paths = []
    skipped = []
    wraith = 'system/product/priv-app/SetupWraithPrebuilt/SetupWraithPrebuilt.apk'
    for entry in archive.infolist():
        path = entry.filename
        if not path.startswith(('system/system/', 'system/system_ext/', 'system/product/')):
            continue
        if sys.argv[3] == 'false' and path == wraith:
            skipped.append(path)
            continue
        assert all(re.fullmatch(r'[A-Za-z0-9_.-]+', part) and part not in {'.', '..'}
                   for part in path.split('/')), path
        assert stat.S_IFMT(entry.external_attr >> 16) in (0, stat.S_IFREG), path
        dest = Path('payload') / path
        dest.parent.mkdir(parents=True, exist_ok=True)
        with archive.open(entry) as src, dest.open('xb') as dst:
            shutil.copyfileobj(src, dst)
        paths.append(path)
    assert paths
    assert skipped == ([wraith] if sys.argv[3] == 'false' else []), skipped
    if sys.argv[2] == 'true':
        # Package Manager scans system before product and keeps the first provider for an authority.
        # Move GSF and its own allowlist to system, retaining the original signed APK bytes.
        old = 'system/system_ext/priv-app/GoogleServicesFramework/GoogleServicesFramework.apk'
        new = 'system/system/priv-app/GoogleServicesFramework/GoogleServicesFramework.apk'
        dest = Path('payload') / new
        dest.parent.mkdir(parents=True, exist_ok=True)
        (Path('payload') / old).rename(dest)
        (Path('payload') / old).parent.rmdir()
        paths[paths.index(old)] = new

        allowlist = Path('payload/system/system_ext/etc/permissions/privapp-permissions-google-system_ext.xml')
        xml = allowlist.read_text(encoding='utf-8')
        pattern = r'(?ms)^    <privapp-permissions package="com\.google\.android\.gsf">.*?^    </privapp-permissions>\n'
        matches = list(re.finditer(pattern, xml))
        assert len(matches) == 1, 'Expected exactly one GSF allowlist'
        allowlist.write_text(re.sub(pattern, '', xml), encoding='utf-8')
        name = 'system/system/etc/permissions/privapp-permissions-x88-gsf.xml'
        (Path('payload') / name).write_text(
            '<?xml version="1.0" encoding="utf-8"?>\n<permissions>\n' + matches[0][0] + '</permissions>\n',
            encoding='utf-8')
        paths.append(name)

    paths = [path.removeprefix('system/system/') if path.startswith('system/system/')
             else path.removeprefix('system/') for path in paths]
    dest = Path('payload/system/system/addon.d/30-gapps.sh')
    dest.parent.mkdir(parents=True, exist_ok=True)
    dest.write_bytes(archive.read('system/addon.d/addond_head') +
                     ''.join(path + '\n' for path in sorted(paths)).encode('ascii') +
                     archive.read('system/addon.d/addond_tail'))
PY
# Normalize the installer payload's system/system path onto the mounted image's /system.
for subdir in payload/system/system/*; do
  [[ ! -e payload/system/${subdir##*/} ]]
  mv -- "$subdir" payload/system/
done
rmdir -- payload/system/system

cp --sparse=always -- source/system.img system.img
e2fsck -fn system.img >system-before.fsck.log 2>&1
# The copied filesystem may not have a recent recorded check (e.g. without bundled apps).
# Refresh it before resizing; exit 1 means e2fsck corrected errors on this copy.
fsck_status=0
e2fsck -fp system.img >>system-before.fsck.log 2>&1 || fsck_status=$?
(( fsck_status <= 1 ))
truncate -s +640M system.img
resize2fs system.img >system-grow.log 2>&1
sudo -n mount -t ext4 -o loop,nodev,nosuid,noexec -- system.img mnt
mounted=true
[[ $(readlink -- mnt/product) == /system/product ]]
[[ $(readlink -- mnt/system_ext) == /system/system_ext ]]
for p in product system_ext; do grep -Fxq "/$p" mnt/system/system_ext/etc/init/config/skip_mount.cfg; done
label=$(sudo -n getfattr --only-values -n security.selinux -- mnt/system/product/app | od -An -v -tx1 | tr -d '[:space:]')
[[ $label == 753a6f626a6563745f723a73797374656d5f66696c653a733000 ]]
while IFS= read -r -d '' directory; do
  target=mnt/system/${directory#payload/system/}
  [[ ! -L "$target" ]]
  if [[ ! -d "$target" ]]; then
    sudo -n install -d -m 755 -o 0 -g 0 -- "$target"
    sudo -n setfattr -n security.selinux -v "0x$label" -- "$target"
  fi
done < <(find payload/system -mindepth 1 -type d -print0 | sort -z)
while IFS= read -r -d '' file; do
  target=mnt/system/${file#payload/system/}
  [[ ! -e "$target" && ! -L "$target" ]] || { echo "Payload collision: $target" >&2; exit 1; }
  mode=644; if [[ $file == *.sh ]]; then mode=755; fi
  sudo -n install -m "$mode" -o 0 -g 0 -- "$file" "$target"
  sudo -n setfattr -n security.selinux -v "0x$label" -- "$target"
  cmp -- "$file" "$target"
  cmp <(sudo -n getfattr --only-values -n security.selinux -- "$target") \
    <(sudo -n getfattr --only-values -n security.selinux -- mnt/system/product/app)
done < <(find payload/system -type f -print0 | sort -z)

sudo -n find mnt/system -type f -name '*.apk' -print0 | sort -z >apks.list
while IFS= read -r -d '' apk; do
  package=$("$aapt2" dump packagename "$apk" 2>>aapt2.log)
  [[ $package =~ ^[A-Za-z0-9_]+(\.[A-Za-z0-9_]+)*$ ]]
  printf '%s\t%s\n' "$package" "${apk#mnt}"
done <apks.list >../packages.tsv
expected_packages=(com.android.vending com.google.android.gms com.google.android.gsf
  org.lineageos.tv.launcher org.lineageos.setupwizard com.android.tv.provision)
if $google_setup; then expected_packages+=(com.google.android.tungsten.setupwraith); fi
for expected in "${expected_packages[@]}"; do
  awk -F '\t' -v pkg="$expected" '$1 == pkg {found++} END {exit found != 1}' ../packages.tsv
done
if ! $google_setup; then
  if awk -F '\t' '$1 == "com.google.android.tungsten.setupwraith" {found=1} END {exit !found}' ../packages.tsv; then
    echo 'SetupWraith still present' >&2; exit 1
  fi
  [[ ! -e mnt/system/product/priv-app/SetupWraithPrebuilt ]]
  if sudo -n grep -q SetupWraith mnt/system/addon.d/30-gapps.sh; then echo 'addon.d still lists SetupWraith' >&2; exit 1; fi
fi
grep -Fxq $'com.android.vending\t/system/product/priv-app/Tubesky/Tubesky.apk' ../packages.tsv
if $gsf_first; then
  grep -Fxq $'com.google.android.gsf\t/system/priv-app/GoogleServicesFramework/GoogleServicesFramework.apk' ../packages.tsv
fi
df -B1 --output=avail mnt | tail -1 >system-free-bytes
sudo -n umount -- mnt
mounted=false
e2fsck -fn system.img >system-after.fsck.log 2>&1

group=rockchip_dynamic_partitions
args=() images=()
for p in "${parts[@]}"; do
  image=source/$p.img
  if [[ $p == system ]]; then image=system.img; fi
  images+=("$image")
  args+=(--partition "$p:readonly:$(stat -c %s -- "$image"):$group" --image "$p=$image")
done
sha256sum -- "${images[@]}" >../partitions.sha256
lpmake --device super:4294967296:1048576:0 --metadata-size 65536 --metadata-slots 2 \
  --group "$group:4290772992" --sparse "${args[@]}" --output super.sparse.img >lpmake.log 2>&1
simg2img super.sparse.img super.raw.img
[[ $(stat -c %s -- super.raw.img) == 4294967296 ]]
for slot in 0 1; do
  lpdump --slot="$slot" super.raw.img >"slot$slot.layout"
  lpunpack --slot="$slot" super.raw.img verify >"slot$slot.log" 2>&1
  [[ $(find verify -maxdepth 1 -type f -name '*.img' | wc -l) == "${#parts[@]}" ]]
  for i in "${!parts[@]}"; do cmp -- "${images[i]}" "verify/${parts[i]}.img"; done
  rm -- verify/*.img
done
name=lineage-merged-system-gapps-minimal
if $gsf_first; then name+=-gsf-first; fi
if ! $google_setup; then name+=-no-google-setup; fi
name+=-test-rockchip-super.raw.img
mv -- super.raw.img "../$name"
(cd .. && sha256sum -- "$name" | tee SHA256SUMS)
