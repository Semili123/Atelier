//! macOS 原生组件桥接层（方案 A 主体内选择性吸收方案 B 的真原生控件）。
//! 当前原生替代面：
//! - NSVisualEffectView 窗口毛玻璃材质（Sidebar 等语义材质）
//! - 中文 NSMenu 原生菜单栏（含原生文本编辑 Edit 菜单）
//! - 原生 NSMenu 上下文菜单（popup_menu_at）
//! 设计约束：所有自定义菜单 ID 必须带 `app:` 或 `ctx:` 前缀，避免与 PredefinedMenuItem 冲突。

use std::collections::HashSet;

use serde::Deserialize;
use tauri::menu::{
    CheckMenuItem, IsMenuItem, Menu, MenuItem, PredefinedMenuItem, Submenu,
};
use tauri::window::{Effect, EffectState, EffectsBuilder};
use tauri::{App, AppHandle, Emitter, Manager, Runtime, WebviewWindow};

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ContextMenuItemSpec {
    #[serde(default)]
    pub id: String,
    #[serde(default)]
    pub label: String,
    pub enabled: Option<bool>,
    pub checked: Option<bool>,
    pub accelerator: Option<String>,
    pub separator: Option<bool>,
    #[serde(default)]
    pub predefined: Option<String>,
    pub items: Option<Vec<ContextMenuItemSpec>>,
}

/// 纯校验函数（可在非主线程单元测试中执行，不触碰 AppKit 对象）。
pub fn validate_menu_specs(specs: &[ContextMenuItemSpec]) -> Result<(), String> {
    let mut seen = HashSet::new();
    validate_menu_specs_inner(specs, &mut seen)
}

fn validate_menu_specs_inner(
    specs: &[ContextMenuItemSpec],
    seen: &mut HashSet<String>,
) -> Result<(), String> {
    for spec in specs {
        if spec.separator.unwrap_or(false) {
            continue;
        }
        if let Some(kind) = spec.predefined.as_deref() {
            if !matches!(kind, "copy" | "cut" | "paste" | "select-all" | "undo" | "redo") {
                return Err(format!("不支持的预定义菜单项：{kind}"));
            }
            continue;
        }
        let trimmed_id = spec.id.trim();
        if trimmed_id.is_empty() {
            return Err(format!("菜单项「{}」缺少 id", spec.label));
        }
        if !trimmed_id.starts_with("ctx:") && !trimmed_id.starts_with("app:") {
            return Err(format!("菜单项 id 必须带 app: 或 ctx: 前缀：{trimmed_id}"));
        }
        if spec.label.trim().is_empty() {
            return Err(format!("菜单项 {trimmed_id} 缺少标签"));
        }
        if !seen.insert(trimmed_id.to_string()) {
            return Err(format!("菜单项 id 重复：{trimmed_id}"));
        }
        if let Some(children) = &spec.items {
            validate_menu_specs_inner(children, seen)?;
        }
    }
    Ok(())
}

trait Appendable<R: Runtime> {
    fn append_item(&self, item: &dyn IsMenuItem<R>) -> tauri::Result<()>;
}

impl<R: Runtime> Appendable<R> for Menu<R> {
    fn append_item(&self, item: &dyn IsMenuItem<R>) -> tauri::Result<()> {
        self.append(item)
    }
}

impl<R: Runtime> Appendable<R> for Submenu<R> {
    fn append_item(&self, item: &dyn IsMenuItem<R>) -> tauri::Result<()> {
        self.append(item)
    }
}

fn append_specs<R: Runtime, M: Manager<R>, T: Appendable<R>>(
    target: &T,
    manager: &M,
    specs: &[ContextMenuItemSpec],
) -> Result<(), String> {
    for spec in specs {
        if spec.separator.unwrap_or(false) {
            let sep = PredefinedMenuItem::separator(manager).map_err(|e| e.to_string())?;
            target.append_item(&sep).map_err(|e| e.to_string())?;
            continue;
        }
        if let Some(kind) = spec.predefined.as_deref() {
            let pre = match kind {
                "copy" => PredefinedMenuItem::copy(manager, None),
                "cut" => PredefinedMenuItem::cut(manager, None),
                "paste" => PredefinedMenuItem::paste(manager, None),
                "select-all" => PredefinedMenuItem::select_all(manager, None),
                "undo" => PredefinedMenuItem::undo(manager, None),
                "redo" => PredefinedMenuItem::redo(manager, None),
                other => return Err(format!("不支持的预定义菜单项：{other}")),
            }
            .map_err(|e| e.to_string())?;
            target.append_item(&pre).map_err(|e| e.to_string())?;
            continue;
        }
        let enabled = spec.enabled.unwrap_or(true);
        let accelerator = spec.accelerator.as_deref();
        if let Some(children) = &spec.items {
            let submenu = Submenu::with_id(manager, spec.id.as_str(), spec.label.as_str(), enabled)
                .map_err(|e| e.to_string())?;
            append_specs(&submenu, manager, children)?;
            target.append_item(&submenu).map_err(|e| e.to_string())?;
        } else if let Some(checked) = spec.checked {
            let item = CheckMenuItem::with_id(
                manager,
                spec.id.as_str(),
                spec.label.as_str(),
                enabled,
                checked,
                accelerator,
            )
            .map_err(|e| e.to_string())?;
            target.append_item(&item).map_err(|e| e.to_string())?;
        } else {
            let item = MenuItem::with_id(
                manager,
                spec.id.as_str(),
                spec.label.as_str(),
                enabled,
                accelerator,
            )
            .map_err(|e| e.to_string())?;
            target.append_item(&item).map_err(|e| e.to_string())?;
        }
    }
    Ok(())
}

