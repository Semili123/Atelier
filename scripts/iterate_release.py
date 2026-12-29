#!/usr/bin/env python3
"""Atelier 统一版本迭代、打包与旧版清理入口（模型 / Agent 无关）。

当前默认发布目标为方案 B 原生 macOS 版（`native-macos/`，AppKit/SwiftUI，无 WKWebView）；
旧 Tauri 版源码仍保留在仓库中，可用 `--target tauri` 走旧打包链路。

默认 `--bump auto`：
  - 发布目标从 tauri 切换为 native 时自动升 minor；
  - 同一目标下源码/运行配置相对上次发布（RELEASE.json）有变化：自动升 patch；
  - 代码未变但产物缺失或存在旧版残留：保持当前版本，重新打包并清理；
  - 一切已是最新且无残留：直接退出，不重复构建、不重复升版本。

产物位置（默认 `Atelier/` 主文件夹）：
  Atelier.app、Atelier-<version>-macos-<arch>.zip、README.md、SHA256SUMS。
清理策略：新包通过编译、自检、codesign 与 zip 解压复验后才替换顶层 Atelier.app；
旧 zip 移入 `archive/`，默认最多保留 1 个历史回滚包（`--keep-archives 0` 可完全不保留）；
打包成功后清理 `native-macos/build/` 开发产物与 `source/releases/Atelier-*` 旧中间目录。
绝不触碰用户数据与钥匙串。
"""
from __future__ import annotations

import argparse
import datetime as dt
import fcntl
import hashlib
import json
import os
from pathlib import Path
import platform
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
from typing import Any


REPO_ROOT = Path(__file__).resolve().parents[1]
MAC_DIR = REPO_ROOT / "atelier-mac"
NATIVE_DIR = REPO_ROOT / "native-macos"
DEFAULT_OUTPUT_DIR = REPO_ROOT.parent

TARGET_NATIVE = "native"
TARGET_TAURI = "tauri"
DEFAULT_TARGET = TARGET_NATIVE

# Native（默认目标）
REL_NATIVE_VERSION = "native-macos/VERSION"
NATIVE_RUNTIME_DIRS = ["native-macos/Sources", "native-macos/Resources"]
NATIVE_RUNTIME_FILES = [
    "native-macos/Package.swift",
    "native-macos/scripts/build_app.sh",
    REL_NATIVE_VERSION,
    "atelier-mac/src-tauri/icons/icon.icns",
]

# Legacy Tauri 目标
REL_PKG_JSON = "atelier-mac/package.json"
REL_PKG_LOCK = "atelier-mac/package-lock.json"
REL_TAURI_CONF = "atelier-mac/src-tauri/tauri.conf.json"
REL_CARGO_TOML = "atelier-mac/src-tauri/Cargo.toml"
REL_CARGO_LOCK = "atelier-mac/src-tauri/Cargo.lock"
REL_STATE = "RELEASE.json"
TAURI_VERSION_REL_FILES = [REL_PKG_JSON, REL_PKG_LOCK, REL_TAURI_CONF, REL_CARGO_TOML, REL_CARGO_LOCK, REL_STATE]
NATIVE_VERSION_REL_FILES = [REL_NATIVE_VERSION, REL_STATE]
TAURI_RUNTIME_DIRS = ["atelier-core/src", "atelier-mac/src", "atelier-mac/src-tauri/src"]
TAURI_RUNTIME_FILES = [
    "atelier-mac/index.html",
    REL_PKG_JSON,
    REL_CARGO_TOML,
    REL_TAURI_CONF,
]
VERSION_RE = re.compile(r"^\d+\.\d+\.\d+$")


def log(message: str) -> None:
    print(f"[iterate-release] {message}", flush=True)


def run(cmd: list[str], cwd: Path, env: dict[str, str] | None = None) -> None:
    subprocess.run(cmd, cwd=str(cwd), env=env, check=True)


def capture(cmd: list[str], cwd: Path) -> str:
    return subprocess.run(cmd, cwd=str(cwd), capture_output=True, text=True, check=True).stdout.strip()


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def read_json(path: Path) -> dict[str, Any]:
    return json.loads(path.read_text(encoding="utf-8"))


def write_json(path: Path, data: dict[str, Any]) -> None:
    path.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def parse_version(version: str) -> tuple[int, int, int]:
    if not VERSION_RE.match(version):
        raise ValueError(f"版本号必须是 X.Y.Z 三段数字：{version!r}")
    major, minor, patch = version.split(".")
    return int(major), int(minor), int(patch)


def bump_version(current: str, kind: str) -> str:
    major, minor, patch = parse_version(current)
    if kind == "major":
        return f"{major + 1}.0.0"
    if kind == "minor":
        return f"{major}.{minor + 1}.0"
    if kind == "patch":
        return f"{major}.{minor}.{patch + 1}"
    if kind in ("none", "auto"):
        return current
    raise ValueError(f"不支持的 bump 类型：{kind}")


