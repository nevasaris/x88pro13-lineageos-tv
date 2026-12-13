#!/usr/bin/env bash
# Compile and run the front-panel host tests.
#
# These need only a JDK: no device, no stock libled.so and no D8 jar. They
# cover preference fallback, link/redraw scheduling and the query runner.
set -euo pipefail
umask 077
src=$(cd -- "$(dirname -- "$0")" && pwd)
repo=$(cd -- "$src/.." && pwd)
mkdir -p -- "$repo/out"
work=$(mktemp -d -- "$repo/out/front-panel-host-tests.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
javac --release 8 -d "$work/classes" "$src"/*.java "$src"/tests/*.java
java -cp "$work/classes" com.example.led.FrontPanelTests
