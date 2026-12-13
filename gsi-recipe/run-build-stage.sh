#!/usr/bin/env bash
# Run one guarded stage in a dedicated build workspace. Invoke with bash.
set -u

abort() { printf '%s\n' "$*" >&2; exit 1; }

stage=${1:-}
case "$stage" in
    sync) jobs=${SYNC_JOBS:-8} ;;
    build) jobs=${BUILD_JOBS:-8} ;;
    *) abort 'Usage: bash run-build-stage.sh sync|build' ;;
esac
[[ $jobs =~ ^[1-9][0-9]{0,2}$ ]] || abort 'Job count must be between 1 and 999'

# Android's envsetup uses unset variables; disable nounset before sourcing it.
for name in SRC OUT_DIR DIAG; do
    path=${!name:-}
    [[ $path == /* && -d $path ]] || abort "$name must name an existing absolute directory"
done
export OUT_DIR
cd -- "$SRC" || exit 1
attempt=$(mktemp -d -- "$DIAG/$stage.XXXXXX") || exit 1
printf '%s\n' "$attempt"

record() {
    printf '%s %s %s\n' "$(date -u +%FT%TZ)" "$1" "$2" >> "$attempt/status.log"
}

run_step() {
    local name=$1 rc
    shift
    "$@" > "$attempt/$name.stdout.log" 2> "$attempt/$name.stderr.log"
    rc=$?
    record "$name" "$rc" || return 1
    return "$rc"
}

snapshot() {
    date -u
    uname -a
    id
    nproc
    free -h
    df -hT -- "$SRC" "$OUT_DIR" "$DIAG" /tmp "$HOME"
    df -i -- "$SRC" "$OUT_DIR" "$DIAG" /tmp "$HOME"
    findmnt -T "$SRC"
    findmnt -T "$OUT_DIR"
    for key in memory.max memory.current memory.events cpu.max cpu.stat cpuset.cpus.effective cpu.pressure memory.pressure io.pressure; do
        if [[ -r /sys/fs/cgroup/$key ]]; then
            printf '%s\n' "$key"
            command cat "/sys/fs/cgroup/$key"
        fi
    done
    if command -v quota >/dev/null; then
        quota -s || printf 'quota query failed: %s\n' "$?" >&2
    else
        printf 'quota command unavailable\n'
    fi
}

space_gate() {
    local role path bytes_key inodes_key min_bytes min_inodes avail_bytes avail_inodes values
    for role in SRC OUT_DIR DIAG TMP; do
        if [[ $role == TMP ]]; then path=${TMPDIR:-/tmp}; else path=${!role}; fi
        bytes_key="MIN_${role}_FREE_BYTES"
        inodes_key="MIN_${role}_FREE_INODES"
        min_bytes=${!bytes_key:-}
        min_inodes=${!inodes_key:-}
        if [[ ! $min_bytes =~ ^[1-9][0-9]{0,14}$ || ! $min_inodes =~ ^[1-9][0-9]{0,14}$ ]]; then
            printf 'Set positive integer thresholds in %s and %s\n' "$bytes_key" "$inodes_key" >&2
            return 1
        fi
        values=$(LC_ALL=C df -B1 --output=avail,iavail -- "$path" | awk 'NR == 2 { print $1, $2 }')
        read -r avail_bytes avail_inodes <<< "$values"
        printf '%s %s bytes=%s/%s inodes=%s/%s (available/minimum)\n' \
            "$role" "$path" "$avail_bytes" "$min_bytes" "$avail_inodes" "$min_inodes"
        if [[ ! $avail_bytes =~ ^[0-9]+$ || ! $avail_inodes =~ ^[0-9]+$ ]] ||
            (( avail_bytes < min_bytes || avail_inodes < min_inodes )); then
            printf 'Capacity gate failed for %s\n' "$role" >&2
            return 1
        fi
    done
}

monitor_pid=
stop_monitor() {
    if [[ -n $monitor_pid ]]; then
        kill "$monitor_pid" 2>/dev/null || true
        wait "$monitor_pid" 2>/dev/null || true
        monitor_pid=
    fi
}

start_monitor() {
    (
        local key timer=
        trap 'if [[ -n $timer ]]; then kill "$timer" 2>/dev/null || true; fi; exit 0' TERM
        while :; do
            date -u
            df -hT -- "$SRC" "$OUT_DIR" "$DIAG" "${TMPDIR:-/tmp}"
            df -i -- "$SRC" "$OUT_DIR" "$DIAG" "${TMPDIR:-/tmp}"
            free -h
            for key in cpu.stat memory.current memory.max memory.events cpu.pressure memory.pressure io.pressure; do
                if [[ -r /sys/fs/cgroup/$key ]]; then
                    printf '%s\n' "$key"
                    command cat "/sys/fs/cgroup/$key"
                fi
            done
            sleep 30 &
            timer=$!
            wait "$timer"
            timer=
        done
    ) > "$attempt/resources.log" 2>&1 &
    monitor_pid=$!
}
trap stop_monitor EXIT

verify_build_vars() {
    local name expected actual
    [[ ${TARGET_RELEASE:-} == bp1a ]] || { printf 'Expected TARGET_RELEASE=bp1a\n' >&2; return 1; }
    printf 'TARGET_RELEASE=%s\n' "$TARGET_RELEASE"
    for pair in TARGET_PRODUCT=lineage_gsi_tv_arm64 TARGET_BUILD_VARIANT=userdebug \
        TARGET_ARCH=arm64 PLATFORM_VERSION=15 PLATFORM_SDK_VERSION=35; do
        name=${pair%%=*}
        expected=${pair#*=}
        actual=$(get_build_var "$name") || return 1
        printf '%s=%s (expected %s)\n' "$name" "$actual" "$expected"
        [[ $actual == "$expected" ]] || return 1
    done
    product_out=$(get_build_var PRODUCT_OUT) || return 1
    [[ -n $product_out ]] || return 1
    product_out=$(realpath -m -- "$product_out") || return 1
    local out_root
    out_root=$(realpath -- "$OUT_DIR") || return 1
    [[ $product_out == "$out_root/"* ]] || { printf 'Unexpected PRODUCT_OUT: %s\n' "$product_out" >&2; return 1; }
    printf 'PRODUCT_OUT=%s\n' "$product_out"
}

verify_no_local_manifests() {
    local files
    [[ ! -e .repo/local_manifest.xml && ! -L .repo/local_manifest.xml ]] || return 1
    [[ ! -L .repo/local_manifests ]] || return 1
    [[ -d .repo/local_manifests ]] || return 0
    files=$(find -L .repo/local_manifests -name '*.xml' -print) || return 1
    if [[ -n $files ]]; then
        printf 'Unexpected local manifests:\n%s\n' "$files" >&2
        return 1
    fi
}

if [[ $stage == sync ]]; then
    # Invalidate any previous success before starting a new full-sync attempt.
    printf '%s\n%s\n' "$attempt" "$(pwd -P)" > "$DIAG/latest-sync" || exit 1
else
    [[ -f $DIAG/latest-sync ]] || abort 'No recorded full sync in this workspace'
    mapfile -t sync_record < "$DIAG/latest-sync" || exit 1
    [[ ${sync_record[1]:-} == "$(pwd -P)" && ${sync_record[0]:-} == "$DIAG/"* &&
       -f ${sync_record[0]}/success ]] ||
        abort 'Latest full sync did not succeed in this source directory'
fi

run_step snapshot-before snapshot || exit $?
run_step space-gate space_gate || exit $?
run_step local-manifests-before verify_no_local_manifests || exit $?

if [[ $stage == sync ]]; then
    mkdir -- "$attempt/git-trace2" || exit 1
    start_monitor
    (
        export GIT_TRACE="$attempt/git-trace.log" GIT_TRACE_SETUP="$attempt/git-setup.log"
        export GIT_TRACE2_EVENT="$attempt/git-trace2" PYTHONUNBUFFERED=1
        run_step repo-sync repo --trace sync -c "-j$jobs" --fail-fast --verbose
    )
    rc=$?
else
    unset GIT_TRACE GIT_TRACE_SETUP GIT_TRACE2_EVENT
    run_step manifest-before repo manifest -r -o "$attempt/manifest-before.xml" || exit $?
    run_step clean-checkout repo forall -e -c '
        state=$(git status --porcelain --untracked-files=normal) || exit 1
        if [ -n "$state" ]; then
            printf "%s\n%s\n" "$REPO_PATH" "$state" >&2
            exit 1
        fi
    ' || exit $?
    set +u
    run_step envsetup source build/envsetup.sh || exit $?
    run_step lunch lunch lineage_gsi_tv_arm64-bp1a-userdebug || exit $?
    run_step local-manifests-after verify_no_local_manifests || exit $?
    run_step manifest-after repo manifest -r -o "$attempt/manifest.xml" || exit $?
    run_step manifest-compare cmp -- "$attempt/manifest-before.xml" "$attempt/manifest.xml" || exit $?
    run_step build-vars verify_build_vars || exit $?
    if [[ -e $product_out/system.img || -L $product_out/system.img ]]; then
        abort 'Refusing to build over an existing system.img; use a fresh OUT_DIR'
    fi
    start_monitor
    run_step systemimage m "-j$jobs" systemimage
    rc=$?
    if (( rc == 0 )); then
        [[ -f $product_out/system.img && ! -L $product_out/system.img && -s $product_out/system.img ]] ||
            abort 'Build returned success but did not produce a fresh, nonempty system.img'
        printf '%s\n' "$product_out/system.img" > "$attempt/image-path" || exit 1
    fi
fi

stop_monitor
# Diagnostics must not replace the real stage failure with their own exit code.
run_step snapshot-after snapshot || printf 'Final snapshot failed; see %s\n' "$attempt" >&2
(( rc == 0 )) || exit "$rc"
: > "$attempt/success" || exit 1
