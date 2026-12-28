#!/usr/bin/env python3
"""Unit tests for release version bumping, fingerprinting and status cleanup logic."""
from __future__ import annotations

import json
import plistlib
from pathlib import Path
import tempfile
import unittest

from iterate_release import (
    REPO_ROOT,
    TARGET_NATIVE,
    TARGET_TAURI,
    apply_version,
    bump_version,
    compute_source_sha256,
    release_status,
    sha256_file,
)


class ReleaseHelpersTest(unittest.TestCase):
    def make_fake_repo(self, root: Path) -> Path:
        repo = root / "source"
        (repo / "native-macos" / "Sources" / "AtelierNative").mkdir(parents=True)
        (repo / "native-macos" / "scripts").mkdir(parents=True)
        (repo / "native-macos" / "VERSION").write_text("0.1.0\n", encoding="utf-8")
        (repo / "native-macos" / "Package.swift").write_text("// swift-tools-version:5.9\n", encoding="utf-8")
        (repo / "native-macos" / "scripts" / "build_app.sh").write_text("#!/usr/bin/env bash\n", encoding="utf-8")
        (repo / "native-macos" / "Sources" / "AtelierNative" / "App.swift").write_text("print(1)\n", encoding="utf-8")
        return repo

    def make_fake_tauri_repo(self, root: Path) -> Path:
        repo = root / "source"
        (repo / "atelier-mac" / "src").mkdir(parents=True)
        (repo / "atelier-core" / "src").mkdir(parents=True)
        (repo / "atelier-mac" / "src-tauri").mkdir(parents=True)
        (repo / "atelier-mac" / "package.json").write_text(json.dumps({"name": "atelier-mac", "version": "0.1.0", "scripts": {"dev": "vite"}}), encoding="utf-8")
        (repo / "atelier-mac" / "package-lock.json").write_text(json.dumps({"version": "0.1.0", "packages": {"": {"version": "0.1.0"}}}), encoding="utf-8")
        (repo / "atelier-mac" / "src-tauri" / "tauri.conf.json").write_text(json.dumps({"version": "0.1.0", "bundle": {"targets": ["app"]}}), encoding="utf-8")
        (repo / "atelier-mac" / "src-tauri" / "Cargo.toml").write_text('[package]\nname = "atelier-mac"\nversion = "0.1.0"\n\n[dependencies]\nserde = "1"\n', encoding="utf-8")
        (repo / "atelier-mac" / "src-tauri" / "Cargo.lock").write_text('[[package]]\nname = "atelier-mac"\nversion = "0.1.0"\n\n[[package]]\nname = "tauri"\nversion = "2.0.0"\n', encoding="utf-8")
        (repo / "atelier-mac" / "index.html").write_text("<div>app</div>", encoding="utf-8")
        (repo / "atelier-mac" / "src" / "main.ts").write_text("console.log('v1')", encoding="utf-8")
        (repo / "atelier-core" / "src" / "core.ts").write_text("export const x = 1;", encoding="utf-8")
        return repo

    def test_bump_version_semver(self) -> None:
        self.assertEqual(bump_version("0.1.9", "patch"), "0.1.10")
        self.assertEqual(bump_version("0.1.9", "minor"), "0.2.0")
        self.assertEqual(bump_version("0.9.9", "major"), "1.0.0")
        with self.assertRaises(ValueError):
            bump_version("1.2", "patch")

    def test_native_fingerprint_ignores_version_bump_but_detects_code_change(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo = self.make_fake_repo(Path(tmp))
            before = compute_source_sha256(repo)
            apply_version(repo, "0.2.0")
            self.assertEqual((repo / "native-macos" / "VERSION").read_text().strip(), "0.2.0")
            self.assertEqual(compute_source_sha256(repo), before, "纯版本号升级不应让原生源码指纹失效")
            (repo / "native-macos" / "Sources" / "AtelierNative" / "App.swift").write_text("print(2)\n")
            self.assertNotEqual(compute_source_sha256(repo), before)
            fp2 = compute_source_sha256(repo)
            pkg = repo / "native-macos" / "Package.swift"
            pkg.write_text(pkg.read_text() + "// changed\n")
            self.assertNotEqual(compute_source_sha256(repo), fp2)

    def test_tauri_fingerprint_still_tracks_legacy_runtime(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo = self.make_fake_tauri_repo(Path(tmp))
            before = compute_source_sha256(repo, TARGET_TAURI)
            apply_version(repo, "0.2.0", TARGET_TAURI)
            self.assertEqual(compute_source_sha256(repo, TARGET_TAURI), before)
            (repo / "atelier-mac" / "src" / "main.ts").write_text("console.log('v2')\n")
            self.assertNotEqual(compute_source_sha256(repo, TARGET_TAURI), before)

    def test_release_status_catches_stale_top_level_zip_for_native(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            repo = self.make_fake_repo(root)
            out = root / "out"
            out.mkdir()
            apply_version(repo, "0.2.0")
            state = {"target": TARGET_NATIVE, "version": "0.2.0", "sourceSha256": compute_source_sha256(repo)}
            (repo / "RELEASE.json").write_text(json.dumps(state), encoding="utf-8")
            self.assertTrue(release_status(repo, out))
            (out / "Atelier.app" / "Contents").mkdir(parents=True)
            (out / "Atelier.app" / "Contents" / "Info.plist").write_bytes(plistlib.dumps({"CFBundleShortVersionString": "0.2.0"}))
            (out / "Atelier-0.2.0-macos-arm64.zip").write_bytes(b"fake-current")
            (out / "SHA256SUMS").write_text(f"{sha256_file(out / 'Atelier-0.2.0-macos-arm64.zip')}  Atelier-0.2.0-macos-arm64.zip\n")
            self.assertEqual(release_status(repo, out), [])
            # 在非 arm64 机器上 platform.machine() 不同，这里验证旧包残留会被明确列出。
            (out / "Atelier-0.1.0-macos-arm64-test.zip").write_bytes(b"old")
            reasons = release_status(repo, out)
            joined = " ".join(reasons)
            self.assertIn("Atelier-0.1.0-macos-arm64-test.zip", joined)


class ReleaseHookTests(unittest.TestCase):
    def test_claude_stop_hook_clean_exits_zero_without_running_build(self):
        from unittest import mock
        import check_release_needed
        with tempfile.TemporaryDirectory() as tmp:
            fake_root = Path(tmp)
            (fake_root / ".git").mkdir()
            with mock.patch.object(check_release_needed, "REPO_ROOT", fake_root), \
                 mock.patch.object(check_release_needed, "release_status", return_value=[]), \
                 mock.patch.object(check_release_needed.subprocess, "run") as run:
                rc = check_release_needed.claude_hook()
            self.assertFalse((fake_root / ".git" / "atelier-stop-failures").exists())
        self.assertEqual(rc, 0)
        run.assert_not_called()

    def test_claude_stop_hook_builds_on_dirty_then_gives_feedback_round(self):
        import io
        from unittest import mock
        import check_release_needed

        statuses = iter([
            ["源码指纹与 RELEASE.json 不一致（代码已改动但未迭代打包）"],
            [],
        ])
        from types import SimpleNamespace
        with tempfile.TemporaryDirectory() as tmp:
            fake_root = Path(tmp)
            (fake_root / ".git").mkdir()
            with mock.patch.object(check_release_needed, "REPO_ROOT", fake_root), \
                 mock.patch.object(check_release_needed, "release_status", side_effect=lambda: next(statuses)), \
                 mock.patch.object(check_release_needed.subprocess, "run", return_value=SimpleNamespace(returncode=0, stdout="", stderr="")) as run, \
                 mock.patch.object(check_release_needed, "current_version", return_value="0.2.1"), \
                 mock.patch("sys.stdin", io.StringIO("{}")), \
                 mock.patch("sys.stderr", new_callable=io.StringIO):
                rc = check_release_needed.claude_hook()
            self.assertFalse((fake_root / ".git" / "atelier-stop-failures").exists())
        self.assertEqual(rc, 2)  # 2 = 阻塞本次结束，让 Claude 再向用户汇报新版本号
        run.assert_called_once()
        self.assertIn("--commit", run.call_args[0][0])

    def test_claude_stop_hook_circuit_breaker_releases_after_max_failures(self):
        import io
        from unittest import mock
        import check_release_needed

        from types import SimpleNamespace
        with tempfile.TemporaryDirectory() as tmp:
            fake_root = Path(tmp)
            (fake_root / ".git").mkdir()
            with mock.patch.object(check_release_needed, "REPO_ROOT", fake_root), \
                 mock.patch.object(check_release_needed, "release_status", return_value=["待打包"]), \
                 mock.patch.object(check_release_needed.subprocess, "run", return_value=SimpleNamespace(returncode=1, stdout="", stderr="build failed")), \
                 mock.patch("sys.stdin", io.StringIO("{}")), \
                 mock.patch("sys.stderr", new_callable=io.StringIO):
                results = [check_release_needed.claude_hook() for _ in range(4)]
            self.assertEqual(results, [2, 2, 0, 0])  # 第 3 次失败后熔断放行，避免死循环
        self.assertFalse((Path(__file__).resolve().parents[1] / ".git" / "atelier-stop-failures").exists())

    def test_post_commit_hook_real_git_commit_runs_once_and_prevents_recursion(self):
        import shutil
        import stat
        import subprocess
        import sys

        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp)
            subprocess.run(["git", "init", "-q"], cwd=repo, check=True)
            subprocess.run(["git", "config", "user.email", "test@example.invalid"], cwd=repo, check=True)
            subprocess.run(["git", "config", "user.name", "Test"], cwd=repo, check=True)
            subprocess.run(["git", "config", "core.hooksPath", ".githooks"], cwd=repo, check=True)
            (repo / ".githooks").mkdir()
            (repo / "scripts").mkdir()
            shutil.copy2(REPO_ROOT / ".githooks" / "post-commit", repo / ".githooks" / "post-commit")
            (repo / ".githooks" / "post-commit").chmod(0o755)
            (repo / "README.md").write_text("init\n")
            subprocess.run(["git", "add", "README.md", ".githooks"], cwd=repo, check=True)
            subprocess.run(["git", "commit", "-qm", "init"], cwd=repo, check=True)
            (repo / "runs.log").write_text("")

            # 模拟 iterate_release.py --commit 会生成一次嵌套 release 提交；环境变量防重入应保证只跑 1 次。
            (repo / "scripts" / "iterate_release.py").write_text(
                "import os, subprocess, sys\n"
                "from pathlib import Path\n"
                "root = Path(__file__).resolve().parents[1]\n"
                "with open(root / 'runs.log', 'a') as f: f.write('ran\\n')\n"
                "(root / 'RELEASE.json').write_text('{}\\n')\n"
                "subprocess.run(['git', 'add', 'RELEASE.json'], cwd=str(root), check=True)\n"
                "env = dict(os.environ, ATELIER_RELEASE_HOOK_DISABLE='1')\n"
                "subprocess.run(['git', 'commit', '--only', '-q', '-m', 'chore(release): test', '--', 'RELEASE.json'], cwd=str(root), check=True, env=env)\n"
            )
            subprocess.run(["git", "add", "scripts/iterate_release.py"], cwd=repo, check=True)
            subprocess.run(["git", "commit", "-qm", "feat: code change"], cwd=repo, check=True)
            runs = (repo / "runs.log").read_text().splitlines()
            self.assertEqual(len(runs), 1, f"期望钩子只打包 1 次且无递归，实际 {runs}")
            log = subprocess.run(["git", "log", "--pretty=%s", "-n", "3"], cwd=repo, capture_output=True, text=True, check=True).stdout.splitlines()
            self.assertEqual(log, ["chore(release): test", "feat: code change", "init"])
            status = subprocess.run(["git", "status", "--porcelain"], cwd=repo, capture_output=True, text=True, check=True).stdout.strip()
            self.assertEqual(status, "?? runs.log")


if __name__ == "__main__":
    unittest.main()