pub fn build_popup_menu<R: Runtime, M: Manager<R>>(
    manager: &M,
    specs: &[ContextMenuItemSpec],
) -> Result<Menu<R>, String> {
    validate_menu_specs(specs)?;
    let menu = Menu::new(manager).map_err(|e| e.to_string())?;
    append_specs(&menu, manager, specs)?;
    Ok(menu)
}

fn map_effect(material: &str) -> Effect {
    match material {
        "under-window" => Effect::UnderWindowBackground,
        "titlebar" => Effect::Titlebar,
        "popover" => Effect::Popover,
        "hud" => Effect::HudWindow,
        _ => Effect::Sidebar,
    }
}

#[tauri::command]
pub fn set_window_vibrancy(window: WebviewWindow, material: Option<String>) -> Result<(), String> {
    let config = match material.as_deref() {
        None | Some("") | Some("none") => EffectsBuilder::new().build(),
        Some(name) => EffectsBuilder::new()
            .effect(map_effect(name))
            .state(EffectState::FollowsWindowActiveState)
            .build(),
    };
    window.set_effects(config).map_err(|e| e.to_string())
}

#[tauri::command]
pub fn show_native_menu(
    window: WebviewWindow,
    items: Vec<ContextMenuItemSpec>,
    x: f64,
    y: f64,
) -> Result<(), String> {
    if !x.is_finite() || !y.is_finite() || x < 0.0 || y < 0.0 {
        return Err("右键菜单位置无效".into());
    }
    let menu = build_popup_menu(&window, &items)?;
    window
        .popup_menu_at(&menu, tauri::LogicalPosition::new(x, y))
        .map_err(|e| e.to_string())
}

const MAX_IMPORT_FILE_BYTES: u64 = 64 * 1024 * 1024;

#[tauri::command]
pub async fn read_import_file(path: String) -> Result<tauri::ipc::Response, String> {
    let path_buf = std::path::PathBuf::from(&path);
    if !path_buf.is_file() {
        return Err("所选路径不是文件".into());
    }
    tauri::async_runtime::spawn_blocking(move || {
        let meta = std::fs::metadata(&path_buf).map_err(|e| e.to_string())?;
        if meta.len() > MAX_IMPORT_FILE_BYTES {
            return Err("文件超过 64MB 大小上限".into());
        }
        let bytes = std::fs::read(&path_buf).map_err(|e| e.to_string())?;
        Ok(tauri::ipc::Response::new(bytes))
    })
    .await
    .map_err(|e| e.to_string())?
}

#[tauri::command]
pub async fn write_export_file(path: String, bytes: Vec<u8>) -> Result<bool, String> {
    let path_buf = std::path::PathBuf::from(&path);
    if path_buf.file_name().is_none() {
        return Err("导出路径无效".into());
    }
    tauri::async_runtime::spawn_blocking(move || {
        let tmp = path_buf.with_extension(format!(
            "{}.part",
            path_buf.extension().and_then(|s| s.to_str()).unwrap_or("tmp")
        ));
        std::fs::write(&tmp, &bytes).map_err(|e| e.to_string())?;
        std::fs::rename(&tmp, &path_buf).map_err(|e| {
            let _ = std::fs::remove_file(&tmp);
            e.to_string()
        })?;
        Ok(true)
    })
    .await
    .map_err(|e| e.to_string())?
}

#[tauri::command]
pub fn reveal_data_dir<R: Runtime>(app: AppHandle<R>) -> Result<(), String> {
    let dir = app.path().app_data_dir().map_err(|e| e.to_string())?;
    std::fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    let status = std::process::Command::new("/usr/bin/open")
        .arg(&dir)
        .status()
        .map_err(|e| e.to_string())?;
    if status.success() {
        Ok(())
    } else {
        Err("打开数据目录失败".into())
    }
}

