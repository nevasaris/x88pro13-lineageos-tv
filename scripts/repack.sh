#!/usr/bin/env bash
# Repack a LineageOS TV GSI system.img into an X88 super with the Black hardware partitions.
# Offline only. sudo is used solely for local loop mounts and metadata-preserving copies.
set -euo pipefail
umask 077
avc_fix=false
source_fixes=false
audio_policy_fix=true
front_panel=true
log_rules=true      # keep SeekWave debug-log denials out of the audit log
hal_rules=true      # let Rockchip vendor services run under enforcing SELinux
remote_keymap=true   # Enter->DPAD_CENTER keylayout for USB remote dongle a604:0715
fuse_bpf_off=true
model_name=true     # show "X88 Pro 13" instead of "AOSP TV on ARM64" as the device model
system_sha256=23b5e4bcf52565dbfc33219c2f78f06f3e628819888548f0ccb3a125530fd328
while [[ ${1:-} == --* ]]; do
  case "$1" in
    --avc-fix) avc_fix=true ;;                # binary patch; only valid for the original baseline
    --source-fixes) source_fixes=true ;;      # require a rebuilt image with both source patches
    --no-audio-policy-fix) audio_policy_fix=false ;; # keep vendor byte-identical for historical repacks
    --no-front-panel) front_panel=false ;;          # no front-panel service or its SELinux policy
    --no-log-rules) log_rules=false ;;              # no SELinux rules for the vendor debug logs
    --no-hal-rules) hal_rules=false ;;              # no SELinux rules for the vendor services
    --no-remote-keymap) remote_keymap=false ;; # reproduce the earlier images without it
    --keep-fuse-bpf) fuse_bpf_off=false ;;    # reproduce images where apps lose Android/data access
    --no-model-name) model_name=false ;;      # keep the GSI's model name
    --system-sha256) shift; system_sha256=${1:?missing hash} ;;
    *) echo "Unknown option $1" >&2; exit 2 ;;
  esac
  shift
