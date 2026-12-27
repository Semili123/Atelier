use serde::{Deserialize, Serialize};
use std::fs;
use std::path::{Path, PathBuf};

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct VectorItem {
    pub key: String,
    pub text: String,
    pub vector: Vec<f32>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct VectorHit {
    pub key: String,
    pub text: String,
    pub score: f32,
}

pub fn valid_namespace(ns: &str) -> bool {
    !ns.is_empty() && ns.len() <= 64 && ns.bytes().all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'-' || b == b'_')
}

fn file_for(dir: &Path, ns: &str) -> Result<PathBuf, String> {
    if !valid_namespace(ns) { return Err(format!("非法向量命名空间：{ns}")); }
    Ok(dir.join("vectors").join(format!("{ns}.json")))
}

fn read_all(dir: &Path, ns: &str) -> Vec<VectorItem> {
    let Ok(path) = file_for(dir, ns) else { return Vec::new() };
    fs::read_to_string(path).ok()
        .and_then(|s| serde_json::from_str::<Vec<VectorItem>>(&s).ok())
        .unwrap_or_default()
}

fn write_all(dir: &Path, ns: &str, items: &[VectorItem]) -> Result<(), String> {
    let path = file_for(dir, ns)?;
    fs::create_dir_all(path.parent().unwrap()).map_err(|e| e.to_string())?;
    let bytes = serde_json::to_vec(items).map_err(|e| e.to_string())?;
    let tmp = path.with_extension("tmp");
    fs::write(&tmp, bytes).map_err(|e| e.to_string())?;
    fs::rename(&tmp, &path).map_err(|e| e.to_string())
}

pub fn cosine(a: &[f32], b: &[f32]) -> f32 {
    if a.len() != b.len() || a.is_empty() { return 0.0; }
    let mut dot = 0.0f32;
    let mut na = 0.0f32;
    let mut nb = 0.0f32;
    for (x, y) in a.iter().zip(b.iter()) {
        dot += x * y; na += x * x; nb += y * y;
    }
    if na == 0.0 || nb == 0.0 { return 0.0; }
    dot / (na.sqrt() * nb.sqrt())
}

pub fn upsert_at(dir: &Path, ns: &str, incoming: Vec<VectorItem>) -> Result<usize, String> {
    file_for(dir, ns)?;
    for it in &incoming {
        if it.key.is_empty() || it.vector.is_empty() { return Err("向量条目缺少 key 或 vector".into()); }
    }
    let mut all = read_all(dir, ns);
    for item in incoming {
        if let Some(pos) = all.iter().position(|e| e.key == item.key) { all[pos] = item; }
        else { all.push(item); }
    }
    let count = all.len();
    write_all(dir, ns, &all)?;
    Ok(count)
}

pub fn delete_at(dir: &Path, ns: &str, keys: &[String]) -> Result<usize, String> {
    file_for(dir, ns)?;
    let mut all = read_all(dir, ns);
    let before = all.len();
    all.retain(|e| !keys.contains(&e.key));
    write_all(dir, ns, &all)?;
    Ok(before - all.len())
}

pub fn clear_at(dir: &Path, ns: &str) -> Result<(), String> {
    let path = file_for(dir, ns)?;
    if path.exists() { fs::remove_file(path).map_err(|e| e.to_string())?; }
    Ok(())
}

pub fn list_keys_at(dir: &Path, ns: &str) -> Vec<String> {
    read_all(dir, ns).into_iter().map(|e| e.key).collect()
}

pub fn search_at(dir: &Path, ns: &str, query: &[f32], top_k: usize) -> Vec<VectorHit> {
    let mut hits: Vec<VectorHit> = read_all(dir, ns).into_iter()
        .map(|e| VectorHit { key: e.key, text: e.text, score: cosine(query, &e.vector) })
        .filter(|h| h.score > 0.0)
        .collect();
    hits.sort_by(|a, b| b.score.partial_cmp(&a.score).unwrap_or(std::cmp::Ordering::Equal));
    hits.truncate(top_k.max(1).min(100));
    hits
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::{SystemTime, UNIX_EPOCH};

    fn temp_dir() -> PathBuf {
        let nanos = SystemTime::now().duration_since(UNIX_EPOCH).unwrap().as_nanos();
        let p = std::env::temp_dir().join(format!("atelier-vec-test-{}-{}", std::process::id(), nanos));
        fs::create_dir_all(&p).unwrap();
        p
    }

    #[test]
    fn vector_index_persists_and_searches_by_cosine() {
        let dir = temp_dir();
        upsert_at(&dir, "world", vec![
            VectorItem { key: "a".into(), text: "苹果".into(), vector: vec![1.0, 0.0] },
            VectorItem { key: "b".into(), text: "香蕉".into(), vector: vec![0.8, 0.2] },
            VectorItem { key: "c".into(), text: "汽车".into(), vector: vec![0.0, 1.0] },
        ]).unwrap();
        // 重新从磁盘读取验证持久化
        let hits = search_at(&dir, "world", &[1.0, 0.1], 2);
        assert_eq!(hits.len(), 2);
        assert_eq!(hits[0].key, "a");
        assert_eq!(hits[1].key, "b");

        // upsert 覆盖同 key 不重复
        upsert_at(&dir, "world", vec![VectorItem { key: "a".into(), text: "梨子".into(), vector: vec![1.0, 0.0] }]).unwrap();
        assert_eq!(list_keys_at(&dir, "world").len(), 3);

        assert_eq!(delete_at(&dir, "world", &["b".to_string()]).unwrap(), 1);
        assert_eq!(list_keys_at(&dir, "world").len(), 2);
        clear_at(&dir, "world").unwrap();
        assert!(list_keys_at(&dir, "world").is_empty());
        fs::remove_dir_all(&dir).ok();
    }

    #[test]
    fn namespace_traversal_is_rejected() {
        let dir = temp_dir();
        assert!(upsert_at(&dir, "../escape", vec![]).is_err());
        assert!(upsert_at(&dir, "WORLD", vec![]).is_err());
        fs::remove_dir_all(&dir).ok();
    }

    #[test]
    fn cosine_identical_and_orthogonal() {
        assert!((cosine(&[1.0, 2.0], &[1.0, 2.0]) - 1.0).abs() < 1e-5);
        assert_eq!(cosine(&[1.0, 0.0], &[0.0, 1.0]), 0.0);
        assert_eq!(cosine(&[1.0], &[1.0, 2.0]), 0.0);
    }
}