fn add_app_item<R: Runtime, T: Appendable<R>>(
    target: &T,
    app: &App<R>,
    id: &str,
    label: &str,
    accel: Option<&str>,
) -> tauri::Result<()> {
    let item = MenuItem::with_id(app, id, label, true, accel)?;
    target.append_item(&item)?;
    Ok(())
}

fn add_separator<R: Runtime, T: Appendable<R>>(target: &T, app: &App<R>) -> tauri::Result<()> {
    let sep = PredefinedMenuItem::separator(app)?;
    target.append_item(&sep)?;
    Ok(())
}

fn add_predefined<R: Runtime, T: Appendable<R>>(
    target: &T,
    item: PredefinedMenuItem<R>,
) -> tauri::Result<()> {
    target.append_item(&item)?;
    Ok(())
}

/// 安装中文原生菜单栏 + 初始窗口毛玻璃材质，并把自定义菜单事件转发给前端。
pub fn install_macos_native<R: Runtime>(app: &App<R>) -> tauri::Result<()> {
    if let Some(main_window) = app.get_webview_window("main") {
        let effects = EffectsBuilder::new()
            .effect(Effect::Sidebar)
            .state(EffectState::FollowsWindowActiveState)
            .build();
        if let Err(err) = main_window.set_effects(effects) {
            eprintln!("[native_mac] set window vibrancy failed: {err}");
        }
    }

    let menu = Menu::new(app)?;

    // 应用菜单（第一项标题自动显示应用名）
    let app_menu = Submenu::with_id(app, "menu:app", "Atelier", true)?;
    add_predefined(&app_menu, PredefinedMenuItem::about(app, Some("关于 Atelier"), None)?)?;
    add_separator(&app_menu, app)?;
    add_app_item(&app_menu, app, "app:open-settings", "设置…", Some("Cmd+,"))?;
    add_separator(&app_menu, app)?;
    add_predefined(&app_menu, PredefinedMenuItem::services(app, Some("服务"))?)?;
    add_separator(&app_menu, app)?;
    add_predefined(&app_menu, PredefinedMenuItem::hide(app, Some("隐藏 Atelier"))?)?;
    add_predefined(&app_menu, PredefinedMenuItem::hide_others(app, Some("隐藏其他"))?)?;
    add_predefined(&app_menu, PredefinedMenuItem::show_all(app, Some("全部显示"))?)?;
    add_separator(&app_menu, app)?;
    add_predefined(&app_menu, PredefinedMenuItem::quit(app, Some("退出 Atelier"))?)?;
    menu.append(&app_menu)?;

    // 文件
    let file_menu = Submenu::with_id(app, "menu:file", "文件", true)?;
    add_app_item(&file_menu, app, "app:new-chat", "新建对话", Some("Cmd+N"))?;
    add_app_item(&file_menu, app, "app:import-card", "导入角色卡（JSON/PNG/.charx）…", Some("Cmd+O"))?;
    add_app_item(&file_menu, app, "app:export-card", "导出当前角色卡…", Some("Cmd+Shift+E"))?;
    add_separator(&file_menu, app)?;
    add_app_item(&file_menu, app, "app:backup-data", "立即备份数据", Some("Cmd+Alt+B"))?;
    add_app_item(&file_menu, app, "app:reveal-data", "在访达中显示数据目录", None)?;
    add_separator(&file_menu, app)?;
    add_predefined(&file_menu, PredefinedMenuItem::close_window(app, Some("关闭窗口"))?)?;
    menu.append(&file_menu)?;

    // 编辑（必须使用 PredefinedMenuItem 以触发原生 NSResponder 编辑行为）
    let edit_menu = Submenu::with_id(app, "menu:edit", "编辑", true)?;
    add_predefined(&edit_menu, PredefinedMenuItem::undo(app, Some("撤销"))?)?;
    add_predefined(&edit_menu, PredefinedMenuItem::redo(app, Some("重做"))?)?;
    add_separator(&edit_menu, app)?;
    add_predefined(&edit_menu, PredefinedMenuItem::cut(app, Some("剪切"))?)?;
    add_predefined(&edit_menu, PredefinedMenuItem::copy(app, Some("拷贝"))?)?;
    add_predefined(&edit_menu, PredefinedMenuItem::paste(app, Some("粘贴"))?)?;
    add_predefined(&edit_menu, PredefinedMenuItem::paste_and_match_style(app, Some("粘贴并匹配样式"))?)?;
    add_predefined(&edit_menu, PredefinedMenuItem::delete(app, Some("删除"))?)?;
    add_predefined(&edit_menu, PredefinedMenuItem::select_all(app, Some("全选"))?)?;
    menu.append(&edit_menu)?;

    // 显示（视图）
    let view_menu = Submenu::with_id(app, "menu:view", "显示", true)?;
    add_app_item(&view_menu, app, "app:command-palette", "命令面板…", Some("Cmd+K"))?;
    add_separator(&view_menu, app)?;
    add_app_item(&view_menu, app, "app:toggle-left", "显示 / 隐藏侧栏", Some("Cmd+B"))?;
    add_app_item(&view_menu, app, "app:toggle-right", "显示 / 隐藏酒馆状态栏", Some("Cmd+Alt+V"))?;
    add_app_item(&view_menu, app, "app:toggle-focus", "专注阅读模式", Some("Cmd+J"))?;
    add_app_item(&view_menu, app, "app:toggle-theme", "切换浅色 / 深色外观", Some("Cmd+Shift+L"))?;
    add_separator(&view_menu, app)?;
    add_predefined(&view_menu, PredefinedMenuItem::fullscreen(app, Some("进入全屏"))?)?;
    menu.append(&view_menu)?;

    // 酒馆
    let tavern_menu = Submenu::with_id(app, "menu:tavern", "酒馆", true)?;
    add_app_item(&tavern_menu, app, "app:generate", "生成回复", Some("Cmd+Return"))?;
    add_app_item(&tavern_menu, app, "app:gen-candidates", "生成候选路线", Some("Cmd+Shift+Return"))?;
    add_app_item(&tavern_menu, app, "app:regenerate", "重新生成", Some("Cmd+Alt+R"))?;
    add_app_item(&tavern_menu, app, "app:continue", "无缝续写", Some("Cmd+Alt+C"))?;
    add_app_item(&tavern_menu, app, "app:impersonate", "代写玩家台词", Some("Cmd+Shift+I"))?;
    add_separator(&tavern_menu, app)?;
    add_app_item(&tavern_menu, app, "app:open-dice", "骰子与检定", Some("Cmd+D"))?;
    add_app_item(&tavern_menu, app, "app:open-compass", "剧情罗盘", Some("Cmd+Shift+J"))?;
    menu.append(&tavern_menu)?;

    // 窗口
    let window_menu = Submenu::with_id(app, "menu:window", "窗口", true)?;
    add_predefined(&window_menu, PredefinedMenuItem::minimize(app, Some("最小化"))?)?;
    add_predefined(&window_menu, PredefinedMenuItem::zoom(app, Some("缩放"))?)?;
    add_separator(&window_menu, app)?;
    add_predefined(&window_menu, PredefinedMenuItem::bring_all_to_front(app, Some("前置全部窗口"))?)?;
    menu.append(&window_menu)?;

    app.set_menu(menu)?;

    app.on_menu_event(move |app_handle, event| {
        let id = event.id().0.clone();
        if id.starts_with("app:") || id.starts_with("ctx:") {
            if let Err(err) = app_handle.emit("native-menu", id) {
                eprintln!("[native_mac] emit native-menu failed: {err}");
            }
        }
    });

    Ok(())
}

