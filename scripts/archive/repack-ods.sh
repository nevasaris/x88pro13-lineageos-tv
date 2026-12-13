#!/usr/bin/env bash
# Archived: repacks of the ODS trial image. See docs/archive/ODS.md.
set -euo pipefail
umask 077
if [[ $# != 3 ]]; then
  echo "Usage: $0 avc|no-wizard INPUT.raw.img NEW_OUTPUT_DIR" >&2
  exit 2
fi
repo=$(cd -- "$(dirname -- "$0")/../.." && pwd)
case "$1" in
  avc) base=ods-super.raw.img; name=ods-avc-fixed-super.raw.img ;;
  no-wizard) base=ods-avc-fixed-super.raw.img; name=ods-no-wizard-super.raw.img ;;
  *) echo 'Unknown variant' >&2; exit 2 ;;
esac
variant=$1
source_img=$(realpath -e -- "$2")
for cmd in debugfs e2fsck lpmake lpunpack simg2img sha256sum python3; do command -v "$cmd" >/dev/null; done
hash=$(awk -v name="$base" '$2 == name {print $1}' "$repo/archive.sha256")
[[ "$hash" =~ ^[0-9a-f]{64}$ ]]
printf '%s  %s\n' "$hash" "$source_img" | sha256sum -c -
mkdir -p -- "$(dirname -- "$3")"
mkdir -- "$3"
cd -- "$3"
mkdir -p work/{base,verify}
cd work
parts=(system system_ext product vendor vendor_dlkm odm odm_dlkm system_dlkm)
lpunpack --slot=0 "$source_img" base >extract.log 2>&1
cp --sparse=always base/system.img system.img
changed=(system)
if [[ "$variant" == avc ]]; then
  for pair in lib:32 lib64:64; do
    p=/system/${pair%:*}/libmedia_codeclist_capabilities.so
    a=${pair#*:}
    debugfs -R "dump $p input$a.so" system.img >>avc.log 2>&1
  done
  python3 "$repo/patches/avc-overflow.py"
  printf 'u:object_r:system_lib_file:s0\0' > label
  for pair in lib:32 lib64:64; do
    p=/system/${pair%:*}/libmedia_codeclist_capabilities.so
    a=${pair#*:}
    printf 'rm %s\nwrite fixed%s.so %s\nea_set -f label %s security.selinux\n' "$p" "$a" "$p" "$p" > avc.commands
    debugfs -w -f avc.commands system.img >>avc.log 2>&1
    debugfs -R "dump $p verify$a.so" system.img >>avc.log 2>&1
    cmp "verify$a.so" "fixed$a.so"
    debugfs -R "ea_list $p" system.img > label.log 2>&1
    grep -q 'system_lib_file' label.log
  done
else
  cp --sparse=always base/product.img product.img
  changed+=(product)
  for pair in system:/system/product product:; do
    part=${pair%%:*}; prefix=${pair#*:}
    folder="$prefix/priv-app/SetupWraithPrebuilt"; apk="$folder/SetupWraithPrebuilt.apk"
    debugfs -R "dump $apk $part-wizard.apk" "$part.img" 2>"$part.dump.log"
    printf '9a86c6c7f2a1d46c343028bb66ba2dcb3c93cd82c3dfd6da7793817d988b5457  %s-wizard.apk\n' "$part" | sha256sum -c -
    printf 'rm %s\nrmdir %s\n' "$apk" "$folder" >"$part.commands"
    debugfs -w -f "$part.commands" "$part.img" >"$part.debugfs.log" 2>&1
    debugfs -R "stat $folder" "$part.img" >"$part.stat.log" 2>&1
    grep -q 'File not found' "$part.stat.log"
    for app in TvProvision TVLauncher; do
      p="$prefix/priv-app/$app/$app.apk"
      debugfs -R "dump $p $part-$app-before.apk" "base/$part.img" >>"$part.dump.log" 2>&1
      debugfs -R "dump $p $part-$app-after.apk" "$part.img" >>"$part.dump.log" 2>&1
      cmp "$part-$app-before.apk" "$part-$app-after.apk"
    done
  done
fi
for part in "${changed[@]}"; do e2fsck -fn "$part.img" >"$part.fsck.log" 2>&1; done
g=rockchip_dynamic_partitions; args=(); images=()
for p in "${parts[@]}"; do
  f="base/$p.img"; [[ ! -f "$p.img" ]] || f="$p.img"
  images+=("$f")
  args+=(--partition "$p:readonly:$(stat -c %s "$f"):$g" --image "$p=$f")
done
sha256sum -- "${images[@]}" > ../partitions.sha256
lpmake --device super:4294967296:1048576:0 --metadata-size 65536 --metadata-slots 2 --group "$g:4290772992" --sparse "${args[@]}" --output super.sparse.img >lpmake.log 2>&1
simg2img super.sparse.img super.raw.img
[[ "$(stat -c %s super.raw.img)" == 4294967296 ]]
for slot in 0 1; do
  lpunpack --slot="$slot" super.raw.img verify >"slot$slot.log" 2>&1
  for i in "${!parts[@]}"; do cmp "${images[i]}" "verify/${parts[i]}.img"; done
done
mv -- super.raw.img "../$name"
(cd .. && sha256sum -- "$name" | tee SHA256SUMS)
