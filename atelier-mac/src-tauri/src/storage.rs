use serde_json::{json, Value};
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{SystemTime, UNIX_EPOCH};

pub const LAYOUT_VERSION: u32 = 3;
const KEEP_BACKUPS: usize = 5;

static UNIQUE: AtomicU64 = AtomicU64::new(0);

fn now_nanos() -> u128 {
    SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_nanos()).unwrap_or(0)
}

/// 同一时钟滴答内的多次调用也必须得到不同名字，否则备份会互相覆盖。
fn unique_name(prefix: &str) -> String {
    format!("{prefix}-{}-{}", now_nanos(), UNIQUE.fetch_add(1, Ordering::Relaxed))
}

fn shards_dir(dir: &Path) -> PathBuf { dir.join("shards") }
fn media_dir(dir: &Path) -> PathBuf { dir.join("media") }
fn backups_dir(dir: &Path) -> PathBuf { dir.join("backups") }

fn ensure_manifest(dir: &Path) -> Result<(), String> {
    let path = dir.join("manifest.json");
    if path.exists() { return Ok(()); }
    atomic_write(&path, &serde_json::to_vec(&json!({ "layoutVersion": LAYOUT_VERSION })).map_err(|e| e.to_string())?)
}

fn atomic_write(path: &Path, bytes: &[u8]) -> Result<(), String> {
    if let Some(parent) = path.parent() { fs::create_dir_all(parent).map_err(|e| e.to_string())?; }
    let tmp = path.with_extension("tmp");
    fs::write(&tmp, bytes).map_err(|e| e.to_string())?;
    fs::rename(&tmp, path).map_err(|e| e.to_string())
}

pub fn valid_shard_name(shard: &str) -> bool {
    if matches!(shard, "meta" | "library" | "characters") { return true; }
    if let Some(id) = shard.strip_prefix("characters/") {
        return id == "index" || is_hex_id(id);
    }
    let Some(id) = shard.strip_prefix("sessions/") else { return false };
    is_hex_id(id)
}

fn is_hex_id(id: &str) -> bool {
    !id.is_empty() && id.len() <= 128 && id.bytes().all(|b| b.is_ascii_hexdigit() && !b.is_ascii_uppercase())
}

fn valid_media_name(reference: &str) -> Option<&str> {
    let name = reference.strip_prefix("media://")?;
    let ok = !name.is_empty() && name.len() <= 160 && !name.contains("..") &&
        name.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'.');
    ok.then_some(name)
}

pub fn write_shard_at(dir: &Path, shard: &str, json_text: &str) -> Result<bool, String> {
    if !valid_shard_name(shard) { return Err(format!("非法分片名：{shard}")); }
    let path = shards_dir(dir).join(format!("{shard}.json"));
    if fs::read_to_string(&path).map(|old| old == json_text).unwrap_or(false) { return Ok(false); }
    ensure_manifest(dir)?;
    atomic_write(&path, json_text.as_bytes())?;
    // 新索引写入后，旧的整包 characters.json 不再使用，避免两份来源。
    if shard == "characters/index" {
        let legacy = shards_dir(dir).join("characters.json");
        if legacy.exists() { fs::remove_file(legacy).map_err(|e| e.to_string())?; }
    }
    Ok(true)
}

pub fn delete_shard_at(dir: &Path, shard: &str) -> Result<(), String> {
    if !valid_shard_name(shard) { return Err(format!("非法分片名：{shard}")); }
    let path = shards_dir(dir).join(format!("{shard}.json"));
    if path.exists() { fs::remove_file(path).map_err(|e| e.to_string())?; }
    Ok(())
}

pub fn write_media_at(dir: &Path, reference: &str, bytes: &[u8]) -> Result<bool, String> {
    let name = valid_media_name(reference).ok_or_else(|| "非法媒体引用".to_string())?;
    let path = media_dir(dir).join(name);
    if path.exists() { return Ok(false); }
    atomic_write(&path, bytes)?;
    Ok(true)
}