done
if [[ $# != 4 ]] || ! [[ $system_sha256 =~ ^[0-9a-f]{64}$ ]] || { $avc_fix && $source_fixes; }; then
  echo "Usage: $0 [--avc-fix | --source-fixes] [--no-audio-policy-fix] [--no-front-panel] [--no-log-rules] [--no-hal-rules] [--no-remote-keymap] [--keep-fuse-bpf] [--no-model-name] [--system-sha256 HASH] SYSTEM.img HARDWARE_SUPER.raw.img AAPT2 NEW_OUTPUT_DIR" >&2
  exit 2
fi
repo=$(cd -- "$(dirname -- "$0")/.." && pwd)
system=$(realpath -e -- "$1")
# Black 2025-03-06 stock super: five hardware partitions plus the pinned front-panel library.
# The stock super comes from scripts/rkfw-extract.py + simg2img (see docs/BUILD.md).
hardware_super=$(realpath -e -- "$2")
aapt2=$(realpath -e -- "$3")
for cmd in sudo mount umount rsync debugfs mke2fs e2fsck lpmake lpunpack lpdump simg2img; do
  command -v "$cmd" >/dev/null
done
if $avc_fix || $audio_policy_fix; then
  for cmd in getfattr python3; do command -v "$cmd" >/dev/null; done
fi
if $remote_keymap; then command -v getfattr >/dev/null; fi
if $front_panel; then
  for cmd in getfattr setfattr java javac; do command -v "$cmd" >/dev/null; done
  r8=$(realpath -e -- "${X88_R8_JAR:-$repo/out/tools/r8-8.9.35.jar}")
fi
sudo -n true
printf '%s  %s\n' "$system_sha256" "$system" | sha256sum -c -
if $source_fixes; then
  bash "$repo/scripts/verify-gsi-image.sh" --expect-bt-fix --expect-avc-source-fix "$system"
fi
mkdir -p -- "$(dirname -- "$4")"
mkdir -- "$4"
cd -- "$4"
mkdir -p work/{base,verify,mnt}
cd work

mounts=()
cleanup() {
  local rc=$? i
  trap - EXIT
  for ((i=${#mounts[@]}-1; i>=0; i--)); do
    sudo -n umount -- "${mounts[i]}" || rc=1
  done
  exit "$rc"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
mount_image() {
  local image=$1 target=$2 mode=$3
  mkdir -p -- "$target"
  sudo -n mount -t ext4 -o "loop,nodev,nosuid,noexec,$mode" -- "$image" "$target"
  mounts+=("$target")
}
close_image() {
  sudo -n umount -- "$1"
  unset 'mounts[${#mounts[@]}-1]'
}

parts=(system system_ext product vendor vendor_dlkm odm odm_dlkm system_dlkm)
for p in vendor vendor_dlkm odm odm_dlkm system_dlkm; do
  lpunpack --slot=0 -p "$p" "$hardware_super" base >>extract.log 2>&1
done
(cd base && sha256sum -c --quiet) <<'EOF'
0ad7378555ca42312810a06b9303a25d5cfdf1d96cd2fd6f32811689201b80d6  vendor.img
eefe552500f5655926547778e5365b08ad48cbc386f2742255460f5df1fb8c10  vendor_dlkm.img
d4cbc7e31d6adb702b6322f23f47e03d3ce2ff58f0e975e62aa16639cf0299e9  odm.img
99455e2bb11d2644eb6e159915b8958c571aec1faad9e548985c594b21fdb6bb  odm_dlkm.img
722c017c95d2fa5261066a498fa214fb412272c6136427783eb859a0a5f67510  system_dlkm.img
EOF
vendor_edit=false
if $audio_policy_fix || $front_panel || $log_rules || $hal_rules; then vendor_edit=true; fi
# Prints a file's owner, group, mode and SELinux label. Fails if any of them cannot be read, so a
# comparison never passes on two empty results.
file_metadata() {
  local mode label
  mode=$(sudo -n stat -c '%u:%g:%a' -- "$1") || return 1
  # --only-values prints the raw label (NUL-terminated); compare it as hex. pipefail is set.
  label=$(sudo -n getfattr --only-values -n security.selinux -- "$1" | od -An -v -tx1 | tr -d '[:space:]') || return 1
  [[ $mode =~ ^[0-9]+:[0-9]+:[0-7]+$ && $label =~ ^[0-9a-f]+$ ]] || return 1
  printf '%s %s\n' "$mode" "$label"
}
# Fails unless TARGET has the same owner, group, mode and SELinux label as REFERENCE.
same_metadata() {
  local reference target
  reference=$(file_metadata "$1") || { echo "Cannot read metadata of $1" >&2; return 1; }
  target=$(file_metadata "$2") || { echo "Cannot read metadata of $2" >&2; return 1; }
  [[ $reference == "$target" ]] || { echo "Metadata differs: $2 ($target, expected $reference)" >&2; return 1; }
}
if $vendor_edit; then
  # Keep the verified original for a filesystem comparison; edit only the output copy.
  cp --sparse=always -- base/vendor.img vendor.img
  mount_image base/vendor.img mnt/vendor-stock ro,noload
  mount_image vendor.img mnt/vendor rw
  # ext4 holds back 2% of blocks (at most 4096) from all writers. Stock vendor has only 116 free,
  # so appends would fail with ENOSPC; release the reserve for this temporary mount only.
  loop=$(findmnt -no SOURCE -- mnt/vendor)
  [[ $loop == /dev/loop* ]]
  printf '0\n' | sudo -n tee -- "/sys/fs/ext4/${loop##*/}/reserved_clusters" >/dev/null
  edited=()
fi
if $audio_policy_fix; then
  audio_xml=etc/audio_policy_configuration.xml
  target="mnt/vendor/$audio_xml"
  [[ -f "$target" && ! -L "$target" && $(stat -c %h -- "$target") == 1 ]]
  python3 -I "$repo/patches/black-audio-policy.py" "mnt/vendor-stock/$audio_xml" \
    mnt/vendor-stock/etc/blehid_audio_policy_configuration.xml audio-policy.fixed.xml
  # The XML still fits in its existing ext4 blocks. Don't truncate and reallocate them on full vendor.
  sudo -n dd if=audio-policy.fixed.xml of="$target" conv=notrunc status=none
  sudo -n touch -m -r "mnt/vendor-stock/$audio_xml" -- "$target"
  cmp -- audio-policy.fixed.xml "$target"
  same_metadata "mnt/vendor-stock/$audio_xml" "$target"
  edited+=("$audio_xml")
fi
if $front_panel || $log_rules || $hal_rules; then
  # SELinux additions from patches/sepolicy/, appended to the stock vendor policy. Init compiles
  # vendor_sepolicy.cil with the GSI policy at boot. The front panel and the vendor-service rules
  # also label a device node each.
  : >sepolicy.add
  if $front_panel; then cat -- "$repo/patches/sepolicy/front-panel.cil" >>sepolicy.add; fi
  if $log_rules; then cat -- "$repo/patches/sepolicy/vendor-logs.cil" >>sepolicy.add; fi
  if $hal_rules; then cat -- "$repo/patches/sepolicy/vendor-hals.cil" >>sepolicy.add; fi
  appends=("etc/selinux/vendor_sepolicy.cil:8040fc65346e29a6b8744a3e37c7d1a414e18e3aa14b50abe169413715020ae3:sepolicy.add")
  if $front_panel || $hal_rules; then
    printf '\n' >file_contexts.add
    if $front_panel; then printf '/dev/LED_HT1628                u:object_r:x88_led_device:s0\n' >>file_contexts.add; fi
    if $hal_rules; then printf '/dev/rk_cec                    u:object_r:x88_cec_device:s0\n' >>file_contexts.add; fi
    appends+=("etc/selinux/vendor_file_contexts:a01ed6ca25031b34e59e2338d47b95cb646f3a1e675aba4feb1471f72286b52b:file_contexts.add")
  fi
  for pair in "${appends[@]}"; do
    IFS=: read -r rel digest add <<<"$pair"
    target="mnt/vendor/$rel"
    [[ -f "$target" && ! -L "$target" && $(stat -c %h -- "$target") == 1 ]]
    printf '%s  %s\n' "$digest" "mnt/vendor-stock/$rel" | sha256sum -c --quiet -
    [[ $(tail -c 1 -- "mnt/vendor-stock/$rel" | od -An -tx1 | tr -d ' ') == 0a ]]
    sudo -n tee -a -- "$target" <"$add" >/dev/null
    sudo -n touch -m -r "mnt/vendor-stock/$rel" -- "$target"
    cmp -- <(cat -- "mnt/vendor-stock/$rel" "$add") "$target"
    same_metadata "mnt/vendor-stock/$rel" "$target"
    edited+=("$rel")
  done
fi
if $vendor_edit; then
  close_image mnt/vendor
  e2fsck -fn vendor.img >vendor.fsck.log 2>&1
  mount_image vendor.img mnt/vendor ro,noload
  excludes=()
  for rel in "${edited[@]}"; do excludes+=(--exclude="/$rel"); done
  sudo -n rsync -naHAXc --numeric-ids --delete --itemize-changes "${excludes[@]}" -- \
    mnt/vendor-stock/ mnt/vendor/ >vendor.rsync-verify.log
  [[ ! -s vendor.rsync-verify.log ]]
  close_image mnt/vendor
  close_image mnt/vendor-stock
fi
cp --sparse=always -- "$system" system.img
if $model_name; then
  # Android takes ro.product.model from the product partition first. Edit the GSI's own
  # product tree before it is copied, so both copies carry the same build.prop.
  mount_image system.img mnt/system rw
  prop=mnt/system/system/product/etc/build.prop
  [[ -f "$prop" && ! -L "$prop" && $(stat -c %h -- "$prop") == 1 ]]
  sudo -n cat -- "$prop" >product.build.prop.before
  [[ $(grep -c '^ro\.product\.product\.model=' product.build.prop.before) == 1 ]]
  sed 's/^ro\.product\.product\.model=.*$/ro.product.product.model=X88 Pro 13/' \
    product.build.prop.before >product.build.prop.after
  diff product.build.prop.before product.build.prop.after >product.build.prop.diff && {
    echo 'Model edit did not change product build.prop' >&2; exit 1; } || true
  [[ $(grep -c '^[<>]' product.build.prop.diff) == 2 ]]
  metadata=$(stat -c '%u:%g:%a' -- "$prop")
  sudo -n getfattr --only-values -n security.selinux -- "$prop" >product.build.prop.label.before
  sudo -n tee -- "$prop" <product.build.prop.after >/dev/null
  cmp -- product.build.prop.after <(sudo -n cat -- "$prop")
  [[ $(stat -c '%u:%g:%a' -- "$prop") == "$metadata" ]]
  cmp -- product.build.prop.label.before <(sudo -n getfattr --only-values -n security.selinux -- "$prop")
  close_image mnt/system
fi
# The read-only copy below must leave system.img unchanged (the model edit above is the only one).
system_copy_sha256=$(sha256sum -- system.img | cut -d' ' -f1)
mount_image system.img mnt/system ro,noload
for p in system_ext product; do
  # The Rockchip boot fstab explicitly mounts these partitions. Use only the GSI's own files.
  [[ $(readlink -- "mnt/system/$p") == "/system/$p" ]]
  source_tree="mnt/system/system/$p"
  [[ -d "$source_tree" && ! -L "$source_tree" && -f "$source_tree/etc/build.prop" ]] || {
    echo "Missing GSI $p tree or build properties" >&2
    exit 1
  }
  case "$p" in system_ext) size=805306368 ;; product) size=536870912 ;; esac
  truncate -s "$size" "$p.img"
  mke2fs -q -t ext4 -b 4096 -m 0 -L "$p" -O '^orphan_file,^metadata_csum_seed' \
    -E lazy_itable_init=0,lazy_journal_init=0 "$p.img" >"$p.mkfs.log" 2>&1
  mount_image "$p.img" "mnt/$p" rw
  sudo -n rsync -aHAXS --numeric-ids --delete -- "$source_tree/" "mnt/$p/"
  # Linux creates symlinks with mode 0777 and cannot chmod them via rsync.
  sudo -n find "$source_tree" -type l -print0 >"$p.links"
  while IFS= read -r -d '' link; do
    rel=${link#"$source_tree"/}
    mode=$(sudo -n stat -c %f -- "$link")
    [[ $mode == "$(sudo -n stat -c %f -- "mnt/$p/$rel")" ]] && continue
    [[ $rel =~ ^[A-Za-z0-9._/+@-]+$ ]] || exit 1
    printf 'set_inode_field /%s mode 0%o\n' "$rel" "$((16#$mode))"
  done <"$p.links" >"$p.link-modes"
  close_image "mnt/$p"
  if [[ -s "$p.link-modes" ]]; then
    debugfs -w -f "$p.link-modes" "$p.img" >"$p.link-modes.log" 2>&1
  fi
  mount_image "$p.img" "mnt/$p" ro,noload
  sudo -n rsync -naHAXc --numeric-ids --delete --itemize-changes -- \
    "$source_tree/" "mnt/$p/" >"$p.rsync-verify.log"
  [[ ! -s "$p.rsync-verify.log" ]]
  close_image "mnt/$p"
done
close_image mnt/system
[[ $(sha256sum -- system.img | cut -d' ' -f1) == "$system_copy_sha256" ]]
if ! $model_name; then cmp -- "$system" system.img; fi
if $front_panel; then
  bash "$repo/front-panel/build.sh" "$hardware_super" "$r8" front-panel
  mount_image system.img mnt/system rw
  for rel in lib64/libx88_front_panel.so framework/x88-front-panel.jar etc/init/x88-front-panel.rc; do
    target="mnt/system/system/$rel"
    [[ ! -e "$target" && ! -L "$target" ]]
    case "$rel" in
      lib64/*) ref=mnt/system/system/lib64/libstdc++.so; src=front-panel/${rel##*/} ;;
      framework/*) ref=mnt/system/system/framework/framework.jar; src=front-panel/${rel##*/} ;;
      etc/*) ref=mnt/system/system/etc/init; src="$repo/front-panel/${rel##*/}" ;;
    esac
    label=$(sudo -n getfattr --only-values -n security.selinux -e hex -- "$ref" | od -An -v -tx1 | tr -d '[:space:]')
    [[ -n "$label" ]]
    sudo -n install -m 644 -o 0 -g 0 -- "$src" "$target"
    sudo -n setfattr -n security.selinux -v "0x$label" -- "$target"
    cmp -- "$src" "$target"
  done
  close_image mnt/system
fi
if $avc_fix; then
  mount_image system.img mnt/system rw
  for pair in lib:32 lib64:64; do
    lib="mnt/system/system/${pair%:*}/libmedia_codeclist_capabilities.so"
    arch=${pair#*:}
    [[ -f "$lib" && ! -L "$lib" && $(stat -c %h -- "$lib") == 1 ]]
    cp --preserve=timestamps -- "$lib" "input$arch.so"
  done
  # The patcher checks both exact input hashes and instruction bytes before patching.
  python3 -I "$repo/patches/avc-overflow.py"
  for pair in lib:32 lib64:64; do
    lib="mnt/system/system/${pair%:*}/libmedia_codeclist_capabilities.so"
    arch=${pair#*:}
    metadata=$(stat -c '%u:%g:%a:%s' -- "$lib")
    [[ $(stat -c %s -- "fixed$arch.so") == "$(stat -c %s -- "$lib")" ]]
    sudo -n getfattr --only-values -n security.selinux -- "$lib" >"label$arch.before"
    sudo -n dd if="fixed$arch.so" of="$lib" conv=notrunc status=none
    sudo -n touch -m -r "input$arch.so" -- "$lib"
    cmp -- "fixed$arch.so" "$lib"
    [[ $(stat -c '%u:%g:%a:%s' -- "$lib") == "$metadata" ]]
    sudo -n getfattr --only-values -n security.selinux -- "$lib" >"label$arch.after"
    cmp -- "label$arch.before" "label$arch.after"
  done
  close_image mnt/system
  sha256sum -- input{32,64}.so fixed{32,64}.so >../avc-libraries.sha256
fi
if $remote_keymap; then
  # Device-specific layout for the USB dongle; Generic.kl stays unchanged for everything else.
  mount_image system.img mnt/system rw
  kdir=mnt/system/system/usr/keylayout
  generic=$kdir/Generic.kl
  target=$kdir/Vendor_a604_Product_0715.kl
  [[ -f "$generic" && ! -L "$generic" && ! -e "$target" && ! -L "$target" ]]
  [[ $(grep -c '^key 28    ENTER$' "$generic") == 1 ]]
  sed 's/^key 28    ENTER$/key 28    DPAD_CENTER/' "$generic" >remote.kl
  if cmp -s "$generic" remote.kl; then echo 'Keymap edit did not change Generic.kl' >&2; exit 1; fi
  sudo -n cp -a -- "$generic" "$target"
  sudo -n tee -- "$target" <remote.kl >/dev/null
  cmp -- remote.kl "$target"
  same_metadata "$generic" "$target"
  diff <(cat "$generic") remote.kl >remote-keymap.diff || true
  close_image mnt/system
fi
if $fuse_bpf_off; then
  # The stock 5.10.157 kernel reports fuse_bpf as supported, but Android 15 never loads the
  # fuseMedia program. vold then skips the Android/data and Android/obb bind mounts while
  # MediaProvider's FUSE rejects every app's own directory. Make vold use the bind mounts.
  mount_image system.img mnt/system rw
  prop=mnt/system/system/build.prop
  [[ -f "$prop" && ! -L "$prop" && $(stat -c %h -- "$prop") == 1 ]]
  # build.prop is root-only (0600) inside the image.
  sudo -n cat -- "$prop" >build.prop.before
  if grep -q '^ro\.fuse\.bpf\.' build.prop.before; then echo 'build.prop already sets ro.fuse.bpf.*' >&2; exit 1; fi
  [[ $(tail -c 1 -- build.prop.before | od -An -tx1 | tr -d ' ') == 0a ]]
  printf '\n# X88: the FUSE-BPF program does not load on the stock kernel; use bind mounts.\nro.fuse.bpf.enabled=false\n' >fuse-bpf.prop
  metadata=$(stat -c '%u:%g:%a' -- "$prop")
  sudo -n getfattr --only-values -n security.selinux -- "$prop" >build.prop.label.before
  sudo -n tee -a -- "$prop" <fuse-bpf.prop >/dev/null
  cmp -- <(cat build.prop.before fuse-bpf.prop) <(sudo -n cat -- "$prop")
  [[ $(stat -c '%u:%g:%a' -- "$prop") == "$metadata" ]]
  sudo -n getfattr --only-values -n security.selinux -- "$prop" >build.prop.label.after
  cmp -- build.prop.label.before build.prop.label.after
  close_image mnt/system
fi
for p in system system_ext product; do e2fsck -fn "$p.img" >"$p.fsck.log" 2>&1; done

group=rockchip_dynamic_partitions
args=() images=()
for p in "${parts[@]}"; do
  f="base/$p.img"
  case "$p" in
    system|system_ext|product) f="$p.img" ;;
    vendor) if $vendor_edit; then f=vendor.img; fi ;;
  esac
  images+=("$f")
  args+=(--partition "$p:readonly:$(stat -c %s -- "$f"):$group" --image "$p=$f")
done
sha256sum -- "${images[@]}" > ../partitions.sha256
lpmake --device super:4294967296:1048576:0 --metadata-size 65536 --metadata-slots 2 \
  --group "$group:4290772992" --sparse "${args[@]}" --output super.sparse.img >lpmake.log 2>&1
simg2img super.sparse.img super.raw.img
[[ $(stat -c %s -- super.raw.img) == 4294967296 ]]
for slot in 0 1; do
  lpdump --slot="$slot" super.raw.img >"slot$slot.layout"
  lpunpack --slot="$slot" super.raw.img verify >"slot$slot.log" 2>&1
  for i in "${!parts[@]}"; do cmp -- "${images[i]}" "verify/${parts[i]}.img"; done
  if [[ $slot == 0 ]]; then rm -- verify/*.img; fi
done

for p in "${parts[@]}"; do
  mount_image "verify/$p.img" "mnt/$p" ro,noload
  sudo -n find "mnt/$p" \( -iname '*.apk' -o -iname '*.apk.gz' \) -print0 | sort -z >"$p.apks"
  while IFS= read -r -d '' apk; do
    [[ -f "$apk" && ! -L "$apk" && $apk == *.apk ]]
    package=$("$aapt2" dump packagename "$apk")
    [[ $package =~ ^[A-Za-z0-9_]+(\.[A-Za-z0-9_]+)*$ ]]
    case "$package" in
      com.google.android.tungsten.setupwraith.lineageoverlay|com.google.android.tungsten.setupwraith.pairing.lineageoverlay)
        manifest=$("$aapt2" dump xmltree --file AndroidManifest.xml "$apk")
        grep -Eq 'targetPackage\([^)]*\)="com\.google\.android\.tungsten\.setupwraith"' <<<"$manifest"
        grep -Eq '^[[:space:]]*E: overlay\b' <<<"$manifest"
        if grep -Eq '^[[:space:]]*E: (activity|activity-alias|service|receiver|provider)\b' <<<"$manifest"; then
          echo "Expected a resource-only overlay: $apk" >&2
          exit 1
        fi
        ;;
    esac
    printf '%s\t%s\t%s\n' "$package" "$p" "${apk#mnt/$p}"
  done <"$p.apks"
  close_image "mnt/$p"
done >../packages.tsv
if $remote_keymap; then
  mount_image verify/system.img mnt/system ro,noload
  grep -Fxq 'key 28    DPAD_CENTER' mnt/system/system/usr/keylayout/Vendor_a604_Product_0715.kl
  close_image mnt/system
fi
if $model_name; then
  mount_image verify/system.img mnt/system ro,noload
  cmp -- product.build.prop.after <(sudo -n cat -- mnt/system/system/product/etc/build.prop)
  close_image mnt/system
  mount_image verify/product.img mnt/product ro,noload
  cmp -- product.build.prop.after <(sudo -n cat -- mnt/product/etc/build.prop)
  close_image mnt/product
fi
if $fuse_bpf_off; then
  mount_image verify/system.img mnt/system ro,noload
  sudo -n cat -- mnt/system/system/build.prop >build.prop.packed
  [[ $(grep -c '^ro\.fuse\.bpf\.' build.prop.packed) == 1 ]]
  grep -Fxq 'ro.fuse.bpf.enabled=false' build.prop.packed
  close_image mnt/system
fi
for expected in $'org.lineageos.tv.launcher\tsystem_ext\t' \
    $'org.lineageos.setupwizard\tsystem_ext\t' $'com.android.tv.provision\tproduct\t'; do
  grep -Fq -- "$expected" ../packages.tsv
done
# The two stock Lineage resource overlays target the absent Google wizard; they are not GApps.
awk '$1 == "com.android.vending" || ($1 ~ /^com\.google\./ &&
     $1 != "com.google.android.tungsten.setupwraith.lineageoverlay" &&
     $1 != "com.google.android.tungsten.setupwraith.pairing.lineageoverlay")' ../packages.tsv >google-packages.tsv
if [[ -s google-packages.tsv ]]; then
  echo 'Google packages found; review work/google-packages.tsv. Image not published.' >&2
  exit 1
fi
name=lineage
if $avc_fix; then name+=-avc-fixed; fi
if $source_fixes; then name+=-source-fixed; fi
if $audio_policy_fix; then name+=-audio-fixed; fi
if $front_panel; then name+=-panel; fi
if $log_rules; then name+=-logs; fi
if $hal_rules; then name+=-hals; fi
if $remote_keymap; then name+=-remote; fi
if $fuse_bpf_off; then name+=-storage; fi
if $model_name; then name+=-model; fi
name+=-rockchip-super.raw.img
mv -- super.raw.img "../$name"
(cd .. && sha256sum -- "$name" | tee SHA256SUMS)