def version_files(target: str) -> list[str]:
    return NATIVE_VERSION_REL_FILES if target == TARGET_NATIVE else TAURI_VERSION_REL_FILES


def state_target(state: dict[str, Any] | None) -> str | None:
    if not state:
        return None
    return str(state.get("target") or TARGET_TAURI)


def current_version(repo_root: Path = REPO_ROOT, target: str = DEFAULT_TARGET) -> str:
    if target == TARGET_NATIVE:
        p = repo_root / REL_NATIVE_VERSION
        if not p.is_file():
            return "0.0.0"
        return p.read_text(encoding="utf-8").strip()
    return str(read_json(repo_root / REL_PKG_JSON)["version"])


def _normalize_tauri_source(rel: str, raw: bytes) -> bytes:
    if rel in (REL_PKG_JSON, REL_TAURI_CONF):
        obj = json.loads(raw.decode("utf-8"))
        obj["version"] = ""
        return json.dumps(obj, sort_keys=True, ensure_ascii=False).encode("utf-8")
    if rel == REL_CARGO_TOML:
        text = raw.decode("utf-8")
        # Normalize only [package]'s own version field, never dependency versions.
        m = re.search(r"(?ms)^\[package\]\s*\n(.*?)(?=^\[|\Z)", text)
        if m:
            section = re.sub(r'(?m)^version\s*=\s*"[^"]*"', 'version = ""', m.group(1), count=1)
            text = text[:m.start(1)] + section + text[m.end(1):]
        return text.encode("utf-8")
    return raw


def _normalize_source(rel: str, raw: bytes, target: str = DEFAULT_TARGET) -> bytes:
    if target == TARGET_NATIVE:
        # VERSION 是纯版本号文件，升版本不应让源码指纹失效。
        if rel == REL_NATIVE_VERSION:
            return b""
        return raw
    return _normalize_tauri_source(rel, raw)


def compute_source_sha256(repo_root: Path = REPO_ROOT, target: str = DEFAULT_TARGET) -> str:
    dirs = NATIVE_RUNTIME_DIRS if target == TARGET_NATIVE else TAURI_RUNTIME_DIRS
    files = NATIVE_RUNTIME_FILES if target == TARGET_NATIVE else TAURI_RUNTIME_FILES
    paths: set[Path] = set()
    for rel_dir in dirs:
        base = repo_root / rel_dir
        if base.is_dir():
            for p in base.rglob("*"):
                if p.is_file():
                    paths.add(p)
    for rel_file in files:
        p = repo_root / rel_file
        if p.is_file():
            paths.add(p)
    h = hashlib.sha256()
    for p in sorted(paths, key=lambda item: item.relative_to(repo_root).as_posix()):
        rel = p.relative_to(repo_root).as_posix()
        h.update(rel.encode("utf-8") + b"\0")
        h.update(sha256_bytes(_normalize_source(rel, p.read_bytes(), target)).encode("ascii") + b"\n")
    return h.hexdigest()


def apply_tauri_version(repo_root: Path, version: str) -> None:
    pkg_path = repo_root / REL_PKG_JSON
    pkg = read_json(pkg_path)
    pkg["version"] = version
    write_json(pkg_path, pkg)

    lock_path = repo_root / REL_PKG_LOCK
    lock = read_json(lock_path)
    lock["version"] = version
    if "" in lock.get("packages", {}):
        lock["packages"][""]["version"] = version
    write_json(lock_path, lock)

    conf_path = repo_root / REL_TAURI_CONF
    conf = read_json(conf_path)
    conf["version"] = version
    write_json(conf_path, conf)

    cargo_toml = repo_root / REL_CARGO_TOML
    text = cargo_toml.read_text(encoding="utf-8")
    m = re.search(r"(?ms)^\[package\]\s*\n(.*?)(?=^\[|\Z)", text)
    if not m:
        raise RuntimeError("Cargo.toml 缺少 [package] 段")
    section, count = re.subn(r'(?m)^version\s*=\s*"[^"]*"', f'version = "{version}"', m.group(1), count=1)
    if count != 1:
        raise RuntimeError("未能在 [package] 中定位 version 字段")
    cargo_toml.write_text(text[:m.start(1)] + section + text[m.end(1):], encoding="utf-8")

    cargo_lock = repo_root / REL_CARGO_LOCK
    lock_text = cargo_lock.read_text(encoding="utf-8")
    pattern = r'(\[\[package\]\]\nname = "atelier-mac"\nversion = ")[^"]+(")'
    lock_text, count = re.subn(pattern, lambda mm: mm.group(1) + version + mm.group(2), lock_text, count=1)
    if count != 1:
        raise RuntimeError("Cargo.lock 中未找到 atelier-mac 包版本条目")
    cargo_lock.write_text(lock_text, encoding="utf-8")