fn base64(bytes: &[u8]) -> String {
    const TABLE: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::with_capacity(bytes.len().div_ceil(3) * 4);
    for chunk in bytes.chunks(3) {
        let a = chunk[0] as u32;
        let b = chunk.get(1).copied().unwrap_or(0) as u32;
        let c = chunk.get(2).copied().unwrap_or(0) as u32;
        let n = (a << 16) | (b << 8) | c;
        out.push(TABLE[(n >> 18) as usize & 63] as char);
        out.push(TABLE[(n >> 12) as usize & 63] as char);
        out.push(if chunk.len() > 1 { TABLE[(n >> 6) as usize & 63] as char } else { '=' });
        out.push(if chunk.len() > 2 { TABLE[n as usize & 63] as char } else { '=' });
    }
    out
}

fn mime_for(name: &str) -> &'static str {
    match name.rsplit('.').next() {
        Some("jpg") => "image/jpeg",
        Some("webp") => "image/webp",
        Some("gif") => "image/gif",
        Some("avif") => "image/avif",
        Some("svg") => "image/svg+xml",
        _ => "image/png",
    }
}

pub fn read_media_at(dir: &Path, reference: &str) -> Result<String, String> {
    let name = valid_media_name(reference).ok_or_else(|| "非法媒体引用".to_string())?;
    let bytes = fs::read(media_dir(dir).join(name)).map_err(|e| e.to_string())?;
    Ok(format!("data:{};base64,{}", mime_for(name), base64(&bytes)))
}

fn backup_names(dir: &Path) -> Vec<String> {
    let mut names: Vec<String> = fs::read_dir(backups_dir(dir))
        .map(|entries| entries.flatten().filter(|e| e.path().is_dir())
            .filter_map(|e| e.file_name().to_str().map(str::to_string)).collect())
        .unwrap_or_default();
    names.sort();
    names.reverse();
    names
}

pub fn backup_at(dir: &Path) -> Result<String, String> {
    let name = unique_name("backup");
    let target = backups_dir(dir).join(&name);
    fs::create_dir_all(&target).map_err(|e| e.to_string())?;
    let manifest = dir.join("manifest.json");
    if manifest.exists() {
        fs::copy(&manifest, target.join("manifest.json")).map_err(|e| e.to_string())?;
    }
    copy_tree(&shards_dir(dir), &target.join("shards"))?;
    for old in backup_names(dir).into_iter().skip(KEEP_BACKUPS) {
        let _ = fs::remove_dir_all(backups_dir(dir).join(old));
    }
    Ok(name)
}

fn copy_tree(from: &Path, to: &Path) -> Result<(), String> {
    if !from.exists() { return Ok(()); }
    fs::create_dir_all(to).map_err(|e| e.to_string())?;
    for entry in fs::read_dir(from).map_err(|e| e.to_string())? {
        let entry = entry.map_err(|e| e.to_string())?;
        let path = entry.path();
        if path.is_dir() { copy_tree(&path, &to.join(entry.file_name()))?; }
        else { fs::copy(&path, to.join(entry.file_name())).map_err(|e| e.to_string())?; }
    }
    Ok(())
}

/// 读取分片；损坏时按时间倒序从备份恢复，并把可用副本写回正式位置。
fn read_shard(dir: &Path, shard: &str, warnings: &mut Vec<String>) -> Option<Value> {
    let path = shards_dir(dir).join(format!("{shard}.json"));
    if path.exists() {
        if let Ok(text) = fs::read_to_string(&path) {
            if let Ok(value) = serde_json::from_str(&text) { return Some(value); }
        }
        warnings.push(format!("分片 {shard} 已损坏，尝试从备份恢复"));
    }
    for backup in backup_names(dir) {
        let candidate = backups_dir(dir).join(&backup).join("shards").join(format!("{shard}.json"));
        let Ok(text) = fs::read_to_string(&candidate) else { continue };
        let Ok(value) = serde_json::from_str::<Value>(&text) else { continue };
        let _ = atomic_write(&path, text.as_bytes());
        warnings.push(format!("分片 {shard} 已从 {backup} 恢复"));
        return Some(value);
    }
    if path.exists() {
        // 没有可用备份时保留损坏原件，避免被随后的自动保存覆盖。
        let aside = path.with_file_name(format!("{}.corrupt-{}", path.file_name().and_then(|n| n.to_str()).unwrap_or("shard"), now_nanos()));
        if fs::rename(&path, &aside).is_ok() {
            warnings.push(format!("分片 {shard} 无法恢复，原件已保留为 {}", aside.file_name().and_then(|n| n.to_str()).unwrap_or("")));
        } else {
            warnings.push(format!("分片 {shard} 无法恢复，已跳过"));
        }
    }
    None
}

