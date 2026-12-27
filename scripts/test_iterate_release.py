#!/usr/bin/env python3
"""Unit tests for release version bumping, fingerprinting and status cleanup logic."""
from __future__ import annotations

import json
from pathlib import Path
import tempfile
import unittest

from iterate_release import apply_version, bump_version, compute_source_sha256, release_status, sha256_file


class ReleaseHelpersTest(unittest.TestCase):
    def make_fake_repo(self, root: Path) -> Path:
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

    def test_fingerprint_ignores_version_bump_but_detects_code_change(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo = self.make_fake_repo(Path(tmp))
            before = compute_source_sha256(repo)
            apply_version(repo, "0.2.0")
            self.assertEqual(compute_source_sha256(repo), before, "纯版本号升级不应让源码指纹失效")
            # Cargo 依赖版本仍受指纹监控。
            cargo = repo / "atelier-mac" / "src-tauri" / "Cargo.toml"
            cargo.write_text(cargo.read_text().replace('serde = "1"', 'serde = "2"'))
            self.assertNotEqual(compute_source_sha256(repo), before)
            fp2 = compute_source_sha256(repo)
            (repo / "atelier-mac" / "src" / "main.ts").write_text("console.log('v2')")
            self.assertNotEqual(compute_source_sha256(repo), fp2)

    def test_release_status_catches_stale_top_level_zip(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            repo = self.make_fake_repo(root)
            out = root / "out"
            out.mkdir()
            apply_version(repo, "0.2.0")
            # 放置当前版本记录，但缺产物 -> 需要发布
            state = {"version": "0.2.0", "sourceSha256": compute_source_sha256(repo)}
            (repo / "RELEASE.json").write_text(json.dumps(state))
            self.assertTrue(release_status(repo, out))
            # 伪造顶层当前 app/zip/README/SHA 及一个旧版本 zip，检查能识别旧 zip 残留
            import plistlib
            (out / "Atelier.app" / "Contents").mkdir(parents=True)
            (out / "Atelier.app" / "Contents" / "Info.plist").write_bytes(plistlib.dumps({"CFBundleShortVersionString": "0.2.0"}))
            (out / "Atelier-0.2.0-macos-arm64.zip").write_bytes(b"fake-current")
            (out / "SHA256SUMS").write_text(f"{sha256_file(out / 'Atelier-0.2.0-macos-arm64.zip')}  Atelier-0.2.0-macos-arm64.zip\n")
            # 在非 arm64 机器上 platform.machine() 不同，直接确认 contains 旧包名时 reason 包含它（arm64 环境完整走）。
            (out / "Atelier-0.1.0-macos-arm64-test.zip").write_bytes(b"old")
            reasons = release_status(repo, out)
            joined = " ".join(reasons)
            self.assertIn("Atelier-0.1.0-macos-arm64-test.zip", joined)


if __name__ == "__main__":
    unittest.main()
