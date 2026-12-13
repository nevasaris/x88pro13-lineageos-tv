#!/usr/bin/env bash
# Build the helper and extract its pinned JNI library from local Black stock firmware.
set -euo pipefail
umask 077
src=$(cd -- "$(dirname -- "$0")" && pwd)
stock=$(realpath -e -- "$1")
r8=$(realpath -e -- "$2")
r8_sha256=$(awk '$2 == "r8-8.9.35.jar" { print $1 }' "$src/../inputs.sha256")
[[ $r8_sha256 =~ ^[0-9a-f]{64}$ ]]
printf '%s  %s\n' "$r8_sha256" "$r8" | sha256sum -c --quiet -
mkdir -- "$3"
cd -- "$3"
mkdir classes
lpunpack --slot=0 -p system "$stock" . >stock-system.extract.log 2>&1
debugfs -R 'dump /system/lib64/libled.so libx88_front_panel.so' system.img >libled.extract.log 2>&1
printf '%s  %s\n' b51a9f032d8f29ef680350935c7c4d1c2c77afd3d1cbd30b72a38ca558583369 libx88_front_panel.so | sha256sum -c --quiet -
rm -- system.img
javac --release 8 -d classes "$src"/*.java
# D8 needs every generated class, including nested ones such as
# ClockPreferences$Snapshot and DisplayScheduler$Plan.
mapfile -t class_files < <(find classes -type f -name '*.class' | LC_ALL=C sort)
[[ ${#class_files[@]} -gt 0 ]]
java -cp "$r8" com.android.tools.r8.D8 --min-api 26 --output x88-front-panel.jar "${class_files[@]}"