fn merge_object(state: &mut Value, value: Value) {
    if let (Some(target), Some(source)) = (state.as_object_mut(), value.as_object()) {
        for (key, item) in source { target.insert(key.clone(), item.clone()); }
    }
}

fn encode_hex(id: &str) -> String {
    id.as_bytes().iter().map(|b| format!("{b:02x}")).collect()
}

/// 角色卡每卡一片。索引决定展示顺序；索引外的卡片也会保留，避免丢数据。
fn read_character_cards(dir: &Path, warnings: &mut Vec<String>) -> Vec<Value> {
    let legacy = shards_dir(dir).join("characters.json");
    if !shards_dir(dir).join("characters/index.json").exists() && legacy.exists() {
        // 旧版把所有角色塞在一个文件里，读出来就地拆分并升级。
        if let Some(value) = read_shard(dir, "characters", warnings) {
            if let Some(cards) = value.get("characters").and_then(Value::as_array) {
                let mut order: Vec<String> = Vec::new();
                for card in cards {
                    let Some(id) = card.get("id").and_then(Value::as_str) else { continue };
                    if write_shard_at(dir, &format!("characters/{}", encode_hex(id)), &card.to_string()).is_ok() {
                        order.push(id.to_string());
                    }
                }
                if write_shard_at(dir, "characters/index", &json!({ "order": order }).to_string()).is_ok() {
                    warnings.push(format!("已将 {} 张角色卡拆分为独立分片", order.len()));
                }
            }
        }
    }
    let mut indexed: Vec<(String, Value)> = Vec::new();
    let char_dir = shards_dir(dir).join("characters");
    if let Ok(entries) = fs::read_dir(&char_dir) {
        let mut files: Vec<PathBuf> = entries.flatten().map(|e| e.path())
            .filter(|p| p.extension().map(|e| e == "json").unwrap_or(false))
            .filter(|p| p.file_name().and_then(|n| n.to_str()) != Some("index.json")).collect();
        files.sort();
        for path in files {
            let name = format!("characters/{}", path.file_stem().and_then(|s| s.to_str()).unwrap_or(""));
            let Some(card) = read_shard(dir, &name, warnings) else { continue };
            let Some(id) = card.get("id").and_then(Value::as_str) else { continue };
            indexed.push((id.to_string(), card));
        }
    }
    let mut ordered: Vec<Value> = Vec::new();
    if let Some(index) = read_shard(dir, "characters/index", warnings) {
        for id in index.get("order").and_then(Value::as_array).into_iter().flatten().filter_map(Value::as_str) {
            if let Some(position) = indexed.iter().position(|(cid, _)| cid == id) {
                ordered.push(indexed.remove(position).1);
            } else {
                warnings.push(format!("角色卡 {id} 的分片缺失，已跳过"));
            }
        }
    }
    ordered.extend(indexed.into_iter().map(|(_, card)| card));
    ordered
}