def apply_version(repo_root: Path, version: str, target: str = DEFAULT_TARGET) -> None:
    parse_version(version)
    if target == TARGET_NATIVE:
        (repo_root / REL_NATIVE_VERSION).write_text(version + "\n", encoding="utf-8")
        return
    apply_tauri_version(repo_root, version)


def artifact_name(version: str, arch: str) -> str:
    return f"Atelier-{version}-macos-{arch}.zip"


def verify_sha256sums(folder: Path) -> bool:
    sums_file = folder / "SHA256SUMS"
    if not sums_file.is_file():
        return False
    try:
        for line in sums_file.read_text(encoding="utf-8").splitlines():
            if not line.strip():
                continue
            digest, name = line.split(None, 1)
            target = folder / name.strip().lstrip("*")
            if not target.is_file() or sha256_file(target) != digest:
                return False
        return True
    except Exception:
        return False


def app_version(app_bundle: Path) -> str | None:
    info_path = app_bundle / "Contents" / "Info.plist"
    if not info_path.is_file():
        return None
    with info_path.open("rb") as f:
        info = plistlib.load(f)
    value = info.get("CFBundleShortVersionString") or info.get("CFBundleVersion")
    return str(value) if value is not None else None


def release_status(repo_root: Path = REPO_ROOT, output_dir: Path = DEFAULT_OUTPUT_DIR, target: str = DEFAULT_TARGET) -> list[str]:
    """返回尚未完成迭代/清理的原因列表；空列表表示已完成。"""
    reasons: list[str] = []
    state_path = repo_root / REL_STATE
    state = read_json(state_path) if state_path.is_file() else None
    ver = current_version(repo_root, target)
    arch = platform.machine()

    if not state:
        reasons.append("缺少 RELEASE.json 发布记录")
    else:
        prev_target = state_target(state)
        if prev_target != target:
            reasons.append(f"发布目标已从 {prev_target} 切换为 {target}")
        if state.get("version") != ver:
            reasons.append(f"版本号 {ver} 与发布记录 {state.get('version')} 不一致")
        if state.get("sourceSha256") != compute_source_sha256(repo_root, target):
            reasons.append("运行源码或依赖/构建配置相对上次打包已变化")

    app = output_dir / "Atelier.app"
    zip_name = artifact_name(ver, arch)
    zip_path = output_dir / zip_name
    if not app.is_dir():
        reasons.append(f"{output_dir} 下缺少当前 Atelier.app")
    elif app_version(app) != ver:
        reasons.append(f"顶层 Atelier.app 内部版本 {app_version(app)} 与源码版本 {ver} 不一致")
    if not zip_path.is_file():
        reasons.append(f"缺少当前版本压缩包 {zip_name}")
    elif not verify_sha256sums(output_dir):
        reasons.append("SHA256SUMS 缺失或与当前 zip 不匹配")

    extra_zips = sorted(p.name for p in output_dir.glob("Atelier-*.zip") if p.name != zip_name)
    if extra_zips:
        reasons.append(f"主文件夹残留旧版本压缩包：{', '.join(extra_zips)}")
    releases_root = repo_root / "releases"
    if releases_root.is_dir():
        stale_dirs = sorted(p.name for p in releases_root.glob("Atelier-*") if p.is_dir())
        if stale_dirs:
            reasons.append(f"残留旧中间发布目录：{', '.join(stale_dirs)}")
    return reasons


