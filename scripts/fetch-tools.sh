#!/usr/bin/env bash
# Download the two build tools the repack needs into out/tools/, checked against pinned SHA-256:
#   aapt2          from Google's Android SDK Build Tools 35.0.0 for Linux (aapt2 2.19-11948202)
#   r8-8.9.35.jar  from Google Maven (used to build the front-panel service)
# Files that are already present with the right hash are kept; wrong ones are never overwritten.
set -euo pipefail
umask 022
repo=$(cd -- "$(dirname -- "$0")/.." && pwd)
tools="$repo/out/tools"
for cmd in curl unzip sha256sum; do command -v "$cmd" >/dev/null; done
mkdir -p -- "$tools"
work=$(mktemp -d -- "$repo/out/fetch-tools.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT

# Google's repository index (repository2-3.xml) lists this zip with SHA-1
# 2cfaa0bbb2336e9ec18ed3ecea84fa2e2af607bc; the SHA-256 below is of the same file.
bt_url=https://dl.google.com/android/repository/build-tools_r35_linux.zip
bt_sha256=bd3a4966912eb8b30ed0d00b0cda6b6543b949d5ffe00bea54c04c81e1561d88
aapt2_sha256=d1096e11aba9c974644369ee3c50d239acac3f3428ffa928e5b9c14dfb7a57de
r8_url=https://dl.google.com/dl/android/maven2/com/android/tools/r8/8.9.35/r8-8.9.35.jar
r8_sha256=$(awk '$2 == "r8-8.9.35.jar" { print $1 }' "$repo/inputs.sha256")
[[ $r8_sha256 =~ ^[0-9a-f]{64}$ ]]

# Prints ok, missing or wrong for an installed file.
state() {
  if [[ ! -e $1 && ! -L $1 ]]; then echo missing
  elif [[ -f $1 && ! -L $1 ]] && printf '%s  %s\n' "$2" "$1" | sha256sum -c --quiet - >/dev/null 2>&1; then echo ok
  else echo wrong
  fi
}
check() { printf '%s  %s\n' "$2" "$1" | sha256sum -c --quiet -; }

for name in aapt2 r8-8.9.35.jar; do
  case "$name" in
    aapt2) want=$aapt2_sha256 ;;
    *) want=$r8_sha256 ;;
  esac
  dest="$tools/$name"
  case $(state "$dest" "$want") in
    ok) echo "OK       out/tools/$name"; continue ;;
    wrong) echo "out/tools/$name exists but does not match the pinned SHA-256; move it away and rerun." >&2; exit 1 ;;
  esac
  if [[ $name == aapt2 ]]; then
    curl -fsSL --proto '=https' -o "$work/build-tools.zip" "$bt_url"
    check "$work/build-tools.zip" "$bt_sha256"
    unzip -q "$work/build-tools.zip" android-15/aapt2 -d "$work"
    check "$work/android-15/aapt2" "$aapt2_sha256"
    install -m 755 -- "$work/android-15/aapt2" "$dest"
  else
    curl -fsSL --proto '=https' -o "$work/r8.jar" "$r8_url"
    check "$work/r8.jar" "$r8_sha256"
    install -m 644 -- "$work/r8.jar" "$dest"
  fi
  echo "FETCHED  out/tools/$name"
done
"$tools/aapt2" version