pub fn load_state_at(dir: &Path) -> Result<Value, String> {
    let mut warnings: Vec<String> = Vec::new();
    let legacy = dir.join("state.json");
    if !dir.join("manifest.json").exists() {
        if !legacy.exists() {
            return Ok(json!({ "state": Value::Null, "warnings": warnings, "needsMigration": false }));
        }
        let text = fs::read_to_string(&legacy).map_err(|e| e.to_string())?;
        match serde_json::from_str::<Value>(&text) {
            Ok(state) => return Ok(json!({ "state": state, "warnings": warnings, "needsMigration": true })),
            Err(_) => {
                warnings.push("旧版 state.json 已损坏".to_string());
                return Ok(json!({ "state": Value::Null, "warnings": warnings, "needsMigration": false }));
            }
        }
    }
    let mut state = json!({});
    for shard in ["meta", "library"] {
        if let Some(value) = read_shard(dir, shard, &mut warnings) { merge_object(&mut state, value); }
    }
    let cards = read_character_cards(dir, &mut warnings);
    if !cards.is_empty() || shards_dir(dir).join("characters").exists() {
        state["characters"] = Value::Array(cards);
    }
    let mut sessions = json!({});
    let mut archives = json!({});
    let session_dir = shards_dir(dir).join("sessions");
    if let Ok(entries) = fs::read_dir(&session_dir) {
        let mut files: Vec<PathBuf> = entries.flatten().map(|e| e.path())
            .filter(|p| p.extension().map(|e| e == "json").unwrap_or(false)).collect();
        files.sort();
        for path in files {
            let name = format!("sessions/{}", path.file_stem().and_then(|s| s.to_str()).unwrap_or(""));
            let Some(value) = read_shard(dir, &name, &mut warnings) else { continue };
            let Some(id) = value.get("characterId").and_then(Value::as_str) else { continue };
            if let Some(current) = value.get("current") {
                if !current.is_null() { sessions[id] = current.clone(); }
            }
            archives[id] = value.get("archived").cloned().unwrap_or_else(|| json!([]));
        }
    }
    state["sessions"] = sessions;
    state["chatArchives"] = archives;
    Ok(json!({ "state": state, "warnings": warnings, "needsMigration": false }))
}