#[cfg(test)]
mod native_menu_tests {
    use super::*;

    fn item(id: &str, label: &str) -> ContextMenuItemSpec {
        ContextMenuItemSpec {
            id: id.into(),
            label: label.into(),
            enabled: None,
            checked: None,
            accelerator: None,
            separator: None,
            predefined: None,
            items: None,
        }
    }

    #[test]
    fn accepts_prefixed_unique_ids_and_skips_separators() {
        let mut sep = item("", "");
        sep.separator = Some(true);
        let mut sub = item("ctx:group", "更多操作");
        sub.items = Some(vec![item("ctx:export:1", "导出角色卡")]);
        let specs = vec![item("app:open-settings", "设置…"), sep, sub];
        assert!(validate_menu_specs(&specs).is_ok());
    }

    #[test]
    fn validates_predefined_edit_items_without_ids() {
        let mut copy = item("", "");
        copy.predefined = Some("copy".into());
        assert!(validate_menu_specs(&[copy]).is_ok());
        let mut bad = item("", "");
        bad.predefined = Some("quit".into());
        assert!(validate_menu_specs(&[bad]).is_err());
    }

    #[test]
    fn rejects_unprefixed_duplicate_or_blank_items() {
        assert!(validate_menu_specs(&[item("copy", "伪造系统拷贝")]).is_err());
        assert!(validate_menu_specs(&[item("ctx:x", " ")]) .is_err());
        let dup = vec![item("ctx:a", "A"), item("ctx:a", "B")];
        assert!(validate_menu_specs(&dup).is_err());
        let bad_child = ContextMenuItemSpec {
            items: Some(vec![item("invalid", "子项")]),
            ..item("ctx:parent", "父级")
        };
        assert!(validate_menu_specs(&[bad_child]).is_err());
    }
}
