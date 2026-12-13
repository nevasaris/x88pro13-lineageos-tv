#!/usr/bin/env bash
set -euo pipefail

recipe=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
inputs="$recipe/inputs"

if [[ $# == 1 && ( $1 == --help || $1 == -h ) ]]; then
    printf 'Usage: bash build.sh NEW_WORK_DIRECTORY\n'
    printf '       bash build.sh --check-inputs\n'
    exit 0
fi
if [[ $# == 1 && $1 == --check-inputs ]]; then
    exec python3 "$recipe/prepare-patched-source.py" check-inputs "$inputs"
fi
if [[ $# != 1 || -z $1 || $1 == -* ]]; then
    printf 'Usage: bash build.sh NEW_WORK_DIRECTORY\n' >&2
    exit 2
fi
if [[ $(uname -s) != Linux || $(uname -m) != x86_64 ]]; then
    printf 'This recipe requires an x86-64 Linux build host.\n' >&2
    exit 1
fi
for tool in git git-lfs repo python3; do
    command -v "$tool" >/dev/null || { printf 'Missing required command: %s\n' "$tool" >&2; exit 1; }
done
python3 "$recipe/prepare-patched-source.py" check-inputs "$inputs"

workspace_parent=$(cd -- "$(dirname -- "$1")" && pwd -P)
workspace="$workspace_parent/$(basename -- "$1")"
if [[ $workspace =~ [[:space:]] ]]; then
    printf 'Use a workspace path without whitespace.\n' >&2
    exit 2
fi
mkdir -- "$workspace"
export SRC="$workspace/src" OUT_DIR="$workspace/out" DIAG="$workspace/diagnostics"
mkdir -- "$SRC" "$OUT_DIR" "$DIAG"

export MIN_SRC_FREE_BYTES=${MIN_SRC_FREE_BYTES:-400000000000}
export MIN_OUT_DIR_FREE_BYTES=${MIN_OUT_DIR_FREE_BYTES:-400000000000}
export MIN_DIAG_FREE_BYTES=${MIN_DIAG_FREE_BYTES:-400000000000}
export MIN_TMP_FREE_BYTES=${MIN_TMP_FREE_BYTES:-4000000000}
export MIN_SRC_FREE_INODES=${MIN_SRC_FREE_INODES:-2000000}
export MIN_OUT_DIR_FREE_INODES=${MIN_OUT_DIR_FREE_INODES:-2000000}
export MIN_DIAG_FREE_INODES=${MIN_DIAG_FREE_INODES:-2000000}
export MIN_TMP_FREE_INODES=${MIN_TMP_FREE_INODES:-50000}

manifest_repo="$workspace/pinned-manifest"
python3 "$recipe/prepare-patched-source.py" prepare "$inputs" "$manifest_repo"
cd -- "$SRC"
git lfs install --skip-repo > "$DIAG/git-lfs.log" 2>&1
repo init -u "file://$manifest_repo" -b pinned --depth=1 --git-lfs --no-clone-bundle \
    </dev/null > "$DIAG/repo-init.stdout.log" 2> "$DIAG/repo-init.stderr.log"
repo version > "$DIAG/repo-version.log"
git -C .repo/repo rev-parse HEAD > "$DIAG/repo-commit"

bash "$recipe/run-build-stage.sh" sync > "$DIAG/sync-directory"
repo manifest -r -o "$DIAG/upstream-resolved.xml"
python3 "$recipe/prepare-patched-source.py" verify-upstream "$inputs" "$DIAG/upstream-resolved.xml"
python3 "$recipe/prepare-patched-source.py" apply "$inputs" "$SRC" > "$DIAG/patched-commits.log"
repo manifest -r -o "$DIAG/patched-resolved.xml"
python3 "$recipe/prepare-patched-source.py" verify-patched "$inputs" "$DIAG/patched-resolved.xml" "$SRC"

MIN_SRC_FREE_BYTES=${MIN_BUILD_FREE_BYTES:-180000000000} \
MIN_OUT_DIR_FREE_BYTES=${MIN_BUILD_FREE_BYTES:-180000000000} \
MIN_DIAG_FREE_BYTES=${MIN_BUILD_FREE_BYTES:-180000000000} \
MIN_SRC_FREE_INODES=${MIN_BUILD_FREE_INODES:-1000000} \
MIN_OUT_DIR_FREE_INODES=${MIN_BUILD_FREE_INODES:-1000000} \
MIN_DIAG_FREE_INODES=${MIN_BUILD_FREE_INODES:-1000000} \
    bash "$recipe/run-build-stage.sh" build > "$DIAG/build-directory"

IFS= read -r build_directory < "$DIAG/build-directory"
IFS= read -r image < "$build_directory/image-path"
(cd -- "$(dirname -- "$image")" && sha256sum -- system.img) > "$DIAG/system.img.sha256"
printf 'Image: %s\nSHA-256: %s\nDiagnostics: %s\n' "$image" "$DIAG/system.img.sha256" "$DIAG"
