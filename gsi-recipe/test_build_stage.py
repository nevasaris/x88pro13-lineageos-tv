import os
from pathlib import Path
import subprocess
import tempfile
import unittest


SCRIPT = Path(__file__).with_name("run-build-stage.sh").resolve()


class BuildStageTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.env = os.environ.copy()
        for role in ("SRC", "OUT_DIR", "DIAG", "TMP"):
            path = self.root / role
            path.mkdir()
            self.env[role if role != "TMP" else "TMPDIR"] = str(path)
            self.env[f"MIN_{role}_FREE_BYTES"] = "1"
            self.env[f"MIN_{role}_FREE_INODES"] = "1"
        bin_dir = self.root / "bin"
        bin_dir.mkdir()
        self.env.update(PATH=f"{bin_dir}:{self.env['PATH']}", CALLS=str(self.root / "calls"))
        repo = bin_dir / "repo"
        repo.write_text('''#!/bin/bash
printf '%s\n' "$*" >> "$CALLS"
case "$1" in
    --trace) exit "${SYNC_EXIT:-0}" ;;
    manifest) printf '<manifest/>\n' > "$4" ;;
    status|forall) exit 0 ;;
    *) exit 99 ;;
esac
''')
        repo.chmod(0o700)
        envsetup = Path(self.env["SRC"]) / "build/envsetup.sh"
        envsetup.parent.mkdir()
        envsetup.write_text('''lunch() { export TARGET_RELEASE=bp1a; }
get_build_var() {
    case "$1" in
        TARGET_PRODUCT) echo lineage_gsi_tv_arm64 ;;
        TARGET_BUILD_VARIANT) echo userdebug ;;
        TARGET_ARCH) echo "${TEST_ARCH:-arm64}" ;;
        PLATFORM_VERSION) echo 15 ;;
        PLATFORM_SDK_VERSION) echo 35 ;;
        PRODUCT_OUT) echo "$OUT_DIR/product" ;;
        *) return 1 ;;
    esac
}
m() {
    echo "$*" >> "$CALLS"
    mkdir -p "$OUT_DIR/product"
    echo fake > "$OUT_DIR/product/system.img"
}
''')

    def stage(self, stage, **env):
        result = subprocess.run(["bash", str(SCRIPT), stage], env={**self.env, **env},
                                capture_output=True, text=True, timeout=10)
        return result, Path(result.stdout.strip())

    def test_failed_resync_invalidates_old_success_and_preserves_logs(self):
        first, old = self.stage("sync")
        self.assertEqual(first.returncode, 0, first.stderr)
        failed, new = self.stage("sync", SYNC_EXIT="23")
        self.assertEqual(failed.returncode, 23, failed.stderr)
        self.assertNotEqual(old, new)
        self.assertIn("repo-sync 0", (old / "status.log").read_text())
        self.assertIn("repo-sync 23", (new / "status.log").read_text())
        self.assertTrue((new / "snapshot-after.stdout.log").exists())
        self.assertFalse((new / "success").exists())
        blocked, _ = self.stage("build")
        self.assertNotEqual(blocked.returncode, 0)
        self.assertNotIn("systemimage", Path(self.env["CALLS"]).read_text())

    def test_storage_floor_prevents_sync(self):
        blocked, attempt = self.stage("sync", MIN_SRC_FREE_BYTES="999999999999999")
        self.assertNotEqual(blocked.returncode, 0)
        self.assertIn("Capacity gate failed for SRC", (attempt / "space-gate.stderr.log").read_text())
        self.assertFalse(Path(self.env["CALLS"]).exists())

    def test_wrong_build_vars_prevent_build_then_valid_vars_allow_it(self):
        synced, _ = self.stage("sync")
        self.assertEqual(synced.returncode, 0, synced.stderr)
        blocked, attempt = self.stage("build", TEST_ARCH="x86_64")
        self.assertNotEqual(blocked.returncode, 0)
        self.assertIn("build-vars 1", (attempt / "status.log").read_text())
        self.assertNotIn("systemimage", Path(self.env["CALLS"]).read_text())
        built, attempt = self.stage("build")
        self.assertEqual(built.returncode, 0, built.stderr)
        self.assertTrue((attempt / "success").exists())
        self.assertEqual(Path((attempt / "image-path").read_text().strip()).read_text(), "fake\n")
        stale, _ = self.stage("build")
        self.assertIn("existing system.img", stale.stderr)
        self.assertNotEqual(stale.returncode, 0)
