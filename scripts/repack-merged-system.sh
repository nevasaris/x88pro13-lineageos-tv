#!/usr/bin/env bash
# Offline layout test: drop duplicate product/system_ext from a verified GSI super.
set -euo pipefail
umask 077
if [[ $# != 3 || ! $2 =~ ^[0-9a-f]{64}$ ]]; then
  echo "Usage: $0 RAW_SUPER SHA256 NEW_OUTPUT_DIR" >&2
  exit 2
fi
input=$(realpath -e -- "$1")
[[ $(stat -c %s -- "$input") == 4294967296 ]]
printf '%s  %s\n' "$2" "$input" | sha256sum -c -
mkdir -- "$3"
cd -- "$3"
mkdir -p work/{source,verify}
cd work

# Use actual input extents, not a fresh filesystem build, to isolate the layout change.
parts=(system vendor vendor_dlkm odm odm_dlkm system_dlkm)
for p in "${parts[@]}"; do
  lpunpack --slot=0 -p "$p" "$input" source >>extract.log 2>&1
done
for p in product system_ext; do
  lpunpack --slot=0 -p "$p" "$input" verify >>extract.log 2>&1
  [[ -s "verify/$p.img" ]]
  rm -- "verify/$p.img"
  debugfs -R "stat /$p" source/system.img >"$p.link" 2>>debugfs.log
  grep -Fq "Fast link dest: \"/system/$p\"" "$p.link"
  debugfs -R "stat /system/$p" source/system.img >"$p.tree" 2>>debugfs.log
  grep -Eq '^Inode: [0-9]+ +Type: directory' "$p.tree"
done
debugfs -R 'dump /system/system_ext/etc/init/config/skip_mount.cfg skip_mount.cfg' \
  source/system.img >>debugfs.log 2>&1
for p in product system_ext; do grep -Fxq "/$p" skip_mount.cfg; done

group=rockchip_dynamic_partitions
args=()
for p in "${parts[@]}"; do
  image=source/$p.img
  args+=(--partition "$p:readonly:$(stat -c %s -- "$image"):$group" --image "$p=$image")
done
sha256sum -- source/*.img >../partitions.sha256
lpmake --device super:4294967296:1048576:0 --metadata-size 65536 --metadata-slots 2 \
  --group "$group:4290772992" --sparse "${args[@]}" --output super.sparse.img >lpmake.log 2>&1
simg2img super.sparse.img super.raw.img
[[ $(stat -c %s -- super.raw.img) == 4294967296 ]]
for slot in 0 1; do
  lpdump --slot="$slot" super.raw.img >"slot$slot.layout"
  lpunpack --slot="$slot" super.raw.img verify >"slot$slot.log" 2>&1
  [[ $(find verify -maxdepth 1 -type f -name '*.img' | wc -l) == "${#parts[@]}" ]]
  [[ ! -e verify/product.img && ! -e verify/system_ext.img ]]
  for p in "${parts[@]}"; do cmp -- "source/$p.img" "verify/$p.img"; done
  rm -- verify/*.img
done
name=lineage-merged-system-test-rockchip-super.raw.img
mv -- super.raw.img "../$name"
(cd .. && sha256sum -- "$name" | tee SHA256SUMS)