def write_readme(path: Path, version: str, arch: str, source_commit: str, target: str = DEFAULT_TARGET) -> None:
    stamp = dt.datetime.now().astimezone().strftime("%Y-%m-%d %H:%M %Z")
    if target == TARGET_NATIVE:
        path.write_text(f"""# 灯下 Fablewick {version} macOS {arch}

灯下（Fablewick）的纯 AppKit / SwiftUI 原生版（无 WKWebView，不依赖 Tauri 网页壳）。**本项目开源、仅面向 macOS（不跨平台）、永久免费**（许可证见仓库根目录 `LICENSE`，MIT）。应用与图标已完成品牌升级；为保持数据目录（`com.atelier.mac`）、API Key 与自动升级链路连续，技术包名仍沿用 `Atelier.app` 与 `Atelier-<版本>-macos-{arch}.zip`。本包由统一迭代发布脚本生成于 {stamp}，对应 Git 提交 `{source_commit}`。

## 当前能力
- 三栏原生界面：左侧「人物卡 + 游玩会话」统一侧栏，中栏「对话 / 画廊」与输入区，右栏「酒馆状态 / 本局设置 / 提示词诊断 / 人物卡详情」；`⌘,` 设置窗口升级为左侧分组导航 + 卡片化排版（模型与 API、提示词预设、世界书与记忆、外观与阅读、扩展与语音、数据与备份）
- 灯下动效与按钮规范：短弹簧按压、悬停提亮、页签滑动下划线、面板显隐、画廊卡片悬停抬升、输入框聚焦暖光；流式正文刷新与贴底滚动提速到约 60fps；primary / secondary / soft / ghost / danger 五类按钮与四档尺寸，自动遵循系统「减弱动态效果」
- 会话与数据安全：新建/分支/重命名/归档/删除、消息编辑/删除/从此分支、时间线检查点回滚/撤销、自动备份保留 5 份、备份包导出/导入、分片外部修改 mtime 保护
- 模型与 API：参考主流 Agent 工具的自定义提供商界面，内置提供商模板、连接配置、API Key 显示/隐藏、模型搜索、全部/显示/隐藏筛选、批量显示隐藏与获取模型/测试连接
- 提示词与世界书对齐 SillyTavern / dsh-tavern：提示词块 `identifier` 与 `prompt_order`、`main / worldInfoBefore / charDescription / worldInfoAfter / dialogueExamples / chatHistory / jailbreak` 标记装配、注入位置与深度、酒馆预设 JSON 导入导出；世界书扫描深度/预算/条目上限、位置 0-7、次关键词/selectiveLogic、概率、分组权重、递归保护、Sticky/Cooldown/Delay、触发类型，独立世界书管理与会话绑定、酒馆 World Info JSON 导入导出
- 记忆与 RAG：会话记忆总结、事实提取、记忆簿管理、本地 384 维向量索引、RAG 文档召回与重建（已合并至「世界书与记忆」）
- 卡片、群聊与扩展：角色卡可视化编辑、PNG/JSON 导入导出、卡片体检、AI 改卡；多角色群聊、@点名与轮流发言；SillyTavern 正则导入导出、JavaScriptCore 本地扩展
- 本地离线 TTS：本机 macOS 系统语音，或导入本地 TTS 模型（Piper ONNX 本地进程、GPT-SoVITS 本地 HTTP、本地 OpenAI 兼容 `/audio/speech` 服务及 manifest 识别），支持模型管理、语速与测试朗读；已移除旧远程 TTS、提示词诊断重复入口等冗余功能
- 对话与画廊：OpenAI 兼容 / Anthropic / Ollama 流式与非流式、思考等级、多版本切换、API AI 绘画与画廊（画风/反向词/重绘替换/导出原图）
- 品牌：灯下（Fablewick）—— 灯焰、书页与灯弧组成的新图标，全界面暖琥珀强调色与原生材质

## 使用
解压后将 `Atelier.app` 拖入“应用程序”（系统显示名称为「灯下」）。这是未公证的本地开发版（ad-hoc 签名，SHA-256 与 codesign 校验见 `SHA256SUMS`），首次打开请右键选择“打开”。首次使用请在「设置 → 模型与 API」中配置通道并填入 API Key。

## 从源码构建（macOS 14+，Apple Silicon）
```bash
cd source/native-macos
swift build -c release          # 或 ./scripts/build_app.sh 生成并签名 build/AtelierNative.app
```
本仓库无第三方 Swift 依赖，只用系统框架（AppKit / SwiftUI / JavaScriptCore 等）。

## 已知限制与规划
- 仅支持 macOS（Apple Silicon，arm64），不做跨平台；永久免费，无付费档。
- 安装包为 ad-hoc 签名、未公证，首次打开需右键「打开」。
- 尚未实现：语音输入（STT）、Live2D 虚拟形象（最低优先级）、插件 `modelCall` 宿主 op（可选）；旧 Tauri 的 state 备份格式需先在旧版导入后重新导出原生备份包。

## 版本与清理规则
主文件夹只保留当前版本；旧压缩包自动归档到 `archive/` 并限制保留数量，旧中间发布目录与开发构建副本自动清理。数据目录（用户聊天与配置）不受清理影响。
""", encoding="utf-8")
        return

    path.write_text(f"""# Atelier {version} macOS {arch}

本地优先的 macOS 角色聊天客户端（Tauri 2）。本包由统一迭代发布脚本生成于 {stamp}，对应 Git 提交 `{source_commit}`。

## 能力概览
- 角色卡 V2/V3 无损导入导出、世界书（关键词 + 向量召回 + 触发诊断）、分支对话树、剧情时间线回滚、记忆与本地 RAG
- SillyTavern 正则与聊天记录导入导出、跨角色移动会话、全局消息搜索跳转、多角色群聊
- OpenAI 兼容、Anthropic、Ollama、KoboldAI/KoboldCpp 流式接口，API Key 通过原生 SecItem API 写入 macOS 钥匙串
- 严格 CSP 与 QuickJS WASM 隔离扩展沙盒（默认最小权限），禁用远程脚本与 JS eval
- 叙事工坊（对标 DSH Tavern 第三批）：剧情罗盘多路线推演与盲盒分叉试玩、故事导演 Guide 队列与脑暴、本地确定性 AI 检定骰子、相关度召回事实记忆簿
- 表现与生态（第四批）：OpenAI 兼容 API TTS 角色配音（分段预取与角色音色路由）、API AI 配图与分支画廊（图片存媒体分片、排除出模型上下文）、AI 改卡工作台与角色卡体检（白名单局部 Patch + 自动版本快照）

## 使用
解压后将 `Atelier.app` 拖入“应用程序”。这是未公证的开发测试版（ad-hoc 签名，SHA-256 与 codesign 校验见 `SHA256SUMS`），首次打开请右键选择“打开”。若首次读取旧版测试包写入的 API Key 时弹出钥匙串访问授权，请选择“始终允许”。

## 版本与清理规则
主文件夹只保留当前版本；旧压缩包自动归档到 `archive/` 并限制保留数量，旧中间发布目录自动删除。数据目录（用户聊天与配置）不受清理影响。
""", encoding="utf-8")