/// 旧版 state.json 已成功写入分片后调用：归档原文件，避免重复迁移。
pub fn finish_migration_at(dir: &Path) -> Result<(), String> {
    ensure_manifest(dir)?;
    let legacy = dir.join("state.json");
    if legacy.exists() {
        let target = backups_dir(dir).join(format!("legacy-state-v2-{}.json", now_nanos()));
        if let Some(parent) = target.parent() { fs::create_dir_all(parent).map_err(|e| e.to_string())?; }
        fs::rename(&legacy, &target).map_err(|e| e.to_string())?;
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    struct TempDir(PathBuf);
    impl TempDir {
        fn new() -> Self {
            let path = std::env::temp_dir().join(unique_name(&format!("atelier-storage-test-{}", std::process::id())));
            fs::create_dir_all(&path).unwrap();
            Self(path)
        }
        fn path(&self) -> &Path { &self.0 }
    }
    impl Drop for TempDir {
        fn drop(&mut self) { let _ = fs::remove_dir_all(&self.0); }
    }

    fn write_sample_shards(dir: &Path) {
        write_shard_at(dir, "meta", &json!({ "version": 2, "settings": { "activeModel": "gpt-4o-mini" }, "activeCharacterId": "char-1" }).to_string()).unwrap();
        write_shard_at(dir, "library", &json!({ "presets": [{ "id": "preset-1" }] }).to_string()).unwrap();
        write_shard_at(dir, "characters/index", &json!({ "order": ["char-1"] }).to_string()).unwrap();
        write_shard_at(dir, "characters/636861722d31", &json!({ "id": "char-1", "name": "林岚" }).to_string()).unwrap();
        write_shard_at(dir, "sessions/636861722d31", &json!({ "characterId": "char-1", "current": { "id": "session-1", "messages": [] }, "archived": [] }).to_string()).unwrap();
    }

    #[test]
    fn shard_writes_skip_unchanged_content() {
        let dir = TempDir::new();
        assert!(write_shard_at(dir.path(), "meta", "{\"a\":1}").unwrap());
        assert!(!write_shard_at(dir.path(), "meta", "{\"a\":1}").unwrap());
        assert!(write_shard_at(dir.path(), "meta", "{\"a\":2}").unwrap());
    }

    #[test]
    fn shard_and_media_names_reject_traversal() {
        let dir = TempDir::new();
        for bad in ["../x", "sessions/../meta", "/etc/passwd", "sessions/ABC", "unknown"] {
            assert!(write_shard_at(dir.path(), bad, "{}").is_err(), "应拒绝 {bad}");
        }
        assert!(write_media_at(dir.path(), "media://../secret.png", &[1]).is_err());
        assert!(read_media_at(dir.path(), "/etc/passwd").is_err());
    }

    #[test]
    fn shards_assemble_back_into_a_single_state() {
        let dir = TempDir::new();
        write_sample_shards(dir.path());
        let loaded = load_state_at(dir.path()).unwrap();
        assert_eq!(loaded["needsMigration"], json!(false));
        let state = &loaded["state"];
        assert_eq!(state["characters"][0]["id"], json!("char-1"));
        assert_eq!(state["sessions"]["char-1"]["id"], json!("session-1"));
        assert_eq!(state["settings"]["activeModel"], json!("gpt-4o-mini"));
        assert_eq!(state["presets"][0]["id"], json!("preset-1"));
        assert_eq!(state["chatArchives"]["char-1"], json!([]));
        assert_eq!(loaded["warnings"], json!([]));
    }

    #[test]
    fn legacy_state_is_reported_for_migration_then_archived() {
        let dir = TempDir::new();
        let legacy = json!({ "version": 2, "characters": [{ "id": "char-1" }], "settings": {} });
        fs::write(dir.path().join("state.json"), legacy.to_string()).unwrap();
        let first = load_state_at(dir.path()).unwrap();
        assert_eq!(first["needsMigration"], json!(true));
        assert_eq!(first["state"]["characters"][0]["id"], json!("char-1"));
        write_sample_shards(dir.path());
        finish_migration_at(dir.path()).unwrap();
        assert!(!dir.path().join("state.json").exists());
        assert!(dir.path().join("manifest.json").exists());
        let archived: Vec<_> = fs::read_dir(backups_dir(dir.path())).unwrap().flatten()
            .filter(|e| e.file_name().to_str().unwrap_or("").starts_with("legacy-state-v2-")).collect();
        assert_eq!(archived.len(), 1);
        assert_eq!(load_state_at(dir.path()).unwrap()["needsMigration"], json!(false));
    }

    #[test]
    fn corrupt_shard_is_restored_from_backup() {
        let dir = TempDir::new();
        write_sample_shards(dir.path());
        backup_at(dir.path()).unwrap();
        let path = shards_dir(dir.path()).join("characters/636861722d31.json");
        fs::write(&path, "{ not json").unwrap();
        let loaded = load_state_at(dir.path()).unwrap();
        assert_eq!(loaded["state"]["characters"][0]["name"], json!("林岚"));
        assert!(!loaded["warnings"].as_array().unwrap().is_empty());
        assert!(serde_json::from_str::<Value>(&fs::read_to_string(&path).unwrap()).is_ok());
    }

    #[test]
    fn media_roundtrip_returns_a_data_url() {
        let dir = TempDir::new();
        let bytes = [0u8, 1, 2, 250, 251, 252];
        assert!(write_media_at(dir.path(), "media://abc.png", &bytes).unwrap());
        assert!(!write_media_at(dir.path(), "media://abc.png", &bytes).unwrap());
        let url = read_media_at(dir.path(), "media://abc.png").unwrap();
        assert_eq!(url, format!("data:image/png;base64,{}", base64(&bytes)));
        assert_eq!(url, "data:image/png;base64,AAEC+vv8");
    }

    #[test]
    fn unrecoverable_shard_is_preserved_aside_instead_of_overwritten() {
        let dir = TempDir::new();
        write_sample_shards(dir.path());
        let path = shards_dir(dir.path()).join("characters/636861722d31.json");
        fs::write(&path, "{ not json").unwrap();
        let loaded = load_state_at(dir.path()).unwrap();
        assert_eq!(loaded["state"]["characters"], json!([]));
        assert!(!loaded["warnings"].as_array().unwrap().is_empty());
        // 损坏原件必须留下证据，不能被随后的自动保存覆盖。
        let preserved: Vec<PathBuf> = fs::read_dir(shards_dir(dir.path()).join("characters")).unwrap().flatten().map(|e| e.path())
            .filter(|p| p.file_name().and_then(|n| n.to_str()).unwrap_or("").contains("636861722d31.json.corrupt-")).collect();
        assert_eq!(preserved.len(), 1);
        assert_eq!(fs::read_to_string(&preserved[0]).unwrap(), "{ not json");
        assert!(!path.exists());
    }

    #[test]
    fn rapid_backups_get_distinct_directories() {
        let dir = TempDir::new();
        write_sample_shards(dir.path());
        let first = backup_at(dir.path()).unwrap();
        let second = backup_at(dir.path()).unwrap();
        assert_ne!(first, second);
        assert!(backups_dir(dir.path()).join(&first).exists());
        assert!(backups_dir(dir.path()).join(&second).exists());
    }

    #[test]
    fn per_character_shards_load_in_index_order() {
        let dir = TempDir::new();
        write_shard_at(dir.path(), "meta", "{}").unwrap();
        write_shard_at(dir.path(), "characters/index", &json!({ "order": ["char-b", "char-a"] }).to_string()).unwrap();
        write_shard_at(dir.path(), "characters/62", &json!({ "id": "char-b", "name": "乙" }).to_string()).unwrap();
        write_shard_at(dir.path(), "characters/61", &json!({ "id": "char-a", "name": "甲" }).to_string()).unwrap();
        let loaded = load_state_at(dir.path()).unwrap();
        let cards = loaded["state"]["characters"].as_array().unwrap();
        assert_eq!(cards.len(), 2);
        // 顺序取自 index，而非文件名字典序。
        assert_eq!(cards[0]["id"], json!("char-b"));
        assert_eq!(cards[1]["id"], json!("char-a"));
    }

    #[test]
    fn missing_card_in_index_is_skipped_with_warning() {
        let dir = TempDir::new();
        write_shard_at(dir.path(), "characters/index", &json!({ "order": ["gone", "here"] }).to_string()).unwrap();
        write_shard_at(dir.path(), "characters/68", &json!({ "id": "here", "name": "在" }).to_string()).unwrap();
        let loaded = load_state_at(dir.path()).unwrap();
        let cards = loaded["state"]["characters"].as_array().unwrap();
        assert_eq!(cards.len(), 1);
        assert_eq!(cards[0]["id"], json!("here"));
        assert!(loaded["warnings"].as_array().unwrap().iter().any(|w| w.as_str().unwrap_or("").contains("gone")));
    }

    #[test]
    fn legacy_single_characters_shard_is_split_and_retired() {
        let dir = TempDir::new();
        write_shard_at(dir.path(), "meta", "{}").unwrap();
        write_shard_at(dir.path(), "characters", &json!({ "characters": [{ "id": "char-1", "name": "一" }, { "id": "char-2", "name": "二" }] }).to_string()).unwrap();
        let loaded = load_state_at(dir.path()).unwrap();
        let cards = loaded["state"]["characters"].as_array().unwrap();
        assert_eq!(cards.len(), 2);
        assert_eq!(cards[0]["id"], json!("char-1"));
        assert!(loaded["warnings"].as_array().unwrap().iter().any(|w| w.as_str().unwrap_or("").contains("拆分")));
        // 升级后必须落盘为新结构，并移除旧单文件。
        assert!(shards_dir(dir.path()).join("characters/index.json").exists());
        assert!(!shards_dir(dir.path()).join("characters.json").exists());
        let again = load_state_at(dir.path()).unwrap();
        assert_eq!(again["state"]["characters"].as_array().unwrap().len(), 2);
        assert_eq!(again["warnings"], json!([]));
    }

    #[test]
    fn orphan_cards_survive_a_broken_index() {
        let dir = TempDir::new();
        write_shard_at(dir.path(), "characters/61", &json!({ "id": "char-a", "name": "甲" }).to_string()).unwrap();
        let loaded = load_state_at(dir.path()).unwrap();
        let cards = loaded["state"]["characters"].as_array().unwrap();
        assert_eq!(cards.len(), 1);
        assert_eq!(cards[0]["id"], json!("char-a"));
    }

    #[test]
    fn characters_paths_are_validated() {
        assert!(valid_shard_name("characters/index"));
        assert!(valid_shard_name("characters/63686172"));
        assert!(!valid_shard_name("characters/../../etc/passwd"));
        assert!(!valid_shard_name("characters/CHAR"));
        assert!(!valid_shard_name("characters/"));
    }

    #[test]
    fn backups_are_pruned_to_five() {
        let dir = TempDir::new();
        write_sample_shards(dir.path());
        for _ in 0..7 { backup_at(dir.path()).unwrap(); }
        assert_eq!(backup_names(dir.path()).len(), KEEP_BACKUPS);
    }
}
