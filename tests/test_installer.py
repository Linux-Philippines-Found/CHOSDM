import hashlib
import os
from pathlib import Path
import subprocess
import tarfile
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
INSTALLER = ROOT / "install.sh"
UNINSTALLER = ROOT / "reverse.sh"
VERSION = "v1.2.3"


FAKE_CURL = r"""#!/usr/bin/env python3
import os
from pathlib import Path
import shutil
import sys

args = sys.argv[1:]
url = args[-1]
if os.environ.get("MOCK_CURL_FAIL") == "1":
    print("mock curl: forced download failure", file=sys.stderr)
    raise SystemExit(22)
if "--write-out" in args:
    latest = os.environ.get("MOCK_LATEST_TAG", "v1.2.3")
    print("https://github.com/Linux-Philippines-Found/CHOSDM/releases/tag/" + latest, end="")
    raise SystemExit(0)
asset = url.rsplit("/", 1)[-1]
source = Path(os.environ["MOCK_ASSET_DIR"]) / asset
if not source.is_file():
    print("mock curl: unknown asset " + asset, file=sys.stderr)
    raise SystemExit(22)
out = Path(args[args.index("--output") + 1])
shutil.copyfile(source, out)
"""

FAKE_INSTALL = r"""#!/usr/bin/env bash
if [[ "${MOCK_INSTALL_FAIL:-0}" == 1 ]]; then
  printf 'mock install: permission denied\n' >&2
  exit 1
fi
exec /usr/bin/install "$@"
"""

FAKE_LN = r"""#!/usr/bin/env bash
if [[ "${MOCK_LN_FAIL_CURRENT:-0}" == 1 && "${1:-}" == -s ]]; then
  if [[ "${3:-}" == releases/* ]]; then
    printf 'mock ln: interrupted current switch\n' >&2
    exit 1
  fi
fi
exec /usr/bin/ln "$@"
"""


def create_package(destination: Path, version: str, arch: str) -> Path:
    archive_name = f"chosdm-{version}-{arch}.tar.gz"
    archive = destination / archive_name
    payload = {
        "bin/desktopmod": (ROOT / "desktopmod/bin/desktopmod").read_bytes(),
        "bin/desktopmod-open": (ROOT / "desktopmod/bin/desktopmod-open").read_bytes(),
        "bin/desktopmod-watch": (ROOT / "desktopmod/bin/desktopmod-watch").read_bytes(),
        "bin/reverse.sh": UNINSTALLER.read_bytes(),
        "etc/folders.json": (ROOT / "desktopmod/etc/folders.json").read_bytes(),
        "share/VERSION": (version + "\n").encode(),
        "share/ARCH": (arch + "\n").encode(),
    }
    with tarfile.open(archive, "w:gz") as package:
        root = tarfile.TarInfo("desktopmod/")
        root.type = tarfile.DIRTYPE
        root.mode = 0o755
        package.addfile(root)
        for directory in ("bin", "etc", "share"):
            item = tarfile.TarInfo(f"desktopmod/{directory}/")
            item.type = tarfile.DIRTYPE
            item.mode = 0o755
            package.addfile(item)
        for relative, content in payload.items():
            item = tarfile.TarInfo(f"desktopmod/{relative}")
            item.size = len(content)
            item.mode = 0o755 if relative.startswith("bin/") else 0o644
            from io import BytesIO

            package.addfile(item, BytesIO(content))
    digest = hashlib.sha256(archive.read_bytes()).hexdigest()
    with (destination / "SHA256SUMS").open("a") as sums:
        sums.write(f"{digest}  {archive_name}\n")
    return archive


class InstallerTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="chosdm-installer-test-")
        self.root = Path(self.temp.name)
        self.prefix = self.root / "prefix"
        self.assets = self.root / "assets"
        self.mock_bin = self.root / "mock-bin"
        self.assets.mkdir()
        self.mock_bin.mkdir()
        self.make_release(VERSION)
        self.write_command("curl", FAKE_CURL)
        self.write_command("install", FAKE_INSTALL)
        self.write_command("ln", FAKE_LN)

    def tearDown(self):
        self.temp.cleanup()

    def write_command(self, name: str, content: str):
        path = self.mock_bin / name
        path.write_text(content)
        path.chmod(0o755)

    def make_release(self, version: str):
        for arch in ("aarch64", "x86_64"):
            create_package(self.assets, version, arch)

    def env(self, **overrides):
        result = os.environ.copy()
        result.update(
            {
                "PATH": f"{self.mock_bin}:{result['PATH']}",
                "DESKTOPMOD_TESTING": "1",
                "DESKTOPMOD_TEST_ROOT": str(self.root),
                "DESKTOPMOD_TEST_OS": "chromeos",
                "DESKTOPMOD_TEST_OS_VERSION": "test-version",
                "DESKTOPMOD_TEST_DEV_MODE": "enabled",
                "DESKTOPMOD_TEST_ARCH": "aarch64",
                "MOCK_ASSET_DIR": str(self.assets),
            }
        )
        result.update({key: str(value) for key, value in overrides.items()})
        return result

    def run_script(self, script: Path, *args, **env):
        return subprocess.run(
            ["bash", str(script), *args],
            env=self.env(**env),
            text=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            check=False,
        )

    def install(self, version=VERSION, **env):
        return self.run_script(
            INSTALLER,
            "--prefix",
            str(self.prefix),
            "--version",
            version,
            **env,
        )

    def test_aarch64_and_x86_64_assets_are_selected_by_detected_architecture(self):
        for arch in ("aarch64", "x86_64"):
            with self.subTest(arch=arch):
                self.prefix = self.root / f"prefix-{arch}"
                result = self.install(DESKTOPMOD_TEST_ARCH=arch)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(
                    (self.prefix / "current/share/ARCH").read_text().strip(), arch
                )

    def test_success_output_reports_banner_steps_and_version(self):
        result = self.install()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("CHOSDM Installer", result.stdout)
        self.assertIn("[environment checks]", result.stdout)
        self.assertIn("[architecture detection]", result.stdout)
        self.assertIn("[downloads]", result.stdout)
        self.assertIn("[verification]", result.stdout)
        self.assertIn("[configuration]", result.stdout)
        self.assertIn("[completion]", result.stdout)
        self.assertIn(f"Installed version: {VERSION}", result.stdout)

    def test_failed_output_identifies_step_and_log_location(self):
        result = self.install(MOCK_CURL_FAIL="1")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("CHOSDM Installer", result.stdout)
        self.assertIn("Step failed - downloads", result.stderr)
        self.assertIn("$PREFIX/logs", result.stderr)

    def test_unsupported_architecture_fails_before_download(self):
        result = self.install(DESKTOPMOD_TEST_ARCH="riscv64")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Unsupported CPU architecture", result.stderr)
        self.assertFalse(self.prefix.exists())

    def test_ordinary_linux_is_reported_as_unsupported(self):
        result = self.install(DESKTOPMOD_TEST_OS="linux")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Ordinary Linux", result.stderr)
        self.assertFalse(self.prefix.exists())

    def test_latest_release_redirect_is_resolved(self):
        result = self.run_script(
            INSTALLER,
            "--prefix",
            str(self.prefix),
            MOCK_LATEST_TAG=VERSION,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((self.prefix / "current/share/VERSION").read_text().strip(), VERSION)

    def test_fresh_install_and_same_version_install_are_idempotent(self):
        first = self.install()
        self.assertEqual(first.returncode, 0, first.stderr)
        self.assertTrue((self.prefix / "bin/desktopmod").is_symlink())
        self.assertTrue((self.prefix / ".chosdm/ownership.tsv").is_file())
        self.assertEqual((self.prefix / "current/share/VERSION").read_text().strip(), VERSION)
        cli_env = self.env(
            DESKTOPMOD_PREFIX=str(self.prefix),
            DESKTOPMOD_DESKTOP=str(self.root / "Desktop"),
        )
        check = subprocess.run(
            [str(self.prefix / "bin/desktopmod"), "check"],
            env=cli_env,
            text=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            check=False,
        )
        self.assertEqual(check.returncode, 0, check.stdout + check.stderr)
        version = subprocess.run(
            [str(self.prefix / "bin/desktopmod"), "version"],
            env=cli_env,
            text=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            check=False,
        )
        self.assertEqual(version.stdout.strip(), VERSION)
        uninstall_dry_run = subprocess.run(
            [str(self.prefix / "bin/desktopmod"), "uninstall", "--dry-run"],
            env=cli_env,
            text=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            check=False,
        )
        self.assertEqual(
            uninstall_dry_run.returncode,
            0,
            uninstall_dry_run.stdout + uninstall_dry_run.stderr,
        )
        self.assertIn(str(self.prefix), uninstall_dry_run.stdout)
        launch_env = dict(cli_env)
        launch_env["DESKTOPMOD_LAUNCH_CMD"] = 'printf "launch:%s\\n" "$1"'
        launched = subprocess.run(
            [str(self.prefix / "bin/desktopmod-open"), "terminal"],
            env=launch_env,
            text=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            check=False,
        )
        launch_log = (self.prefix / "logs/launcher.log").read_text()
        self.assertEqual(launched.returncode, 0, launched.stdout + launched.stderr + launch_log)
        self.assertIn("target=chrome://terminal", launch_log)
        second = self.install()
        self.assertEqual(second.returncode, 0, second.stderr)
        self.assertEqual((self.prefix / "current/share/VERSION").read_text().strip(), VERSION)

    def test_unmanaged_file_collision_is_never_overwritten(self):
        (self.prefix / "bin").mkdir(parents=True)
        target = self.prefix / "bin/desktopmod"
        target.write_text("user-owned\n")
        result = self.install()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(target.read_text(), "user-owned\n")

    def test_legacy_install_can_be_removed_then_upgraded_without_losing_config(self):
        backup = self.prefix / ".rollback"
        (backup / "recorded/bin").mkdir(parents=True)
        (backup / "absent/bin").mkdir(parents=True)
        (backup / "chosdm-owned").write_text("legacy\n")
        for name in ("desktopmod", "desktopmod-open", "desktopmod-watch", "desktopmod-icon"):
            (backup / f"recorded/bin/{name}").write_text("recorded\n")
            (backup / f"absent/bin/{name}").write_text("absent\n")
        (self.prefix / "bin").mkdir(parents=True)
        (self.prefix / "bin/desktopmod").write_text("#!/bin/sh\n")
        (self.prefix / "etc").mkdir()
        config = self.prefix / "etc/folders.json"
        config.write_text('{"version":2,"folders":{},"pinned":[],"user":"keep"}\n')

        removed = self.run_script(UNINSTALLER, "--prefix", str(self.prefix), "--yes")
        self.assertEqual(removed.returncode, 0, removed.stderr)
        self.assertFalse((self.prefix / "bin/desktopmod").exists())
        self.assertTrue(config.is_file())
        self.assertTrue((backup / "legacy-uninstalled").is_file())

        upgraded = self.install()
        self.assertEqual(upgraded.returncode, 0, upgraded.stderr)
        self.assertEqual(
            config.read_text(),
            '{"version":2,"folders":{},"pinned":[],"user":"keep"}\n',
        )

    def test_failed_download_leaves_no_installed_release(self):
        result = self.install(MOCK_CURL_FAIL="1")
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse((self.prefix / "current").exists())
        self.assertFalse((self.prefix / ".chosdm/ownership.tsv").exists())

    def test_checksum_mismatch_is_rejected(self):
        archive_name = f"chosdm-{VERSION}-aarch64.tar.gz"
        (self.assets / "SHA256SUMS").write_text(f"{'0' * 64}  {archive_name}\n")
        result = self.install()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("SHA-256 mismatch", result.stderr)
        self.assertFalse((self.prefix / "current").exists())

    def test_archive_path_traversal_and_symlinks_are_rejected(self):
        archive_name = f"chosdm-{VERSION}-aarch64.tar.gz"
        archive = self.assets / archive_name
        for member_name, member_type, linkname in (
            ("../../outside", tarfile.REGTYPE, ""),
            ("desktopmod/bin/desktopmod", tarfile.SYMTYPE, "../../outside"),
        ):
            with self.subTest(member=member_name, kind=member_type):
                with tarfile.open(archive, "w:gz") as package:
                    member = tarfile.TarInfo(member_name)
                    member.type = member_type
                    member.linkname = linkname
                    member.size = 0
                    package.addfile(member)
                digest = hashlib.sha256(archive.read_bytes()).hexdigest()
                (self.assets / "SHA256SUMS").write_text(
                    f"{digest}  {archive_name}\n"
                )
                result = self.install()
                self.assertNotEqual(result.returncode, 0)
                self.assertFalse((self.root / "outside").exists())
                self.assertFalse((self.prefix / "current").exists())

    def test_permission_failure_does_not_leave_an_active_install(self):
        result = self.install(MOCK_INSTALL_FAIL="1")
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse((self.prefix / "current").exists())

    def test_interrupted_current_switch_rolls_back_release_and_manifest(self):
        result = self.install(MOCK_LN_FAIL_CURRENT="1")
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse((self.prefix / "current").exists())
        self.assertFalse((self.prefix / ".chosdm/ownership.tsv").exists())
        self.assertFalse((self.prefix / f"releases/{VERSION}").exists())
        self.assertFalse((self.prefix / "bin/desktopmod").exists())

    def test_uninstaller_cleans_only_a_marked_partial_release(self):
        archive = self.assets / f"chosdm-{VERSION}-aarch64.tar.gz"
        digest = hashlib.sha256(archive.read_bytes()).hexdigest()
        release = self.prefix / f"releases/{VERSION}"
        for directory in ("bin", "etc", "share"):
            (release / directory).mkdir(parents=True, exist_ok=True)
        (release / "bin/desktopmod").write_text("staged\n")
        (release / ".chosdm-release").write_text(
            f"CHOSDM-RELEASE {VERSION} {digest}\n"
        )
        (self.prefix / "keep-user-data").parent.mkdir(parents=True, exist_ok=True)
        (self.prefix / "keep-user-data").write_text("keep\n")

        result = self.run_script(UNINSTALLER, "--prefix", str(self.prefix), "--yes")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse(release.exists())
        self.assertEqual((self.prefix / "keep-user-data").read_text(), "keep\n")

    def test_uninstaller_refuses_symlinked_release_parent(self):
        outside = self.root / "outside"
        release = outside / VERSION
        release.mkdir(parents=True)
        (release / ".chosdm-release").write_text(
            f"CHOSDM-RELEASE {VERSION} {'a' * 64}\n"
        )
        self.prefix.mkdir()
        (self.prefix / "releases").symlink_to(outside, target_is_directory=True)

        result = self.run_script(UNINSTALLER, "--prefix", str(self.prefix), "--yes")
        self.assertNotEqual(result.returncode, 0)
        self.assertTrue(release.is_dir())
        self.assertTrue((release / ".chosdm-release").is_file())

    def test_upgrade_preserves_configuration_and_updates_active_version(self):
        first = self.install()
        self.assertEqual(first.returncode, 0, first.stderr)
        config = self.prefix / "etc/folders.json"
        config.write_text(
            '{"version":2,"folders":{},"pinned":[],"user":"preserve-me"}\n'
        )
        (self.assets / "SHA256SUMS").unlink()
        next_version = "v1.2.4"
        self.make_release(next_version)
        second = self.install(next_version)
        self.assertEqual(second.returncode, 0, second.stderr)
        self.assertEqual((self.prefix / "current/share/VERSION").read_text().strip(), next_version)
        self.assertEqual(
            config.read_text(),
            '{"version":2,"folders":{},"pinned":[],"user":"preserve-me"}\n',
        )

    def test_uninstall_dry_run_and_repeated_uninstall_preserve_user_data(self):
        installed = self.install()
        self.assertEqual(installed.returncode, 0, installed.stderr)
        (self.prefix / "keep-user-data").write_text("keep\n")
        (self.prefix / "logs").mkdir()
        (self.prefix / "logs/launcher.log").write_text("user log\n")
        dry_run = self.run_script(UNINSTALLER, "--prefix", str(self.prefix), "--dry-run")
        self.assertEqual(dry_run.returncode, 0, dry_run.stderr)
        self.assertIn("CHOSDM files and links to remove", dry_run.stdout)
        self.assertTrue((self.prefix / "current").is_symlink())

        removed = self.run_script(UNINSTALLER, "--prefix", str(self.prefix), "--yes")
        self.assertEqual(removed.returncode, 0, removed.stderr)
        self.assertIn("CHOSDM Uninstaller", removed.stdout)
        self.assertIn("[environment checks]", removed.stdout)
        self.assertIn("[ownership scan]", removed.stdout)
        self.assertIn("[removal plan]", removed.stdout)
        self.assertIn("[removal]", removed.stdout)
        self.assertIn("[cleanup]", removed.stdout)
        self.assertIn("Configuration and logs were preserved", removed.stdout)
        repeated = self.run_script(UNINSTALLER, "--prefix", str(self.prefix), "--yes")
        self.assertEqual(repeated.returncode, 0, repeated.stderr)
        self.assertIn("not installed", repeated.stdout)
        self.assertFalse((self.prefix / "current").exists())
        self.assertFalse((self.prefix / "bin/desktopmod").exists())
        self.assertTrue((self.prefix / "etc/folders.json").is_file())
        self.assertTrue((self.prefix / "logs/launcher.log").is_file())
        self.assertEqual((self.prefix / "keep-user-data").read_text(), "keep\n")

    def test_purge_data_removes_only_known_user_data(self):
        installed = self.install()
        self.assertEqual(installed.returncode, 0, installed.stderr)
        (self.prefix / "logs").mkdir()
        (self.prefix / "logs/launcher.log").write_text("known log\n")
        (self.prefix / "logs/keep.txt").write_text("unrelated\n")
        removed = self.run_script(
            UNINSTALLER, "--prefix", str(self.prefix), "--yes", "--purge-data"
        )
        self.assertEqual(removed.returncode, 0, removed.stderr)
        self.assertFalse((self.prefix / "etc/folders.json").exists())
        self.assertFalse((self.prefix / "logs/launcher.log").exists())
        self.assertEqual((self.prefix / "logs/keep.txt").read_text(), "unrelated\n")


if __name__ == "__main__":
    unittest.main()