def ensure_hooks_config(repo_root: Path) -> None:
    hooks = repo_root / ".githooks"
    if not hooks.is_dir():
        return
    for p in hooks.iterdir():
        if p.is_file() and not p.name.endswith(".sample"):
            p.chmod(p.stat().st_mode | 0o111)
    try:
        existing = capture(["git", "config", "--get", "core.hooksPath"], repo_root)
    except subprocess.CalledProcessError:
        existing = ""
    if not existing:
        run(["git", "config", "core.hooksPath", ".githooks"], repo_root)
        log("已自动启用 Git hooks：core.hooksPath=.githooks")
    elif existing != ".githooks":
        log(f"提示：仓库 core.hooksPath 当前为 {existing}（未强制覆盖 .githooks）")


def ensure_current_artifact_clean(repo_root: Path, output_dir: Path) -> None:
    """轻量清理：清掉残留目录与归档超量文件。"""
    archive_dir = output_dir / "archive"
    archive_dir.mkdir(parents=True, exist_ok=True)
    releases_root = repo_root / "releases"
    if releases_root.is_dir():
        for p in releases_root.glob("Atelier-*"):
            if p.is_dir():
                shutil.rmtree(p)
        try:
            releases_root.rmdir()
        except OSError:
            pass


def install_staged_outputs(
    stage: Path,
    stage_app: Path,
    stage_zip: Path,
    output_dir: Path,
    repo_root: Path,
    zip_name: str,
    keep_archives: int,
) -> None:
    """新包全部验证通过后，才归档旧 zip、替换顶层 App 并清理旧目录。"""
    archive_dir = output_dir / "archive"
    archive_dir.mkdir(parents=True, exist_ok=True)
    for old_zip in sorted(output_dir.glob("Atelier-*.zip")):
        if old_zip.name == zip_name:
            continue
        target = archive_dir / old_zip.name
        if target.exists():
            suffix = dt.datetime.now().strftime("%Y%m%d%H%M%S")
            target = archive_dir / f"{old_zip.stem}-{suffix}{old_zip.suffix}"
        shutil.move(str(old_zip), str(target))
        log(f"旧 zip 已归档：archive/{target.name}")

    archives = sorted(archive_dir.glob("Atelier-*.zip"), key=lambda p: p.stat().st_mtime, reverse=True)
    for stale in archives[max(0, keep_archives):]:
        stale.unlink()
        log(f"超出保留数量，清理旧归档：archive/{stale.name}")

    dest_app = output_dir / "Atelier.app"
    quarantine_app = stage / "_previous_Atelier.app"
    had_old_app = dest_app.exists()
    if had_old_app:
        os.replace(dest_app, quarantine_app)
    try:
        os.replace(stage_app, dest_app)
        for fname in (zip_name, "README.md", "SHA256SUMS"):
            os.replace(stage / fname, output_dir / fname)
    except Exception:
        if had_old_app and quarantine_app.exists() and not dest_app.exists():
            os.replace(quarantine_app, dest_app)
        raise

    # 顶层残留的非当前命名 zip 一律移除（已在上方循环归档过 Atelier-*.zip）。
    for leftover in output_dir.glob("Atelier-*.zip"):
        if leftover.name != zip_name:
            leftover.unlink()

    ensure_current_artifact_clean(repo_root, output_dir)


def build_and_package_native(repo_root: Path, output_dir: Path, version: str, keep_archives: int) -> dict[str, Any]:
    arch = platform.machine()
    source_commit = capture(["git", "rev-parse", "HEAD"], repo_root) if (repo_root / ".git").exists() else "no-git"
    fingerprint = compute_source_sha256(repo_root, TARGET_NATIVE)
    native_dir = repo_root / "native-macos"

    log(f"1/5 原生 Swift release 编译、自检（SELF-TEST）与 ad-hoc 签名… v{version}")
    env = dict(os.environ)
    env["ATELIER_NATIVE_VERSION"] = version
    run(["./scripts/build_app.sh"], cwd=native_dir, env=env)

    bundle_app = native_dir / "build" / "AtelierNative.app"
    if not bundle_app.is_dir():
        raise RuntimeError(f"原生构建未产出 {bundle_app}")
    if app_version(bundle_app) != version:
        raise RuntimeError(f"构建产物 Info.plist 版本 {app_version(bundle_app)} 与目标 {version} 不一致")
    run(["codesign", "--verify", "--deep", "--strict", str(bundle_app)], cwd=repo_root)

    log("2/5 组装 Atelier.app 并做 codesign 与 zip 解压后的可执行文件哈希复验…")
    output_dir.mkdir(parents=True, exist_ok=True)
    zip_name = artifact_name(version, arch)
    with tempfile.TemporaryDirectory(prefix=".release-staging-", dir=str(output_dir)) as tmp:
        stage = Path(tmp)
        stage_app = stage / "Atelier.app"
        run(["ditto", str(bundle_app), str(stage_app)], cwd=stage)
        run(["codesign", "--verify", "--deep", "--strict", str(stage_app)], cwd=stage)
        stage_zip = stage / zip_name
        run(["ditto", "-c", "-k", "--sequesterRsrc", "--keepParent", str(stage_app), str(stage_zip)], cwd=stage)

        verify_extract = stage / "verify_extract"
        run(["ditto", "-x", "-k", str(stage_zip), str(verify_extract)], cwd=stage)
        extracted_app = verify_extract / "Atelier.app"
        run(["codesign", "--verify", "--deep", "--strict", str(extracted_app)], cwd=stage)
        orig_bin = sha256_file(stage_app / "Contents" / "MacOS" / "AtelierNative")
        extracted_bin = sha256_file(extracted_app / "Contents" / "MacOS" / "AtelierNative")
        if orig_bin != extracted_bin:
            raise RuntimeError("zip 解压后的可执行文件哈希与原包不一致，已中止且未清理旧包")

        log("3/5 写入 README 与 SHA256SUMS 并校验…")
        write_readme(stage / "README.md", version, arch, source_commit, TARGET_NATIVE)
        (stage / "SHA256SUMS").write_text(f"{sha256_file(stage_zip)}  {zip_name}\n", encoding="utf-8")
        run(["shasum", "-a", "256", "-c", "SHA256SUMS"], cwd=stage)

        log("4/5 替换顶层产物、归档并清理超量旧版本…")
        install_staged_outputs(stage, stage_app, stage_zip, output_dir, repo_root, zip_name, keep_archives)

    # 开发构建副本已被顶层 Atelier.app 取代，清除避免磁盘上残留旧版本 .app。
    shutil.rmtree(native_dir / "build", ignore_errors=True)

    state = {
        "schema": 1,
        "target": TARGET_NATIVE,
        "version": version,
        "arch": arch,
        "artifact": zip_name,
        "sourceSha256": fingerprint,
        "sourceCommit": source_commit,
        "packagedAt": dt.datetime.now().astimezone().isoformat(timespec="seconds"),
        "keepArchives": keep_archives,
    }
    write_json(repo_root / REL_STATE, state)
    log(f"5/5 已写入 RELEASE.json，顶层目录只保留原生 v{version}，旧归档最多保留 {keep_archives} 个。")
    return state


def build_and_package_tauri(repo_root: Path, output_dir: Path, version: str, keep_archives: int, skip_web_check: bool) -> dict[str, Any]:
    arch = platform.machine()
    source_commit = capture(["git", "rev-parse", "HEAD"], repo_root) if (repo_root / ".git").exists() else "no-git"
    fingerprint = compute_source_sha256(repo_root, TARGET_TAURI)

    log(f"1/5 全量校验（tsc、前端测试、Rust 测试）… v{version}")
    run(["sh", "scripts/verify.sh"], cwd=repo_root)

    log("2/5 清理前端 dist 并执行 Tauri release 构建…")
    shutil.rmtree(MAC_DIR / "dist", ignore_errors=True)
    run(["npm", "run", "build:tauri"], cwd=MAC_DIR)

    bundle_app = MAC_DIR / "src-tauri" / "target" / "release" / "bundle" / "macos" / "Atelier.app"
    if not bundle_app.is_dir():
        raise RuntimeError(f"Tauri 构建未产出 {bundle_app}")
    if app_version(bundle_app) != version:
        raise RuntimeError(f"构建产物 Info.plist 版本 {app_version(bundle_app)} 与目标 {version} 不一致")
    run(["codesign", "--verify", "--deep", "--strict", str(bundle_app)], cwd=repo_root)

    if not skip_web_check:
        log("3/5 在真实 WKWebView 中验证 CSP + Worker + QuickJS WASM…")
        run(["python3", str(repo_root / "scripts" / "verify_web_sandbox.py")], cwd=repo_root)

    log("4/5 组装产物并做 zip 解压后 codesign 与哈希复验…")
    output_dir.mkdir(parents=True, exist_ok=True)
    zip_name = artifact_name(version, arch)
    with tempfile.TemporaryDirectory(prefix=".release-staging-", dir=str(output_dir)) as tmp:
        stage = Path(tmp)
        stage_app = stage / "Atelier.app"
        run(["ditto", str(bundle_app), str(stage_app)], cwd=stage)
        run(["codesign", "--verify", "--deep", "--strict", str(stage_app)], cwd=stage)
        stage_zip = stage / zip_name
        run(["ditto", "-c", "-k", "--sequesterRsrc", "--keepParent", str(stage_app), str(stage_zip)], cwd=stage)

        verify_extract = stage / "verify_extract"
        run(["ditto", "-x", "-k", str(stage_zip), str(verify_extract)], cwd=stage)
        extracted_app = verify_extract / "Atelier.app"
        run(["codesign", "--verify", "--deep", "--strict", str(extracted_app)], cwd=stage)
        orig_bin = sha256_file(stage_app / "Contents" / "MacOS" / "atelier-mac")
        extracted_bin = sha256_file(extracted_app / "Contents" / "MacOS" / "atelier-mac")
        if orig_bin != extracted_bin:
            raise RuntimeError("zip 解压后的可执行文件哈希与原包不一致，已中止且未清理旧包")

        write_readme(stage / "README.md", version, arch, source_commit, TARGET_TAURI)
        (stage / "SHA256SUMS").write_text(f"{sha256_file(stage_zip)}  {zip_name}\n", encoding="utf-8")
        run(["shasum", "-a", "256", "-c", "SHA256SUMS"], cwd=stage)

        install_staged_outputs(stage, stage_app, stage_zip, output_dir, repo_root, zip_name, keep_archives)

    state = {
        "schema": 1,
        "target": TARGET_TAURI,
        "version": version,
        "arch": arch,
        "artifact": zip_name,
        "sourceSha256": fingerprint,
        "sourceCommit": source_commit,
        "packagedAt": dt.datetime.now().astimezone().isoformat(timespec="seconds"),
        "keepArchives": keep_archives,
    }
    write_json(repo_root / REL_STATE, state)
    log(f"5/5 已写入 RELEASE.json，顶层目录只保留 Tauri v{version}，旧归档最多保留 {keep_archives} 个。")
    return state


def build_and_package(
    repo_root: Path,
    output_dir: Path,
    version: str,
    keep_archives: int,
    skip_web_check: bool,
    target: str = DEFAULT_TARGET,
) -> dict[str, Any]:
    if target == TARGET_NATIVE:
        return build_and_package_native(repo_root, output_dir, version, keep_archives)
    return build_and_package_tauri(repo_root, output_dir, version, keep_archives, skip_web_check)


def commit_release_metadata(repo_root: Path, version: str, target: str = DEFAULT_TARGET) -> bool:
    if not (repo_root / ".git").exists():
        return False
    env = dict(os.environ, ATELIER_RELEASE_HOOK_DISABLE="1")
    rel_files = version_files(target)
    try:
        subprocess.run(["git", "add", "--", *rel_files], cwd=str(repo_root), env=env, check=True)
        subprocess.run(
            ["git", "commit", "--only", "-q", "-m", f"chore(release): v{version}", "--", *rel_files],
            cwd=str(repo_root), env=env, check=True,
        )
        log(f"已生成独立发布提交：chore(release): v{version}")
        return True
    except subprocess.CalledProcessError as exc:
        log(f"警告：产物已更新，但版本元数据自动提交失败（exit {exc.returncode}），请手动检查 git status。")
        return False


def git_snapshot(repo_root: Path, target: str = DEFAULT_TARGET) -> dict[str, bytes | None]:
    snap: dict[str, bytes | None] = {}
    for rel in version_files(target):
        p = repo_root / rel
        snap[rel] = p.read_bytes() if p.is_file() else None
    return snap


def restore_snapshot(repo_root: Path, snap: dict[str, bytes | None]) -> None:
    for rel, data in snap.items():
        p = repo_root / rel
        if data is None:
            if p.exists():
                p.unlink()
        else:
            p.write_bytes(data)


def ensure_git_identity(repo_root: Path) -> None:
    if not (repo_root / ".git").exists():
        return
    try:
        capture(["git", "config", "user.name"], repo_root)
    except subprocess.CalledProcessError:
        run(["git", "config", "user.name", "Lew"], repo_root)
    try:
        capture(["git", "config", "user.email"], repo_root)
    except subprocess.CalledProcessError:
        run(["git", "config", "user.email", "lew@localhost"], repo_root)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--target", choices=[TARGET_NATIVE, TARGET_TAURI], default=DEFAULT_TARGET,
                        help="发布目标：native（默认，AppKit/SwiftUI）或 tauri（旧版遗留链路）")
    parser.add_argument("--bump", choices=["auto", "patch", "minor", "major", "none"], default="auto",
                        help="auto（默认）：目标切换自动升 minor、代码变化自动升 patch；显式值强制升级对应段")
    parser.add_argument("--version", help="显式指定 X.Y.Z（优先于 --bump）")
    parser.add_argument("--output-dir", type=Path, default=DEFAULT_OUTPUT_DIR, help="产物输出主文件夹（默认 Atelier/ 顶层）")
    parser.add_argument("--keep-archives", type=int, default=1, help="archive/ 最多保留的旧 zip 数（默认 1，设 0 则全清理）")
    parser.add_argument("--commit", action="store_true", help="打包成功后单独提交版本元数据与 RELEASE.json（绝不卷入其他暂存文件）")
    parser.add_argument("--no-commit", action="store_true", help="（默认行为）不自动 git commit，留给正常提交流程")
    parser.add_argument("--force", action="store_true", help="即使没有源码变化也强制重新打包")
    parser.add_argument("--skip-web-check", action="store_true", help="仅 Tauri 目标：跳过 WKWebView 实机 CSP 验证（不建议）")
    parser.add_argument("--from-hook", action="store_true", help="Git hook 调用标记（降低并发冲突噪音）")
    args = parser.parse_args()

    repo_root = REPO_ROOT
    target = args.target
    output_dir = args.output_dir.expanduser().resolve()
    if args.keep_archives < 0:
        parser.error("--keep-archives 不能为负数")

    # 非阻塞锁：另一个发布进程正在运行时，不并发写 target/版本文件。
    lock_path = repo_root / ".git" / "atelier-release.lock"
    if (repo_root / ".git").is_dir():
        lock_fd = lock_path.open("a+")
        try:
            fcntl.flock(lock_fd.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            log("已有另一个发布打包进程在运行，本次安全跳过（完成后即为最新）。")
            lock_fd.close()
            return 0
    else:
        lock_fd = None

    try:
        ensure_hooks_config(repo_root)
        reasons = release_status(repo_root, output_dir, target)
        explicit_bump = args.version is not None or args.bump in ("patch", "minor", "major")
        if not reasons and not args.force and not explicit_bump:
            log(f"v{current_version(repo_root, target)} 已是最新打包状态，顶层无过时产物，跳过构建。")
            return 0

        old_ver = current_version(repo_root, target)
        prev_state = read_json(repo_root / REL_STATE) if (repo_root / REL_STATE).is_file() else None
        target_changed = prev_state is not None and state_target(prev_state) != target
        code_changed = prev_state is None or prev_state.get("sourceSha256") != compute_source_sha256(repo_root, target)
        if args.version:
            new_ver = args.version
        elif args.bump == "auto":
            if target_changed:
                new_ver = bump_version(old_ver, "minor")
            else:
                new_ver = bump_version(old_ver, "patch") if code_changed else old_ver
        elif args.bump == "none":
            new_ver = old_ver
        else:
            new_ver = bump_version(old_ver, args.bump)
        parse_version(new_ver)

        log(f"开始发布流程（目标 {target}）：{old_ver} -> {new_ver}（原因：{'; '.join(reasons) if reasons else '显式指定重新发布'}）")
        snapshot = git_snapshot(repo_root, target)
        swapped_or_built = False
        try:
            apply_version(repo_root, new_ver, target)
            build_and_package(repo_root, output_dir, new_ver, args.keep_archives, args.skip_web_check, target)
            swapped_or_built = True
        except Exception as exc:
            if not swapped_or_built:
                restore_snapshot(repo_root, snapshot)
                log(f"发布失败（exit 1）：已回滚版本号与 RELEASE.json，顶层旧版本软件保持未动。错误：{exc}")
            else:
                log(f"发布失败（产物已部分落盘）：{exc}")
            return 1

        ensure_git_identity(repo_root)
        if args.commit and not args.no_commit:
            commit_release_metadata(repo_root, new_ver, target)
        log(f"完成：v{new_ver} 已放入 {output_dir}（Atelier.app 与 {artifact_name(new_ver, platform.machine())}）。")
        return 0
    finally:
        if lock_fd is not None:
            fcntl.flock(lock_fd.fileno(), fcntl.LOCK_UN)
            lock_fd.close()


if __name__ == "__main__":
    raise SystemExit(main())
