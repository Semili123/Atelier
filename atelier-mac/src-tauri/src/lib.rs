use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::HashMap;
use std::fs;
use std::path::PathBuf;
use std::process::Command;
use std::sync::{LazyLock, Mutex};
use std::time::Duration;
use tauri::{Emitter, Manager};
use tokio::sync::oneshot;

mod native_mac;
mod storage;
mod vectors;

const KEYCHAIN_SERVICE: &str = "com.atelier.mac";

/// Active generation streams, keyed by streamId. Sending on the channel
/// cancels the corresponding request task.
static ABORT_MAP: LazyLock<Mutex<HashMap<String, oneshot::Sender<()>>>> =
    LazyLock::new(|| Mutex::new(HashMap::new()));

// ---------------------------------------------------------------------------
// Local state & keychain
// ---------------------------------------------------------------------------

fn app_dir(app: &tauri::AppHandle) -> Result<PathBuf, String> {
    let dir = app.path().app_data_dir().map_err(|e| e.to_string())?;
    fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    Ok(dir)
}

#[tauri::command]
fn load_state(app: tauri::AppHandle) -> Result<Value, String> {
    storage::load_state_at(&app_dir(&app)?)
}

#[tauri::command]
fn save_shard(app: tauri::AppHandle, shard: String, json: String) -> Result<bool, String> {
    storage::write_shard_at(&app_dir(&app)?, &shard, &json)
}

#[tauri::command]
fn delete_shard(app: tauri::AppHandle, shard: String) -> Result<(), String> {
    storage::delete_shard_at(&app_dir(&app)?, &shard)
}

#[tauri::command]
fn write_media(app: tauri::AppHandle, reference: String, bytes: Vec<u8>) -> Result<bool, String> {
    storage::write_media_at(&app_dir(&app)?, &reference, &bytes)
}

#[tauri::command]
fn read_media(app: tauri::AppHandle, reference: String) -> Result<String, String> {
    storage::read_media_at(&app_dir(&app)?, &reference)
}

#[tauri::command]
fn backup_state(app: tauri::AppHandle) -> Result<String, String> {
    storage::backup_at(&app_dir(&app)?)
}

#[tauri::command]
fn finish_migration(app: tauri::AppHandle) -> Result<(), String> {
    storage::finish_migration_at(&app_dir(&app)?)
}


#[tauri::command]
fn vector_upsert(app: tauri::AppHandle, namespace: String, items: Vec<vectors::VectorItem>) -> Result<usize, String> {
    vectors::upsert_at(&app_dir(&app)?, &namespace, items)
}

#[tauri::command]
fn vector_delete(app: tauri::AppHandle, namespace: String, keys: Vec<String>) -> Result<usize, String> {
    vectors::delete_at(&app_dir(&app)?, &namespace, &keys)
}

#[tauri::command]
fn vector_clear(app: tauri::AppHandle, namespace: String) -> Result<(), String> {
    vectors::clear_at(&app_dir(&app)?, &namespace)
}

#[tauri::command]
fn vector_list_keys(app: tauri::AppHandle, namespace: String) -> Result<Vec<String>, String> {
    Ok(vectors::list_keys_at(&app_dir(&app)?, &namespace))
}

#[tauri::command]
fn vector_search(app: tauri::AppHandle, namespace: String, query: Vec<f32>, top_k: usize) -> Result<Vec<vectors::VectorHit>, String> {
    Ok(vectors::search_at(&app_dir(&app)?, &namespace, &query, top_k))
}

fn parse_openai_embeddings(value: &Value) -> Result<Vec<Vec<f32>>, String> {
    let data = value.get("data").and_then(Value::as_array).ok_or_else(|| "Embedding 响应缺少 data 数组".to_string())?;
    let mut rows: Vec<(usize, Vec<f32>)> = Vec::new();
    for (i, row) in data.iter().enumerate() {
        let index = row.get("index").and_then(Value::as_u64).unwrap_or(i as u64) as usize;
        let emb = row.get("embedding").and_then(Value::as_array).ok_or_else(|| "Embedding data 项缺少 embedding".to_string())?
            .iter().filter_map(Value::as_f64).map(|f| f as f32).collect::<Vec<f32>>();
        if emb.is_empty() { return Err("Embedding 向量为空".into()); }
        rows.push((index, emb));
    }
    rows.sort_by_key(|r| r.0);
    Ok(rows.into_iter().map(|r| r.1).collect())
}

#[tauri::command]
async fn embed_texts(protocol: String, base_url: String, api_key: Option<String>, model: String, input: Vec<String>) -> Result<Vec<Vec<f32>>, String> {
    if input.is_empty() { return Ok(Vec::new()); }
    let base = base_url.trim().trim_end_matches('/');
    let client = reqwest::Client::builder().timeout(std::time::Duration::from_secs(30)).build().map_err(|e| e.to_string())?;
    if protocol == "ollama" {
        let resp = client.post(format!("{base}/api/embed"))
            .json(&json!({ "model": model, "input": input }))
            .send().await.map_err(|e| format!("无法连接 Ollama：{e}"))?;
        if !resp.status().is_success() { return Err(format!("Ollama embedding 请求失败（HTTP {}）", resp.status().as_u16())); }
        let body: Value = resp.json().await.map_err(|e| e.to_string())?;
        let embs = body.get("embeddings").and_then(Value::as_array).ok_or_else(|| "Ollama 响应缺少 embeddings".to_string())?;
        let out: Vec<Vec<f32>> = embs.iter().filter_map(|e| e.as_array().map(|arr| arr.iter().filter_map(Value::as_f64).map(|f| f as f32).collect())).collect();
        if out.len() != input.len() { return Err("Ollama 返回的向量数量与输入不一致".into()); }
        return Ok(out);
    }
    let mut req = client.post(format!("{base}/embeddings"))
        .header("Content-Type", "application/json")
        .json(&json!({ "model": model, "input": input }));
    if let Some(key) = api_key.as_ref().filter(|k| !k.is_empty()) { req = req.bearer_auth(key); }
    let resp = req.send().await.map_err(|e| format!("Embedding 请求失败：{e}"))?;
    if !resp.status().is_success() {
        let status = resp.status().as_u16();
        let text = resp.text().await.unwrap_or_default();
        return Err(format!("Embedding 接口错误（HTTP {status}）：{}", &text[..text.len().min(200)]));
    }
    let value: Value = resp.json().await.map_err(|e| e.to_string())?;
    parse_openai_embeddings(&value)
}

const KEYCHAIN_ERR_ITEM_NOT_FOUND: i32 = -25300;

fn validate_keychain_account(account: &str) -> Result<(), String> {
    if account.is_empty() || account.len() > 160
        || !account.chars().all(|c| c.is_ascii_alphanumeric() || matches!(c, ':' | '_' | '-' | '.'))
    {
        return Err("keychain_invalid_account".to_string());
    }
    Ok(())
}

#[cfg(target_os = "macos")]
fn keychain_set_in(service: &str, account: &str, secret: &str) -> Result<(), String> {
    if secret.is_empty() || secret.len() > 16_384 {
        return Err("keychain_invalid_secret_size".to_string());
    }
    // Native SecItemAdd / SecItemUpdate: the secret never enters process argv or a child shell.
    security_framework::passwords::set_generic_password(service, account, secret.as_bytes())
        .map_err(|e| format!("keychain_write_failed:{}", e.code()))
}

#[cfg(target_os = "macos")]
fn keychain_get_in(service: &str, account: &str) -> Result<Option<String>, String> {
    match security_framework::passwords::generic_password(security_framework::passwords::PasswordOptions::new_generic_password(service, account)) {
        Ok(bytes) => String::from_utf8(bytes).map(Some).map_err(|_| "keychain_invalid_data".to_string()),
        Err(e) if e.code() == KEYCHAIN_ERR_ITEM_NOT_FOUND => Ok(None),
        Err(e) => Err(format!("keychain_read_failed:{}", e.code())),
    }
}

#[cfg(target_os = "macos")]
fn keychain_delete_in(service: &str, account: &str) -> Result<(), String> {
    match security_framework::passwords::delete_generic_password(service, account) {
        Ok(()) => Ok(()),
        Err(e) if e.code() == KEYCHAIN_ERR_ITEM_NOT_FOUND => Ok(()),
        Err(e) => Err(format!("keychain_delete_failed:{}", e.code())),
    }
}

#[cfg(not(target_os = "macos"))]
fn keychain_set_in(_service: &str, _account: &str, _secret: &str) -> Result<(), String> {
    Err("keychain_unsupported_platform".to_string())
}
#[cfg(not(target_os = "macos"))]
fn keychain_get_in(_service: &str, _account: &str) -> Result<Option<String>, String> {
    Err("keychain_unsupported_platform".to_string())
}
#[cfg(not(target_os = "macos"))]
fn keychain_delete_in(_service: &str, _account: &str) -> Result<(), String> {
    Err("keychain_unsupported_platform".to_string())
}

#[tauri::command]
async fn keychain_set(account: String, secret: String) -> Result<(), String> {
    validate_keychain_account(&account)?;
    tauri::async_runtime::spawn_blocking(move || keychain_set_in(KEYCHAIN_SERVICE, &account, &secret))
        .await.map_err(|e| format!("keychain_task_failed:{e}"))?
}

#[tauri::command]
async fn keychain_get(account: String) -> Result<Option<String>, String> {
    validate_keychain_account(&account)?;
    tauri::async_runtime::spawn_blocking(move || keychain_get_in(KEYCHAIN_SERVICE, &account))
        .await.map_err(|e| format!("keychain_task_failed:{e}"))?
}

#[tauri::command]
async fn keychain_delete(account: String) -> Result<(), String> {
    validate_keychain_account(&account)?;
    tauri::async_runtime::spawn_blocking(move || keychain_delete_in(KEYCHAIN_SERVICE, &account))
        .await.map_err(|e| format!("keychain_task_failed:{e}"))?
}

#[tauri::command]
async fn save_card_file(name: String, bytes: Vec<u8>) -> Result<bool, String> {
    tauri::async_runtime::spawn_blocking(move || {
        let script = r#"on run argv
            set destination to choose file name with prompt "导出角色卡" default name (item 1 of argv)
            return POSIX path of destination
        end run"#;
        let result = Command::new("osascript")
            .arg("-e").arg(script).arg("--").arg(name)
            .output().map_err(|e| e.to_string())?;
        if !result.status.success() {
            let error = String::from_utf8_lossy(&result.stderr);
            if error.contains("-128") { return Ok(false); }
            return Err("无法打开保存对话框".to_string());
        }
        let path = String::from_utf8_lossy(&result.stdout).trim().to_string();
        if path.is_empty() { return Ok(false); }
        fs::write(path, bytes).map_err(|e| e.to_string())?;
        Ok(true)
    }).await.map_err(|e| e.to_string())?
}

// ---------------------------------------------------------------------------
// Streaming chat (OpenAI-compatible + Anthropic Messages)
// ---------------------------------------------------------------------------

#[derive(Debug, Clone, Serialize, Deserialize)]
struct ChatMessage {
    role: String,
    content: String,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
struct ChatRequest {
    stream_id: String,
    #[serde(default)]
    protocol: String,
    base_url: String,
    #[serde(default)]
    api_key: String,
    model: String,
    messages: Vec<ChatMessage>,
    temperature: Option<f64>,
    top_p: Option<f64>,
    top_k: Option<u32>,
    frequency_penalty: Option<f64>,
    presence_penalty: Option<f64>,
    repetition_penalty: Option<f64>,
    seed: Option<i64>,
    stop_sequences: Option<Vec<String>>,
    reasoning_mode: Option<String>,
    reasoning_effort: Option<String>,
    thinking_budget: Option<u32>,
    max_tokens: Option<u32>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
struct StreamEvent {
    stream_id: String,
    kind: String,
    text: Option<String>,
    message: Option<String>,
    diagnostic: Option<Diagnostic>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
struct Diagnostic {
    kind: String,
    url: Option<String>,
    status: Option<u16>,
    duration_ms: Option<u128>,
    content_type: Option<String>,
    error: Option<String>,
    usage: Option<Value>,
    request_body: Option<String>,
}

fn emit_diagnostic<R: tauri::Runtime>(app: &tauri::AppHandle<R>, stream_id: &str, diagnostic: Diagnostic) {
    let _ = app.emit("chat-stream", StreamEvent { stream_id: stream_id.to_string(), kind: "diagnostic".into(), text: None, message: None, diagnostic: Some(diagnostic) });
}

fn safe_url(raw: &str) -> String {
    reqwest::Url::parse(raw).map(|mut url| {
        url.set_query(None);
        url.set_username("").ok();
        url.set_password(None).ok();
        url.to_string()
    }).unwrap_or_else(|_| "invalid-url".into())
}

fn emit<R: tauri::Runtime>(
    app: &tauri::AppHandle<R>,
    stream_id: &str,
    kind: &str,
    text: Option<String>,
    message: Option<String>,
) {
    let _ = app.emit(
        "chat-stream",
        StreamEvent {
            stream_id: stream_id.to_string(),
            kind: kind.to_string(),
            text,
            message,
            diagnostic: None,
        },
    );
}

fn normalize_protocol(raw: &str) -> &'static str {
    match raw.trim().to_ascii_lowercase().as_str() {
        "anthropic" => "anthropic",
        "ollama" => "ollama",
        "kobold" => "kobold",
        _ => "openai",
    }
}

fn is_local_base(url: &str) -> bool {
    let lower = url.to_lowercase();
    lower.contains("localhost") || lower.contains("127.0.0.1")
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
struct ModelsRequest {
    base_url: String,
    api_key: String,
    protocol: String,
}

#[tauri::command]
async fn list_models(request: ModelsRequest) -> Result<Vec<String>, String> {
    let base = request.base_url.trim().trim_end_matches('/');
    if base.is_empty() {
        return Err("请先填写 API 地址".into());
    }
    let client = reqwest::Client::builder()
        .timeout(Duration::from_secs(30))
        .build()
        .map_err(|e| e.to_string())?;
    let protocol = normalize_protocol(&request.protocol);
    if protocol == "kobold" {
        return Ok(vec!["koboldcpp".to_string()]);
    }
    if protocol == "ollama" {
        let response = client
            .get(format!("{base}/api/tags"))
            .send()
            .await
            .map_err(|e| format!("连接失败：{e}"))?;
        if !response.status().is_success() {
            return Err(format!(
                "获取 Ollama 模型失败（HTTP {}）",
                response.status().as_u16()
            ));
        }
        let body: Value = response
            .json()
            .await
            .map_err(|_| "Ollama 模型列表格式无法识别".to_string())?;
        let models = body
            .get("models")
            .and_then(Value::as_array)
            .map(|items| {
                items
                    .iter()
                    .filter_map(|m| m.get("name").and_then(Value::as_str).map(str::to_string))
                    .collect()
            })
            .unwrap_or_default();
        return Ok(models);
    }
    let anthropic = protocol == "anthropic";
    let mut models = Vec::new();
    let mut cursor: Option<String> = None;
    for _ in 0..20 {
        let mut call = client.get(format!("{base}/models"));
        if anthropic {
            call = call.header("anthropic-version", "2023-06-01");
            if !request.api_key.trim().is_empty() {
                call = call.header("x-api-key", request.api_key.trim());
            }
            if let Some(after) = &cursor {
                call = call.query(&[("after_id", after)]);
            }
        } else if !request.api_key.trim().is_empty() {
            call = call.bearer_auth(request.api_key.trim());
        }
        let response = call.send().await.map_err(|e| format!("连接失败：{e}"))?;
        if !response.status().is_success() {
            return Err(format!(
                "获取模型失败（HTTP {}）",
                response.status().as_u16()
            ));
        }
        let body: Value = response
            .json()
            .await
            .map_err(|_| "模型列表格式无法识别".to_string())?;
        let data = body
            .get("data")
            .and_then(Value::as_array)
            .ok_or_else(|| "接口未返回 data 模型列表".to_string())?;
        for item in data {
            if let Some(id) = item.get("id").and_then(Value::as_str) {
                if !id.trim().is_empty() && !models.iter().any(|m| m == id) {
                    models.push(id.to_string());
                }
            }
        }
        if !anthropic || body.get("has_more").and_then(Value::as_bool) != Some(true) {
            return Ok(models);
        }
        let next = body
            .get("last_id")
            .and_then(Value::as_str)
            .map(str::to_string);
        if next.is_none() || next == cursor {
            return Err("模型分页信息无效".into());
        }
        cursor = next;
    }
    Err("模型列表分页过多，请使用手动添加".into())
}

#[tauri::command]
async fn chat_stream<R: tauri::Runtime>(app: tauri::AppHandle<R>, request: ChatRequest) -> Result<(), String> {
    if request.base_url.trim().is_empty() {
        return Err("missing_base_url".into());
    }
    if request.model.trim().is_empty() {
        return Err("missing_model".into());
    }
    if request.stream_id.trim().is_empty() {
        return Err("missing_stream_id".into());
    }
    if request.api_key.trim().is_empty()
        && !is_local_base(&request.base_url)
        && normalize_protocol(&request.protocol) != "ollama"
        && normalize_protocol(&request.protocol) != "kobold"
    {
        return Err("missing_api_key".into());
    }

    let protocol = normalize_protocol(&request.protocol);
    let stream_id = request.stream_id.clone();
    let (tx, rx) = oneshot::channel::<()>();
    ABORT_MAP.lock().unwrap().insert(stream_id.clone(), tx);

    tauri::async_runtime::spawn(async move {
        run_stream(app, request, protocol, rx).await;
        ABORT_MAP.lock().unwrap().remove(&stream_id);
    });
    Ok(())
}

#[tauri::command]
fn chat_abort(stream_id: String) {
    if let Some(tx) = ABORT_MAP.lock().unwrap().remove(&stream_id) {
        let _ = tx.send(());
    }
}

async fn run_stream<R: tauri::Runtime>(
    app: tauri::AppHandle<R>,
    request: ChatRequest,
    protocol: &'static str,
    mut cancel: oneshot::Receiver<()>,
) {
    let sid = request.stream_id.clone();
    let base = request.base_url.trim().trim_end_matches('/').to_string();

    let client = match reqwest::Client::builder()
        .connect_timeout(Duration::from_secs(15))
        .timeout(Duration::from_secs(300))
        .build()
    {
        Ok(c) => c,
        Err(e) => {
            emit(
                &app,
                &sid,
                "error",
                None,
                Some(format!("无法创建 HTTP 客户端：{e}")),
            );
            return;
        }
    };

    let (url, body) = match protocol {
        "anthropic" => (format!("{base}/messages"), build_anthropic_body(&request)),
        "ollama" => (format!("{base}/api/chat"), build_ollama_body(&request)),
        "kobold" => (
            format!("{base}/api/v1/generate"),
            build_kobold_body(&request),
        ),
        _ => (
            format!("{base}/chat/completions"),
            build_openai_body(&request),
        ),
    };

    let mut builder = client.post(&url).json(&body);
    let key = request.api_key.trim();
    if protocol == "anthropic" {
        if !key.is_empty() {
            builder = builder.header("x-api-key", key);
        }
        builder = builder.header("anthropic-version", "2023-06-01");
    } else if !key.is_empty() {
        builder = builder.bearer_auth(key);
    }

    let started = std::time::Instant::now();
    emit_diagnostic(&app, &sid, Diagnostic { kind: "request".into(), url: Some(safe_url(&url)), status: None, duration_ms: None,
        content_type: None, error: None, usage: None, request_body: Some(body.to_string()) });
    let response = match builder.send().await {
        Ok(r) => r,
        Err(e) => {
            let message = if e.is_timeout() {
                "请求超时".to_string()
            } else {
                format!("无法连接上游：{e}")
            };
            emit(&app, &sid, "error", None, Some(message));
            return;
        }
    };

    let status = response.status();
    if !status.is_success() {
        let text = response.text().await.unwrap_or_default();
        emit(
            &app,
            &sid,
            "error",
            None,
            Some(format!(
                "上游返回 HTTP {}：{}",
                status.as_u16(),
                summarize_error(&text)
            )),
        );
        return;
    }

    let is_sse = response
        .headers()
        .get(reqwest::header::CONTENT_TYPE)
        .and_then(|v| v.to_str().ok())
        .map(|v| v.to_lowercase().contains("text/event-stream"))
        .unwrap_or(false);
    emit_diagnostic(&app, &sid, Diagnostic { kind: "response".into(), url: Some(safe_url(&url)), status: Some(status.as_u16()),
        duration_ms: Some(started.elapsed().as_millis()), content_type: response.headers().get(reqwest::header::CONTENT_TYPE).and_then(|v| v.to_str().ok()).map(str::to_string),
        error: None, usage: None, request_body: None });

    if protocol == "ollama" && !is_sse {
        match pump_ollama(response, &sid, &mut cancel, &app).await {
            StreamEnd::Aborted => emit(&app, &sid, "aborted", None, None),
            StreamEnd::Failed(message) => emit(&app, &sid, "error", None, Some(message)),
            StreamEnd::Done => emit(&app, &sid, "done", None, None),
        }
        return;
    }

    if !is_sse {
        // Some gateways ignore stream=true and reply with one JSON document.
        match response.text().await {
            Ok(text) => match extract_full_text(protocol, &text) {
                Ok(raw_content) if !raw_content.trim().is_empty() || extract_full_reasoning(protocol, &text).is_some() => {
                    if let Some(usage) = serde_json::from_str::<Value>(&text).ok().and_then(|v| v.get("usage").cloned()) {
                        emit_diagnostic(&app, &sid, Diagnostic { kind: "usage".into(), url: None, status: None, duration_ms: None,
                            content_type: None, error: None, usage: Some(usage), request_body: None });
                    }
                    let (clean_body, inline_reasoning) = split_think_text(&raw_content);
                    let full_reasoning = [extract_full_reasoning(protocol, &text), inline_reasoning].into_iter().flatten().filter(|r| !r.trim().is_empty()).collect::<Vec<_>>().join("\n\n");
                    if !full_reasoning.trim().is_empty() {
                        emit(&app, &sid, "reasoning", Some(full_reasoning), None);
                    }
                    if !clean_body.trim().is_empty() {
                        emit(&app, &sid, "delta", Some(clean_body), None);
                    }
                    emit(&app, &sid, "done", None, None);
                }
                Ok(_) => emit(&app, &sid, "error", None, Some("模型返回了空内容".into())),
                Err(e) => emit(&app, &sid, "error", None, Some(e)),
            },
            Err(e) => emit(
                &app,
                &sid,
                "error",
                None,
                Some(format!("读取响应失败：{e}")),
            ),
        }
        return;
    }

    let mut on_event = |event: StreamEvent| {
        let _ = app.emit("chat-stream", event);
    };
    match pump_sse(protocol, &sid, response, &mut cancel, &mut on_event).await {
        StreamEnd::Aborted => emit(&app, &sid, "aborted", None, None),
        StreamEnd::Failed(message) => emit(&app, &sid, "error", None, Some(message)),
        StreamEnd::Done => emit(&app, &sid, "done", None, None),
    }
}

enum StreamEnd {
    Done,
    Aborted,
    Failed(String),
}

async fn pump_ollama<R: tauri::Runtime>(
    mut response: reqwest::Response,
    sid: &str,
    cancel: &mut oneshot::Receiver<()>,
    app: &tauri::AppHandle<R>,
) -> StreamEnd {
    let mut buffer = String::new();
    loop {
        let chunk = tokio::select! {
            _ = &mut *cancel => return StreamEnd::Aborted,
            result = response.chunk() => result,
        };
        let Some(bytes) = (match chunk {
            Ok(value) => value,
            Err(error) => return StreamEnd::Failed(format!("读取 Ollama 流失败：{error}")),
        }) else {
            break;
        };
        buffer.push_str(&String::from_utf8_lossy(&bytes));
        while let Some(index) = buffer.find('\n') {
            let line = buffer[..index].trim().to_string();
            buffer.drain(..=index);
            if line.is_empty() {
                continue;
            }
            let value: Value = match serde_json::from_str(&line) {
                Ok(value) => value,
                Err(error) => return StreamEnd::Failed(format!("无法解析 Ollama 流：{error}")),
            };
            if let Some(error) = value.get("error").and_then(Value::as_str) {
                return StreamEnd::Failed(error.to_string());
            }
            if let Some(think) = value.pointer("/message/thinking").and_then(Value::as_str) {
                if !think.is_empty() {
                    emit(app, sid, "reasoning", Some(think.to_string()), None);
                }
            }
            if let Some(text) = value.pointer("/message/content").and_then(Value::as_str) {
                if !text.is_empty() {
                    emit(app, sid, "delta", Some(text.to_string()), None);
                }
            }
            if value.get("done").and_then(Value::as_bool) == Some(true) {
                emit_diagnostic(app, sid, Diagnostic { kind: "usage".into(), url: None, status: None, duration_ms: None,
                    content_type: None, error: None, usage: Some(value.clone()), request_body: None });
                return StreamEnd::Done;
            }
        }
    }
    if !buffer.trim().is_empty() {
        let value: Value = match serde_json::from_str(buffer.trim()) {
            Ok(value) => value,
            Err(error) => return StreamEnd::Failed(format!("无法解析 Ollama 尾部：{error}")),
        };
        if let Some(think) = value.pointer("/message/thinking").and_then(Value::as_str) {
            if !think.is_empty() {
                emit(app, sid, "reasoning", Some(think.to_string()), None);
            }
        }
        if let Some(text) = value.pointer("/message/content").and_then(Value::as_str) {
            if !text.is_empty() {
                emit(app, sid, "delta", Some(text.to_string()), None);
            }
        }
    }
    StreamEnd::Done
}

fn stream_event(
    stream_id: &str,
    kind: &str,
    text: Option<String>,
    message: Option<String>,
) -> StreamEvent {
    StreamEvent {
        stream_id: stream_id.to_string(),
        kind: kind.to_string(),
        text,
        message,
        diagnostic: None,
    }
}

fn merge_usage(current: &mut Option<Value>, incoming: &Value) {
    let target = current.get_or_insert_with(|| json!({}));
    for (from, to) in [("input_tokens", "prompt_tokens"), ("output_tokens", "completion_tokens"), ("prompt_eval_count", "prompt_tokens"), ("eval_count", "completion_tokens"), ("prompt_tokens", "prompt_tokens"), ("completion_tokens", "completion_tokens"), ("total_tokens", "total_tokens")] {
        if let Some(number) = incoming.get(from).and_then(Value::as_u64) { target[to] = json!(number); }
    }
    let input = target.get("prompt_tokens").and_then(Value::as_u64);
    let output = target.get("completion_tokens").and_then(Value::as_u64);
    if let (Some(input), Some(output)) = (input, output) { target["total_tokens"] = json!(input + output); }
}

/// Reads an SSE response body chunk by chunk until it finishes, fails, or
/// `cancel` fires. Emits one event per content delta through `on_event`.
async fn pump_sse<F: FnMut(StreamEvent)>(
    protocol: &'static str,
    sid: &str,
    mut response: reqwest::Response,
    cancel: &mut oneshot::Receiver<()>,
    on_event: &mut F,
) -> StreamEnd {
    let mut buf = String::new();
    let mut event_name: Option<String> = None;
    let mut data_lines: Vec<String> = Vec::new();
    let mut acc = String::new();
    let mut done = false;
    let mut aborted = false;
    let mut failed: Option<String> = None;
    let mut usage: Option<Value> = None;
    'outer: loop {
        tokio::select! {
            _ = &mut *cancel => {
                aborted = true;
                break;
            }
            chunk = response.chunk() => {
                match chunk {
                    Ok(None) => break,
                    Ok(Some(bytes)) => {
                        buf.push_str(&String::from_utf8_lossy(&bytes));
                        while let Some(pos) = buf.find('\n') {
                            let mut line = buf[..pos].to_string();
                            buf.drain(..=pos);
                            if line.ends_with('\r') {
                                line.pop();
                            }
                            if line.is_empty() {
                                let data = data_lines.join("\n");
                                if let Ok(value) = serde_json::from_str::<Value>(&data) {
                                    if let Some(u) = value.get("usage") { merge_usage(&mut usage, u); }
                                    if value.get("type").and_then(Value::as_str) == Some("message_start") {
                                        if let Some(u) = value.pointer("/message/usage") { merge_usage(&mut usage, u); }
                                    }
                                }
                                if let Some(outcome) =
                                    dispatch_sse(protocol, event_name.take().as_deref(), &data_lines, &mut acc)
                                {
                                    data_lines.clear();
                                    match outcome {
                                        SseOutcome::Continue => {}
                                        SseOutcome::Delta(text) => {
                                            on_event(stream_event(sid, "delta", Some(text), None));
                                        }
                                        SseOutcome::Both(think, text) => {
                                            on_event(stream_event(sid, "reasoning", Some(think), None));
                                            on_event(stream_event(sid, "delta", Some(text), None));
                                        }
                                        SseOutcome::Reasoning(text) => {
                                            on_event(stream_event(sid, "reasoning", Some(text), None));
                                        }
                                        SseOutcome::Done => {
                                            done = true;
                                            break 'outer;
                                        }
                                        SseOutcome::Error(message) => {
                                            failed = Some(message);
                                            break 'outer;
                                        }
                                    }
                                } else {
                                    data_lines.clear();
                                }
                                continue;
                            }
                            if let Some(rest) = line.strip_prefix("event:") {
                                event_name = Some(rest.trim().to_string());
                            } else if let Some(rest) = line.strip_prefix("data:") {
                                data_lines.push(rest.strip_prefix(' ').unwrap_or(rest).to_string());
                            }
                        }
                    }
                    Err(e) => {
                        failed = Some(format!("读取流失败：{e}"));
                        break;
                    }
                }
            }
        }
    }

    // Flush an unterminated trailing event (stream ended without a blank line).
    if !aborted && !done && failed.is_none() && !data_lines.is_empty() {
        if let Some(outcome) = dispatch_sse(
            protocol,
            event_name.take().as_deref(),
            &data_lines,
            &mut acc,
        ) {
            match outcome {
                SseOutcome::Delta(text) => on_event(stream_event(sid, "delta", Some(text), None)),
                SseOutcome::Reasoning(text) => on_event(stream_event(sid, "reasoning", Some(text), None)),
                SseOutcome::Both(think, text) => {
                    on_event(stream_event(sid, "reasoning", Some(think), None));
                    on_event(stream_event(sid, "delta", Some(text), None));
                }
                SseOutcome::Done => done = true,
                SseOutcome::Error(message) => failed = Some(message),
                SseOutcome::Continue => {}
            }
        }
    }
    let _ = (acc, done);
    if let Some(usage) = usage {
        on_event(StreamEvent { stream_id: sid.to_string(), kind: "diagnostic".into(), text: None, message: None,
            diagnostic: Some(Diagnostic { kind: "usage".into(), url: None, status: None, duration_ms: None,
                content_type: None, error: None, usage: Some(usage), request_body: None }) });
    }

    if aborted {
        StreamEnd::Aborted
    } else if let Some(message) = failed {
        StreamEnd::Failed(message)
    } else {
        StreamEnd::Done
    }
}

enum SseOutcome {
    Continue,
    Delta(String),
    Reasoning(String),
    Both(String, String),
    Done,
    Error(String),
}

/// Consumes one SSE event block (the data lines between two blank lines).
fn dispatch_sse(
    protocol: &str,
    event: Option<&str>,
    data_lines: &[String],
    acc: &mut String,
) -> Option<SseOutcome> {
    if data_lines.is_empty() {
        return None;
    }
    let data = data_lines.join("\n");
    let trimmed = data.trim();
    if trimmed.is_empty() {
        return None;
    }
    if trimmed == "[DONE]" {
        return Some(SseOutcome::Done);
    }
    let value: Value = match serde_json::from_str(trimmed) {
        Ok(v) => v,
        Err(_) => return Some(SseOutcome::Continue),
    };

    if protocol == "anthropic" {
        let kind = event
            .map(|s| s.to_string())
            .filter(|s| !s.is_empty())
            .or_else(|| {
                value
                    .get("type")
                    .and_then(|t| t.as_str())
                    .map(|s| s.to_string())
            })
            .unwrap_or_default();
        match kind.as_str() {
            "content_block_delta" => {
                let delta_type = value.pointer("/delta/type").and_then(|t| t.as_str()).unwrap_or("");
                if delta_type == "thinking_delta" {
                    let think = value.pointer("/delta/thinking").and_then(|t| t.as_str()).unwrap_or("");
                    return if think.is_empty() { Some(SseOutcome::Continue) } else { Some(SseOutcome::Reasoning(think.to_string())) };
                }
                let text = value
                    .pointer("/delta/text")
                    .and_then(|t| t.as_str())
                    .unwrap_or("");
                if text.is_empty() {
                    Some(SseOutcome::Continue)
                } else {
                    acc.push_str(text);
                    Some(SseOutcome::Delta(text.to_string()))
                }
            }
            "content_block_start" => {
                if value.pointer("/content_block/type").and_then(|t| t.as_str()) == Some("thinking") {
                    let think = value.pointer("/content_block/thinking").and_then(|t| t.as_str()).unwrap_or("");
                    return if think.is_empty() { Some(SseOutcome::Continue) } else { Some(SseOutcome::Reasoning(think.to_string())) };
                }
                let text = value
                    .pointer("/content_block/text")
                    .and_then(|t| t.as_str())
                    .unwrap_or("");
                if text.is_empty() {
                    Some(SseOutcome::Continue)
                } else {
                    acc.push_str(text);
                    Some(SseOutcome::Delta(text.to_string()))
                }
            }
            "message_stop" => Some(SseOutcome::Done),
            "error" => {
                let msg = value
                    .pointer("/error/message")
                    .and_then(|m| m.as_str())
                    .unwrap_or("上游返回错误事件");
                Some(SseOutcome::Error(msg.to_string()))
            }
            _ => Some(SseOutcome::Continue),
        }
    } else if protocol == "ollama" {
        let think = value.pointer("/message/thinking").and_then(|v| v.as_str()).unwrap_or("");
        let o_text = value.pointer("/message/content").and_then(|c| c.as_str()).unwrap_or("");
        if !think.is_empty() {
            if !o_text.is_empty() {
                acc.push_str(o_text);
                return Some(SseOutcome::Both(think.to_string(), o_text.to_string()));
            }
            return Some(SseOutcome::Reasoning(think.to_string()));
        }
        let text = o_text;
        if text.is_empty() {
            Some(SseOutcome::Continue)
        } else {
            acc.push_str(text);
            Some(SseOutcome::Delta(text.to_string()))
        }
    } else {
        let has_error = value.get("error").map(|e| !e.is_null()).unwrap_or(false);
        if value.get("type").and_then(|t| t.as_str()) == Some("error") || has_error {
            let msg = value
                .pointer("/error/message")
                .and_then(|m| m.as_str())
                .or_else(|| value.get("message").and_then(|m| m.as_str()))
                .unwrap_or("上游返回错误");
            return Some(SseOutcome::Error(msg.to_string()));
        }
        let mut think_part = String::new();
        for key in ["reasoning_content", "reasoning", "reasoning_text"] {
            if let Some(r) = value.pointer(&format!("/choices/0/delta/{key}")).and_then(|v| v.as_str()) {
                if !r.is_empty() {
                    think_part = r.to_string();
                    break;
                }
            }
        }
        let raw_text = value
            .pointer("/choices/0/delta/content")
            .and_then(|c| c.as_str())
            .unwrap_or("");
        if !think_part.is_empty() {
            if !raw_text.is_empty() {
                acc.push_str(raw_text);
                return Some(SseOutcome::Both(think_part, raw_text.to_string()));
            }
            return Some(SseOutcome::Reasoning(think_part));
        }
        let text = raw_text;
        if text.is_empty() {
            // Role-only or finish_reason chunks: wait for [DONE] / stream end.
            Some(SseOutcome::Continue)
        } else {
            acc.push_str(text);
            Some(SseOutcome::Delta(text.to_string()))
        }
    }
}

fn build_openai_body(req: &ChatRequest) -> Value {
    let messages: Vec<Value> = req
        .messages
        .iter()
        .map(|m| json!({ "role": m.role, "content": m.content }))
        .collect();
    let mut body = json!({
        "model": req.model.trim(),
        "messages": messages,
        "stream": true,
        "stream_options": { "include_usage": true },
    });
    let reasoning = req.reasoning_mode.as_deref();
    if reasoning == Some("effort") {
        if let Some(effort) = &req.reasoning_effort {
            body["reasoning_effort"] = json!(effort);
        }
    } else if reasoning == Some("thinking") {
        body["thinking"] = json!({ "type": "enabled" });
    }
    if reasoning.is_none() {
        if let Some(t) = req.temperature {
            body["temperature"] = json!(t);
        }
        if let Some(p) = req.top_p {
            body["top_p"] = json!(p);
        }
        if let Some(p) = req.frequency_penalty {
            body["frequency_penalty"] = json!(p);
        }
        if let Some(p) = req.presence_penalty {
            body["presence_penalty"] = json!(p);
        }
        if let Some(k) = req.top_k {
            body["top_k"] = json!(k);
        }
        if let Some(p) = req.repetition_penalty {
            body["repetition_penalty"] = json!(p);
        }
        if let Some(seed) = req.seed {
            body["seed"] = json!(seed);
        }
        if let Some(stop) = &req.stop_sequences {
            body["stop"] = json!(stop);
        }
    }
    if let Some(m) = req.max_tokens {
        if reasoning == Some("effort") {
            body["max_completion_tokens"] = json!(m);
        } else {
            body["max_tokens"] = json!(m);
        }
    }
    body
}

fn build_ollama_body(req: &ChatRequest) -> Value {
    let messages: Vec<Value> = req
        .messages
        .iter()
        .map(|m| json!({"role": m.role, "content": m.content}))
        .collect();
    let mut options = json!({});
    if let Some(t) = req.temperature {
        options["temperature"] = json!(t);
    }
    if let Some(p) = req.top_p {
        options["top_p"] = json!(p);
    }
    if let Some(k) = req.top_k {
        options["top_k"] = json!(k);
    }
    if let Some(n) = req.max_tokens {
        options["num_predict"] = json!(n);
    }
    if let Some(p) = req.repetition_penalty {
        options["repeat_penalty"] = json!(p);
    }
    if let Some(seed) = req.seed {
        options["seed"] = json!(seed);
    }
    if let Some(stop) = &req.stop_sequences {
        options["stop"] = json!(stop);
    }
    json!({ "model": req.model.trim(), "messages": messages, "stream": true, "options": options })
}

fn build_kobold_body(req: &ChatRequest) -> Value {
    let prompt = req
        .messages
        .iter()
        .map(|m| format!("{}: {}", m.role, m.content))
        .collect::<Vec<_>>()
        .join("\n");
    let mut body = json!({ "prompt": prompt, "max_context_length": 4096, "max_length": req.max_tokens.unwrap_or(2048), "quiet": true, "stop_sequence": req.stop_sequences.clone().unwrap_or_default() });
    if let Some(t) = req.temperature {
        body["temperature"] = json!(t);
    }
    if let Some(p) = req.top_p {
        body["top_p"] = json!(p);
    }
    if let Some(k) = req.top_k {
        body["top_k"] = json!(k);
    }
    if let Some(p) = req.repetition_penalty {
        body["rep_pen"] = json!(p);
    }
    if let Some(seed) = req.seed {
        body["seed"] = json!(seed);
    }
    body
}

fn build_anthropic_body(req: &ChatRequest) -> Value {
    let (system, messages) = split_anthropic_messages(&req.messages);
    let mut body = json!({
        "model": req.model.trim(),
        "max_tokens": req.max_tokens.unwrap_or(2048),
        "messages": messages,
        "stream": true,
    });
    if !system.is_empty() {
        body["system"] = json!(system);
    }
    if req.reasoning_mode.as_deref() == Some("anthropic") {
        let budget = req.thinking_budget.unwrap_or(4096).max(1024);
        body["thinking"] = json!({ "type": "enabled", "budget_tokens": budget });
        body["max_tokens"] = json!(req.max_tokens.unwrap_or(8192).max(budget + 1024));
    } else {
        if let Some(t) = req.temperature {
            body["temperature"] = json!(t.clamp(0.0, 1.0));
        }
        if let Some(p) = req.top_p {
            body["top_p"] = json!(p);
        }
        if let Some(k) = req.top_k {
            body["top_k"] = json!(k);
        }
    }
    if let Some(stop) = &req.stop_sequences {
        body["stop_sequences"] = json!(stop);
    }
    body
}

    // Anthropic permits a single top-level system prompt; leading system
    // messages move there, while depth instructions retain their position.
fn split_anthropic_messages(messages: &[ChatMessage]) -> (String, Vec<Value>) {
    let mut system = String::new();
    let mut merged: Vec<(String, String)> = Vec::new();
    // Leading system messages belong in Anthropic's system field. In-chat
    // instructions remain at their requested depth, wrapped as a user turn.
    let mut in_history = false;
    for m in messages {
        let text = m.content.trim();
        if text.is_empty() { continue; }
        let role = m.role.as_str();
        if (role == "system" || role == "developer") && !in_history {
            if !system.is_empty() { system.push_str("\n\n"); }
            system.push_str(text);
            continue;
        }
        in_history = true;
        let norm = if role == "assistant" { "assistant" } else { "user" };
        let content = if role == "system" || role == "developer" {
            format!("[System prompt]\n{text}")
        } else { text.to_string() };
        if let Some(last) = merged.last_mut() {
            if last.0 == norm {
                last.1.push_str("\n\n");
                last.1.push_str(&content);
                continue;
            }
        }
        merged.push((norm.to_string(), content));
    }
    if merged
        .first()
        .map(|(r, _)| r == "assistant")
        .unwrap_or(false)
    {
        merged.insert(0, ("user".to_string(), "（对话开始）".to_string()));
    }
    let messages = merged
        .into_iter()
        .map(|(role, content)| json!({ "role": role, "content": content }))
        .collect();
    (system, messages)
}

fn extract_full_text(protocol: &str, body: &str) -> Result<String, String> {
    let value: Value = serde_json::from_str(body)
        .map_err(|_| format!("无法解析响应：{}", summarize_error(body)))?;
    if let Some(err) = value.get("error").filter(|e| !e.is_null()) {
        let msg = err
            .get("message")
            .and_then(|m| m.as_str())
            .map(|s| s.to_string())
            .unwrap_or_else(|| err.to_string());
        return Err(format!(
            "上游返回错误：{}",
            msg.chars().take(300).collect::<String>()
        ));
    }
    if protocol == "ollama" {
        return Ok(value
            .pointer("/message/content")
            .and_then(|c| c.as_str())
            .unwrap_or("")
            .to_string());
    }
    if protocol == "kobold" {
        return Ok(value
            .pointer("/results/0/text")
            .and_then(|c| c.as_str())
            .unwrap_or("")
            .to_string());
    }
    if protocol == "anthropic" {
        let mut out = String::new();
        if let Some(items) = value.get("content").and_then(|c| c.as_array()) {
            for item in items {
                if item.get("type").and_then(|t| t.as_str()) == Some("text") {
                    if let Some(t) = item.get("text").and_then(|t| t.as_str()) {
                        out.push_str(t);
                    }
                }
            }
        }
        return Ok(out);
    }
    Ok(value
        .pointer("/choices/0/message/content")
        .and_then(|c| c.as_str())
        .unwrap_or("")
        .to_string())
}

fn summarize_error(raw: &str) -> String {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return "空响应".to_string();
    }
    if let Ok(v) = serde_json::from_str::<Value>(trimmed) {
        let msg = v
            .pointer("/error/message")
            .and_then(|m| m.as_str())
            .or_else(|| v.get("message").and_then(|m| m.as_str()))
            .or_else(|| v.get("detail").and_then(|m| m.as_str()))
            .or_else(|| v.pointer("/error/msg").and_then(|m| m.as_str()));
        if let Some(m) = msg {
            return m.chars().take(300).collect();
        }
    }
    trimmed.chars().take(300).collect()
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]

// ---------------------------------------------------------------------------
// API TTS (/audio/speech) & API Images (/images/generations)
// ---------------------------------------------------------------------------

use base64::Engine as _;

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
struct TtsApiRequest {
    base_url: String,
    api_key: Option<String>,
    model: String,
    voice: String,
    input: String,
    speed: Option<f32>,
    response_format: Option<String>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
struct TtsApiResponse {
    audio_base64: String,
    mime_type: String,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
struct ImageApiRequest {
    base_url: String,
    api_key: Option<String>,
    model: String,
    prompt: String,
    size: Option<String>,
    quality: Option<String>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
struct GeneratedImageData {
    data_base64: String,
    mime_type: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    revised_prompt: Option<String>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
struct ImageApiResponse {
    images: Vec<GeneratedImageData>,
}

#[derive(Debug, Clone, PartialEq)]
struct ParsedImageItem {
    b64: Option<String>,
    url: Option<String>,
    revised_prompt: Option<String>,
}

fn api_endpoint_url(base_url: &str, suffix: &str) -> Result<String, String> {
    let mut trimmed = base_url.trim().trim_end_matches('/').to_string();
    for chat_suffix in ["/chat/completions", "/completions"] {
        if trimmed.to_lowercase().ends_with(chat_suffix) {
            trimmed = trimmed[..trimmed.len() - chat_suffix.len()].trim_end_matches('/').to_string();
        }
    }
    let parsed = reqwest::Url::parse(&trimmed).map_err(|e| format!("接口地址不是合法 URL：{e}"))?;
    if parsed.scheme() != "http" && parsed.scheme() != "https" {
        return Err("接口地址协议必须为 http 或 https".into());
    }
    let lower = trimmed.to_lowercase();
    let suffix_lower = suffix.to_lowercase();
    if lower.ends_with(&suffix_lower) {
        return Ok(trimmed);
    }
    if suffix_lower == "/audio/speech" && lower.ends_with("/audio") {
        return Ok(format!("{trimmed}/speech"));
    }
    Ok(format!("{trimmed}{suffix}"))
}

fn build_tts_body(req: &TtsApiRequest) -> Value {
    let mut body = json!({
        "model": req.model.trim(),
        "voice": req.voice.trim(),
        "input": req.input,
        "response_format": req.response_format.as_deref().filter(|s| !s.trim().is_empty()).unwrap_or("mp3"),
    });
    if let Some(speed) = req.speed {
        if speed.is_finite() {
            body["speed"] = json!((speed.clamp(0.25, 4.0) * 100.0).round() / 100.0);
        }
    }
    body
}

fn tts_mime_for(format: &str) -> &'static str {
    match format {
        "wav" => "audio/wav",
        "opus" => "audio/ogg",
        "flac" => "audio/flac",
        "aac" => "audio/aac",
        _ => "audio/mpeg",
    }
}

fn build_image_body(req: &ImageApiRequest) -> Value {
    let mut body = json!({
        "model": req.model.trim(),
        "prompt": req.prompt.trim(),
        "n": 1,
    });
    if let Some(size) = req.size.as_deref().map(str::trim).filter(|s| !s.is_empty() && *s != "auto") {
        body["size"] = json!(size);
    }
    if let Some(q) = req.quality.as_deref().map(str::trim).filter(|s| !s.is_empty() && *s != "auto") {
        body["quality"] = json!(q);
    }
    body
}

fn parse_image_items(value: &Value) -> Result<Vec<ParsedImageItem>, String> {
    if let Some(err) = value.get("error") {
        let msg = err.get("message").and_then(Value::as_str).unwrap_or("上游返回错误");
        return Err(format!("生图接口返回错误：{msg}"));
    }
    let data = value.get("data").and_then(Value::as_array).ok_or_else(|| "生图接口响应缺少 data 数组".to_string())?;
    let mut out = Vec::new();
    for item in data {
        let b64 = item.get("b64_json").and_then(Value::as_str).map(str::to_string).filter(|s| !s.trim().is_empty());
        let url = item.get("url").and_then(Value::as_str).map(str::to_string).filter(|s| !s.trim().is_empty());
        if b64.is_none() && url.is_none() { continue; }
        out.push(ParsedImageItem {
            b64, url,
            revised_prompt: item.get("revised_prompt").and_then(Value::as_str).map(str::to_string),
        });
    }
    if out.is_empty() { return Err("生图接口没有返回图片（b64_json 或 url 均为空）".into()); }
    Ok(out)
}

fn image_mime_from_bytes(bytes: &[u8]) -> &'static str {
    if bytes.starts_with(&[0x89, b'P', b'N', b'G']) { "image/png" }
    else if bytes.starts_with(&[0xFF, 0xD8, 0xFF]) { "image/jpeg" }
    else if bytes.starts_with(b"GIF8") { "image/gif" }
    else if bytes.len() >= 12 && &bytes[..4] == b"RIFF" && &bytes[8..12] == b"WEBP" { "image/webp" }
    else { "image/png" }
}

fn clean_error_text(raw: &str) -> String {
    raw.chars().take(300).collect()
}

#[tauri::command]
async fn tts_synthesize(request: TtsApiRequest) -> Result<TtsApiResponse, String> {
    if request.model.trim().is_empty() || request.voice.trim().is_empty() {
        return Err("TTS 模型与音色不能为空".into());
    }
    if request.input.trim().is_empty() || request.input.chars().count() > 6000 {
        return Err("TTS 朗读文本为空或超过 6000 字上限".into());
    }
    let url = api_endpoint_url(&request.base_url, "/audio/speech")?;
    let client = reqwest::Client::builder().timeout(Duration::from_secs(90)).build().map_err(|e| e.to_string())?;
    let mut req = client.post(&url).header("Content-Type", "application/json").json(&build_tts_body(&request));
    if let Some(key) = request.api_key.as_deref().filter(|k| !k.trim().is_empty()) {
        req = req.bearer_auth(key);
    }
    let resp = req.send().await.map_err(|e| format!("TTS 请求失败：{e}"))?;
    let status = resp.status();
    let content_type = resp.headers().get(reqwest::header::CONTENT_TYPE).and_then(|v| v.to_str().ok()).unwrap_or("").to_string();
    let bytes = resp.bytes().await.map_err(|e| format!("读取 TTS 音频失败：{e}"))?;
    if !status.is_success() {
        let text = String::from_utf8_lossy(&bytes);
        return Err(format!("TTS 接口错误（HTTP {}）：{}", status.as_u16(), clean_error_text(&text)));
    }
    let format = request.response_format.as_deref().unwrap_or("mp3");
    let audio_bytes: Vec<u8> = if content_type.contains("application/json") {
        let val: Value = serde_json::from_slice(&bytes).map_err(|_| format!("TTS 返回了非音频 JSON：{}", clean_error_text(&String::from_utf8_lossy(&bytes))))?;
        if let Some(err) = val.get("error") {
            return Err(format!("TTS 接口返回错误：{}", clean_error_text(&err.to_string())));
        }
        let b64 = ["audio_base64", "audio", "data"].iter().find_map(|k| val.get(k).and_then(Value::as_str)).ok_or_else(|| "TTS JSON 响应中未找到 audio 音频字段".to_string())?;
        base64::engine::general_purpose::STANDARD.decode(b64.trim()).map_err(|e| format!("TTS 音频 base64 解码失败：{e}"))?
    } else {
        bytes.to_vec()
    };
    if audio_bytes.is_empty() || audio_bytes.len() > 30 * 1024 * 1024 {
        return Err("TTS 返回音频为空或超过 30 MB 上限".into());
    }
    let mime_type = if content_type.starts_with("audio/") {
        content_type.split(';').next().unwrap_or("audio/mpeg").trim().to_string()
    } else {
        tts_mime_for(format).to_string()
    };
    Ok(TtsApiResponse { audio_base64: base64::engine::general_purpose::STANDARD.encode(audio_bytes), mime_type })
}

#[tauri::command]
async fn image_generate(request: ImageApiRequest) -> Result<ImageApiResponse, String> {
    if request.model.trim().is_empty() || request.prompt.trim().is_empty() || request.prompt.chars().count() > 4000 {
        return Err("生图模型或提示词为空（或超过 4000 字上限）".into());
    }
    let url = api_endpoint_url(&request.base_url, "/images/generations")?;
    let client = reqwest::Client::builder().timeout(Duration::from_secs(180)).build().map_err(|e| e.to_string())?;
    let mut req = client.post(&url).header("Content-Type", "application/json").json(&build_image_body(&request));
    if let Some(key) = request.api_key.as_deref().filter(|k| !k.trim().is_empty()) {
        req = req.bearer_auth(key);
    }
    let resp = req.send().await.map_err(|e| format!("生图请求失败：{e}"))?;
    let status = resp.status();
    let text = resp.text().await.map_err(|e| format!("读取生图响应失败：{e}"))?;
    if !status.is_success() {
        return Err(format!("生图接口错误（HTTP {}）：{}", status.as_u16(), clean_error_text(&text)));
    }
    let value: Value = serde_json::from_str(&text).map_err(|e| format!("生图响应不是有效 JSON（{e}）：{}", clean_error_text(&text)))?;
    let items = parse_image_items(&value)?;
    let mut images = Vec::new();
    for item in items.into_iter().take(2) {
        let raw_bytes = if let Some(b64) = item.b64 {
            let cleaned: String = b64.chars().filter(|c| !c.is_whitespace()).collect();
            base64::engine::general_purpose::STANDARD.decode(cleaned).map_err(|e| format!("生图 b64_json 解码失败：{e}"))?
        } else if let Some(img_url) = item.url {
            let parsed = reqwest::Url::parse(&img_url).map_err(|e| format!("生图 URL 非法：{e}"))?;
            if parsed.scheme() != "http" && parsed.scheme() != "https" {
                return Err("生图 URL 协议仅支持 http/https".into());
            }
            // 下载第三方 CDN 图片时不携带 API Key，避免凭据泄露
            let img_resp = client.get(&img_url).send().await.map_err(|e| format!("下载生成图片失败：{e}"))?;
            if !img_resp.status().is_success() {
                return Err(format!("下载生成图片失败（HTTP {}）", img_resp.status().as_u16()));
            }
            img_resp.bytes().await.map_err(|e| format!("读取生成图片字节失败：{e}"))?.to_vec()
        } else { continue };
        if raw_bytes.is_empty() || raw_bytes.len() > 25 * 1024 * 1024 {
            return Err("生成图片字节为空或超过 25 MB 上限".into());
        }
        let mime = image_mime_from_bytes(&raw_bytes).to_string();
        images.push(GeneratedImageData {
            data_base64: base64::engine::general_purpose::STANDARD.encode(raw_bytes),
            mime_type: mime,
            revised_prompt: item.revised_prompt,
        });
    }
    if images.is_empty() { return Err("未获得可用图片".into()); }
    Ok(ImageApiResponse { images })
}


// ---- 隔离状态栏（statusbar:// 协议 + 不透明源 sandbox iframe） ----
static STATUSBAR_STORE: std::sync::OnceLock<std::sync::Mutex<(Vec<String>, HashMap<String, String>)>> = std::sync::OnceLock::new();

fn statusbar_store() -> &'static std::sync::Mutex<(Vec<String>, HashMap<String, String>)> {
    STATUSBAR_STORE.get_or_init(|| std::sync::Mutex::new((Vec::new(), HashMap::new())))
}

const STATUSBAR_CSP: &str = "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline' https: http:; img-src data: blob: https: http:; font-src data: https: http:; media-src data: blob:; connect-src 'none'; object-src 'none'; base-uri 'none'; form-action 'none'; frame-ancestors *";

fn find_ci(haystack: &[u8], needle: &[u8], from: usize) -> Option<usize> {
    if from >= haystack.len() || needle.is_empty() || from + needle.len() > haystack.len() { return None; }
    (from..=(haystack.len() - needle.len())).find(|&i| haystack[i..i + needle.len()].eq_ignore_ascii_case(needle))
}

fn extract_inline_scripts_and_strip_base(html: &str) -> (String, Vec<String>) {
    let raw = html.as_bytes();
    let mut clean = Vec::with_capacity(raw.len());
    let mut scripts: Vec<String> = Vec::new();
    let mut pos = 0usize;
    while pos < raw.len() {
        if let Some(script_pos) = find_ci(raw, b"<script", pos) {
            if let Some(base_pos) = find_ci(raw, b"<base", pos) {
                if base_pos < script_pos {
                    clean.extend_from_slice(&raw[pos..base_pos]);
                    if let Some(end) = find_ci(raw, b">", base_pos) {
                        pos = end + 1;
                        continue;
                    }
                }
            }
            clean.extend_from_slice(&raw[pos..script_pos]);
            let Some(tag_end) = find_ci(raw, b">", script_pos) else {
                pos = script_pos + 7;
                continue;
            };
            let open_tag = &html[script_pos..tag_end];
            let close_rel = find_ci(raw, b"</script", tag_end + 1);
            let close_end = close_rel.and_then(|cs| find_ci(raw, b">", cs));
            if open_tag.to_lowercase().contains("src=") {
                // 外部脚本一律不加载（CSP 也只放行内联脚本），直接移除标签。
            } else if let Some(cs) = close_rel.filter(|_| close_end.is_some()) {
                if scripts.len() < 30 {
                    let body = String::from_utf8_lossy(&raw[tag_end + 1..cs]).to_string();
                    if body.len() <= 128 * 1024 && !body.trim().is_empty() { scripts.push(body); }
                }
            }
            pos = close_end.map(|e| e + 1).unwrap_or(tag_end + 1);
        } else {
            if let Some(base_pos) = find_ci(raw, b"<base", pos) {
                clean.extend_from_slice(&raw[pos..base_pos]);
                pos = find_ci(raw, b">", base_pos).map(|e| e + 1).unwrap_or(raw.len());
                continue;
            }
            clean.extend_from_slice(&raw[pos..]);
            break;
        }
    }
    (String::from_utf8_lossy(&clean).to_string(), scripts)
}

fn build_statusbar_document(card_html: &str, token: &str) -> String {
    let (clean_html, scripts) = extract_inline_scripts_and_strip_base(card_html);
    let token_json = serde_json::to_string(token).unwrap_or_else(|_| "\"\"".to_string());
    let scripts_json = serde_json::to_string(&scripts).unwrap_or_else(|_| "[]".to_string()).replace('<', "\\u003c");
    let mut doc = String::with_capacity(card_html.len() + 2600);
    doc.push_str("<!doctype html><html><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">");
    doc.push_str("<meta http-equiv=\"Content-Security-Policy\" content=\"");
    doc.push_str(STATUSBAR_CSP);
    doc.push_str("\"><style>html,body{margin:0;padding:0;background:transparent;}</style></head><body>");
    doc.push_str(&clean_html);
    doc.push_str("<script>(function(){var TOKEN=");
    doc.push_str(&token_json);
    doc.push_str(";var SCRIPTS=");
    doc.push_str(&scripts_json);
    doc.push_str(r#";var scriptsRan=false;window.stat_data={};window.variables={};window.__ATELIER_STATE__=null;
window.getAtelierState=function(){return window.__ATELIER_STATE__||{};};
window.getVariables=function(){var v={};var s=window.variables||{};for(var k in s){v[k]=s[k];}v.stat_data=window.stat_data||{};return v;};
if(!window.Mvu){window.Mvu={getMvuData:function(){return {stat_data:window.stat_data};}};}
if(!window.SillyTavern){window.SillyTavern={getContext:function(){var st=window.__ATELIER_STATE__||{};return {chat:st.chat||[],characters:[],name2:st.characterName||'',name1:st.userName||''};}};}
function applyState(d){window.__ATELIER_STATE__=d.state||{};window.stat_data=window.__ATELIER_STATE__.statData||{};window.variables=window.__ATELIER_STATE__.variables||{};}
function runScripts(){if(scriptsRan){return;}scriptsRan=true;for(var i=0;i<SCRIPTS.length;i++){try{var el=document.createElement('script');el.textContent=SCRIPTS[i];(document.body||document.documentElement).appendChild(el);el.remove();}catch(err){console.error('statusbar script error',err);}}
try{document.dispatchEvent(new Event('DOMContentLoaded'));}catch(e){}window.dispatchEvent(new CustomEvent('atelier-state',{detail:window.__ATELIER_STATE__}));}
window.addEventListener('message',function(e){var d=e.data;if(!d||e.source!==window.parent||d.source!=='atelier-statusbar'||d.type!=='state'||d.token!==TOKEN){return;}applyState(d);if(!scriptsRan){runScripts();}else{window.dispatchEvent(new CustomEvent('atelier-state',{detail:window.__ATELIER_STATE__}));}setTimeout(reportHeight,60);});
if(window.parent!==window){window.parent.postMessage({source:'atelier-statusbar',type:'ready',token:TOKEN},'*');}
function reportHeight(){try{var h=Math.max(document.body?document.body.scrollHeight:0,document.documentElement?document.documentElement.scrollHeight:0);if(window.parent!==window){window.parent.postMessage({source:'atelier-statusbar',type:'height',token:TOKEN,height:h},'*');}}catch(e){}}
setTimeout(function(){runScripts();reportHeight();setTimeout(reportHeight,400);setTimeout(reportHeight,1200);},900);})();</script></body></html>"#);
    doc
}

fn fnv1a_hex(text: &str) -> String {
    let mut h: u64 = 0xcbf29ce484222325;
    for b in text.as_bytes() {
        h ^= u64::from(*b);
        h = h.wrapping_mul(0x100000001b3);
    }
    format!("{h:016x}")
}

#[tauri::command]
fn register_statusbar_html(html: String) -> Result<String, String> {
    if html.trim().is_empty() { return Err("状态栏 HTML 为空".into()); }
    if html.len() > 600 * 1024 { return Err("状态栏 HTML 超过 600 KB 上限".into()); }
    let key = fnv1a_hex(&html);
    let mut store = statusbar_store().lock().map_err(|_| "状态栏缓存锁异常".to_string())?;
    if !store.1.contains_key(&key) {
        store.1.insert(key.clone(), html);
        store.0.push(key.clone());
        while store.0.len() > 64 {
            let oldest = store.0.remove(0);
            store.1.remove(&oldest);
        }
    }
    Ok(key)
}

fn split_think_text(input: &str) -> (String, Option<String>) {
    let bytes = input.as_bytes();
    let mut rest_pos = 0usize;
    let mut out = String::new();
    let mut thinks: Vec<String> = Vec::new();
    while rest_pos < bytes.len() {
        let next_pos = match (find_ci(bytes, b"<think>", rest_pos), find_ci(bytes, b"<thinking>", rest_pos)) {
            (Some(a), Some(b)) => Some(a.min(b)),
            (Some(a), None) => Some(a),
            (None, Some(b)) => Some(b),
            (None, None) => None,
        };
        let Some(open_pos) = next_pos else {
            out.push_str(&input[rest_pos..]);
            break;
        };
        let actual_open_len = if bytes[open_pos + 8] == b'g' { 10 } else { 7 };
        out.push_str(&input[rest_pos..open_pos]);
        let Some(close_pos) = find_ci(bytes, b"</think>", open_pos + actual_open_len).or_else(|| find_ci(bytes, b"</thinking>", open_pos + actual_open_len)) else {
            thinks.push(String::from_utf8_lossy(&bytes[open_pos + actual_open_len..]).to_string());
            break;
        };
        let close_end = find_ci(bytes, b">", close_pos).unwrap_or(close_pos + 8) + 1;
        thinks.push(String::from_utf8_lossy(&bytes[open_pos + actual_open_len..close_pos]).to_string());
        rest_pos = close_end;
    }
    let merged = thinks.into_iter().map(|s| s.trim().to_string()).filter(|s| !s.is_empty()).collect::<Vec<_>>().join("\n\n");
    (out.trim().to_string(), if merged.is_empty() { None } else { Some(merged) })
}

fn extract_full_reasoning(protocol: &str, body: &str) -> Option<String> {
    let value: Value = serde_json::from_str(body).ok()?;
    let mut parts: Vec<String> = Vec::new();
    if protocol == "ollama" {
        if let Some(t) = value.pointer("/message/thinking").and_then(Value::as_str) { parts.push(t.to_string()); }
    } else if protocol == "anthropic" {
        if let Some(arr) = value.get("content").and_then(Value::as_array) {
            for item in arr {
                if item.get("type").and_then(Value::as_str) == Some("thinking") {
                    if let Some(t) = item.get("thinking").and_then(Value::as_str) { parts.push(t.to_string()); }
                }
            }
        }
    } else {
        for key in ["reasoning_content", "reasoning"] {
            if let Some(t) = value.pointer(&format!("/choices/0/message/{key}")).and_then(Value::as_str) { parts.push(t.to_string()); break; }
        }
    }
    let joined = parts.join("\n\n").trim().to_string();
    if joined.is_empty() { None } else { Some(joined) }
}


pub fn run() {
    tauri::Builder::default()
        .plugin(tauri_plugin_dialog::init())
        .register_uri_scheme_protocol("statusbar", |_ctx, request| {
            let uri = request.uri();
            let id = uri.path().trim_start_matches('/').split('?').next().unwrap_or("").to_string();
            let mut token = String::new();
            if let Some(q) = uri.query() {
                for pair in q.split('&') {
                    let mut kv = pair.splitn(2, '=');
                    if kv.next() == Some("token") {
                        token = kv.next().unwrap_or("").replace("%3D", "=").replace("%2F", "/").replace("%3F", "?").replace("+", " ");
                    }
                }
            }
            let html_opt = statusbar_store().lock().ok().and_then(|store| store.1.get(&id).cloned());
            match html_opt {
                Some(card_html) => {
                    let doc = build_statusbar_document(&card_html, &token);
                    tauri::http::Response::builder()
                        .status(200)
                        .header("Content-Type", "text/html; charset=utf-8")
                        .header("Content-Security-Policy", STATUSBAR_CSP)
                        .header("Cache-Control", "no-store")
                        .header("X-Content-Type-Options", "nosniff")
                        .body(doc.into_bytes())
                        .unwrap()
                }
                None => tauri::http::Response::builder()
                    .status(404)
                    .header("Content-Type", "text/plain; charset=utf-8")
                    .body("状态栏模板已过期，请重新发送或切换消息视图".as_bytes().to_vec())
                    .unwrap(),
            }
        })
        .setup(|app| {
            native_mac::install_macos_native(app)?;
            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            native_mac::set_window_vibrancy,
            native_mac::show_native_menu,
            native_mac::reveal_data_dir,
            native_mac::read_import_file,
            native_mac::write_export_file,
            load_state,
            save_shard,
            delete_shard,
            write_media,
            read_media,
            backup_state,
            finish_migration,
            vector_upsert,
            vector_delete,
            vector_clear,
            vector_list_keys,
            vector_search,
            embed_texts,
            save_card_file,
            keychain_set,
            keychain_get,
            keychain_delete,
            list_models,
            chat_stream,
            chat_abort,
            tts_synthesize,
            image_generate,
            register_statusbar_html
        ])
        .run(tauri::generate_context!())
        .expect("error while running Atelier");
}

#[cfg(test)]
mod tests {
    use super::{
        api_endpoint_url, build_image_body, build_tts_body, image_mime_from_bytes, parse_image_items,
        ImageApiRequest, TtsApiRequest,
    };
    use serde_json::json;

    #[test]
    fn media_endpoint_urls_normalize_suffixes() {
        assert_eq!(api_endpoint_url("https://api.example.com/v1/", "/audio/speech").unwrap(), "https://api.example.com/v1/audio/speech");
        assert_eq!(api_endpoint_url("https://api.example.com/v1/audio", "/audio/speech").unwrap(), "https://api.example.com/v1/audio/speech");
        assert_eq!(api_endpoint_url("https://api.example.com/v1/chat/completions", "/images/generations").unwrap(), "https://api.example.com/v1/images/generations");
        assert!(api_endpoint_url("ftp://example.com/v1", "/audio/speech").is_err());
        assert!(api_endpoint_url("", "/audio/speech").is_err());
    }

    #[test]
    fn tts_body_omits_invalid_speed_and_uses_snake_case_format() {
        let req = TtsApiRequest {
            base_url: "https://api.example.com/v1".into(), api_key: None, model: "tts-1".into(), voice: "alloy".into(),
            input: "你好".into(), speed: None, response_format: Some("wav".into()),
        };
        let b = build_tts_body(&req);
        assert_eq!(b["response_format"], "wav");
        assert!(b.get("speed").is_none());
        let req2 = TtsApiRequest { speed: Some(9.5), ..req };
        assert_eq!(build_tts_body(&req2)["speed"], 4.0);
    }

    #[test]
    fn image_body_and_response_parsing_cover_b64_url_and_error() {
        let req = ImageApiRequest {
            base_url: "https://api.example.com/v1".into(), api_key: None, model: "dall-e-3".into(), prompt: "雨夜".into(),
            size: Some("1024x1024".into()), quality: None,
        };
        let b = build_image_body(&req);
        assert_eq!(b["size"], "1024x1024");
        assert!(b.get("quality").is_none());
        assert!(b.get("response_format").is_none());

        let parsed = parse_image_items(&json!({"data":[{"b64_json":"AAAA"},{"url":"https://cdn.example.com/a.png","revised_prompt":"rp"}]})).unwrap();
        assert_eq!(parsed.len(), 2);
        assert_eq!(parsed[1].revised_prompt.as_deref(), Some("rp"));
        assert!(parse_image_items(&json!({"error":{"message":"bad prompt"}})).unwrap_err().contains("bad prompt"));
        assert!(parse_image_items(&json!({"data":[]})).is_err());
    }

    #[test]
    fn image_magic_bytes_mime_detection() {
        assert_eq!(image_mime_from_bytes(&[0x89, b'P', b'N', b'G', 1]), "image/png");
        assert_eq!(image_mime_from_bytes(&[0xFF, 0xD8, 0xFF, 0]), "image/jpeg");
        let mut webp = b"RIFF\0\0\0\0WEBP".to_vec();
        webp.extend_from_slice(&[1, 2]);
        assert_eq!(image_mime_from_bytes(&webp), "image/webp");
    }
    #[test]
    fn merges_provider_usage_without_losing_input_tokens() {
        let mut usage = None;
        super::merge_usage(&mut usage, &serde_json::json!({"input_tokens": 123}));
        super::merge_usage(&mut usage, &serde_json::json!({"output_tokens": 45}));
        assert_eq!(usage.unwrap(), serde_json::json!({"prompt_tokens": 123, "completion_tokens": 45, "total_tokens": 168}));
        let mut ollama = None;
        super::merge_usage(&mut ollama, &serde_json::json!({"prompt_eval_count": 12, "eval_count": 8}));
        assert_eq!(ollama.unwrap()["total_tokens"], 20);
    }

    use super::*;

    fn msg(role: &str, content: &str) -> ChatMessage {
        ChatMessage {
            role: role.to_string(),
            content: content.to_string(),
        }
    }

    /// Minimal loopback SSE server: writes `head` + `first`, then optionally
    /// waits `delay` before writing the remaining bytes and closing.
    async fn spawn_sse_server(
        body: &'static str,
        split: usize,
        delay: Duration,
    ) -> std::net::SocketAddr {
        use tokio::io::{AsyncReadExt, AsyncWriteExt};
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        tokio::spawn(async move {
            let (mut socket, _) = listener.accept().await.unwrap();
            let mut req_buf = [0u8; 2048];
            let _ = socket.read(&mut req_buf).await;
            let head =
                "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nConnection: close\r\n\r\n";
            let _ = socket.write_all(head.as_bytes()).await;
            let _ = socket.write_all(body[..split].as_bytes()).await;
            let _ = socket.flush().await;
            tokio::time::sleep(delay).await;
            let _ = socket.write_all(body[split..].as_bytes()).await;
            let _ = socket.shutdown().await;
        });
        addr
    }

    #[tokio::test(flavor = "current_thread")]
    async fn pump_stream_delivers_deltas_across_chunks_and_finishes() {
        let body: &'static str = concat!(
            "data: {\"choices\":[{\"delta\":{\"content\":\"雨\"}}]}\n\n",
            "data: {\"choices\":[{\"delta\":{\"content\":\"还在下\"}}]}\n\n",
            "data: [DONE]\n\n"
        );
        // Split inside the first JSON line (pure ASCII prefix) to exercise buffering.
        let addr = spawn_sse_server(body, 20, Duration::from_millis(30)).await;
        let client = reqwest::Client::builder().no_proxy().build().unwrap();
        let response = client
            .get(format!("http://{addr}/chat/completions"))
            .send()
            .await
            .unwrap();
        assert_eq!(response.status().as_u16(), 200);
        let (_tx, mut rx) = oneshot::channel::<()>();
        let mut events: Vec<StreamEvent> = Vec::new();
        let mut on_event = |ev: StreamEvent| events.push(ev);
        let end = pump_sse("openai", "s1", response, &mut rx, &mut on_event).await;
        assert!(matches!(end, StreamEnd::Done));
        let texts: Vec<String> = events.iter().filter_map(|e| e.text.clone()).collect();
        assert_eq!(texts, vec!["雨".to_string(), "还在下".to_string()]);
        assert!(events
            .iter()
            .all(|e| e.kind == "delta" && e.stream_id == "s1"));
    }

    #[tokio::test(flavor = "current_thread")]
    async fn pump_stream_stops_when_aborted() {
        let body: &'static str = concat!(
            "data: {\"choices\":[{\"delta\":{\"content\":\"第一段\"}}]}\n\n",
            "data: {\"choices\":[{\"delta\":{\"content\":\"第二段\"}}]}\n\n",
            "data: [DONE]\n\n"
        );
        let split = body.find("第二段").unwrap();
        let addr = spawn_sse_server(body, split, Duration::from_secs(3)).await;
        let client = reqwest::Client::builder().no_proxy().build().unwrap();
        let response = client
            .get(format!("http://{addr}/chat/completions"))
            .send()
            .await
            .unwrap();
        let (tx, mut rx) = oneshot::channel::<()>();
        tokio::spawn(async move {
            tokio::time::sleep(Duration::from_millis(150)).await;
            let _ = tx.send(());
        });
        let mut events: Vec<StreamEvent> = Vec::new();
        let mut on_event = |ev: StreamEvent| events.push(ev);
        let started = std::time::Instant::now();
        let end = pump_sse("openai", "s2", response, &mut rx, &mut on_event).await;
        assert!(matches!(end, StreamEnd::Aborted));
        // Abort must not wait for the slow server tail.
        assert!(started.elapsed() < Duration::from_secs(1));
        let texts: Vec<String> = events.iter().filter_map(|e| e.text.clone()).collect();
        assert_eq!(texts, vec!["第一段".to_string()]);
    }

    #[test]
    fn openai_stream_splits_deltas_and_done() {
        let mut acc = String::new();
        let lines = vec![r#"{"choices":[{"delta":{"role":"assistant"}}]}"#.to_string()];
        assert!(matches!(
            dispatch_sse("openai", None, &lines, &mut acc),
            Some(SseOutcome::Continue)
        ));
        let lines = vec![r#"{"choices":[{"delta":{"content":"雨"}}]}"#.to_string()];
        match dispatch_sse("openai", None, &lines, &mut acc) {
            Some(SseOutcome::Delta(t)) => assert_eq!(t, "雨"),
            _ => panic!("expected delta"),
        }
        let lines = vec![r#"{"choices":[{"delta":{"content":"还在下"}}]}"#.to_string()];
        match dispatch_sse("openai", None, &lines, &mut acc) {
            Some(SseOutcome::Delta(t)) => assert_eq!(t, "还在下"),
            _ => panic!("expected delta"),
        }
        assert_eq!(acc, "雨还在下");
        let lines = vec!["[DONE]".to_string()];
        assert!(matches!(
            dispatch_sse("openai", None, &lines, &mut acc),
            Some(SseOutcome::Done)
        ));
    }

    #[test]
    fn openai_inline_error_is_reported() {
        let mut acc = String::new();
        let lines = vec![r#"{"error":{"message":"invalid api key"}}"#.to_string()];
        match dispatch_sse("openai", None, &lines, &mut acc) {
            Some(SseOutcome::Error(m)) => assert!(m.contains("invalid api key")),
            _ => panic!("expected error"),
        }
    }

    #[test]
    fn anthropic_stream_handles_text_and_stop() {
        let mut acc = String::new();
        let start = vec![
            r#"{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"纸"}}"#
                .to_string(),
        ];
        match dispatch_sse("anthropic", Some("content_block_delta"), &start, &mut acc) {
            Some(SseOutcome::Delta(t)) => assert_eq!(t, "纸"),
            _ => panic!("expected delta"),
        }
        let delta = vec![
            r#"{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"边起毛"}}"#
                .to_string(),
        ];
        match dispatch_sse("anthropic", None, &delta, &mut acc) {
            Some(SseOutcome::Delta(t)) => assert_eq!(t, "边起毛"),
            _ => panic!("expected delta"),
        }
        assert_eq!(acc, "纸边起毛");
        let stop = vec![r#"{"type":"message_stop"}"#.to_string()];
        assert!(matches!(
            dispatch_sse("anthropic", Some("message_stop"), &stop, &mut acc),
            Some(SseOutcome::Done)
        ));
        let err = vec![
            r#"{"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"#
                .to_string(),
        ];
        match dispatch_sse("anthropic", Some("error"), &err, &mut acc) {
            Some(SseOutcome::Error(m)) => assert_eq!(m, "Overloaded"),
            _ => panic!("expected error"),
        }
    }

    #[test]
    fn anthropic_messages_hoist_system_and_alternate() {
        let input = vec![
            msg("system", "系统提示"),
            msg("assistant", "开场白"),
            msg("user", "你好"),
            msg("user", "在吗"),
        ];
        let (system, messages) = split_anthropic_messages(&input);
        assert_eq!(system, "系统提示");
        let roles: Vec<&str> = messages
            .iter()
            .map(|m| m.get("role").unwrap().as_str().unwrap())
            .collect();
        assert_eq!(roles, vec!["user", "assistant", "user"]);
        assert_eq!(
            messages[2].get("content").unwrap().as_str().unwrap(),
            "你好\n\n在吗"
        );
        let (system, messages) = split_anthropic_messages(&[
            msg("system", "顶部"), msg("user", "第一条"), msg("system", "深度指令"), msg("user", "第二条"),
        ]);
        assert_eq!(system, "顶部");
        assert_eq!(messages.len(), 1);
        assert_eq!(messages[0]["content"].as_str().unwrap(), "第一条\n\n[System prompt]\n深度指令\n\n第二条");
    }

    #[test]
    fn non_stream_json_fallback() {
        let openai = r#"{"choices":[{"message":{"role":"assistant","content":"整段回复"}}]}"#;
        assert_eq!(extract_full_text("openai", openai).unwrap(), "整段回复");
        let anthropic =
            r#"{"content":[{"type":"text","text":"第一段"},{"type":"text","text":"第二段"}]}"#;
        assert_eq!(
            extract_full_text("anthropic", anthropic).unwrap(),
            "第一段第二段"
        );
        let err = r#"{"error":{"message":"rate limited"}}"#;
        assert!(extract_full_text("openai", err)
            .unwrap_err()
            .contains("rate limited"));
    }

    #[test]
    fn ollama_stream_and_body_are_supported() {
        let mut acc = String::new();
        let line = vec![r#"{"message":{"content":"你好"},"done":false}"#.to_string()];
        match dispatch_sse("ollama", None, &line, &mut acc) {
            Some(SseOutcome::Delta(text)) => assert_eq!(text, "你好"),
            _ => panic!("expected Ollama delta"),
        }
        let req = ChatRequest {
            stream_id: "s".into(),
            protocol: "ollama".into(),
            base_url: "http://127.0.0.1:11434".into(),
            api_key: String::new(),
            model: "qwen2.5".into(),
            messages: vec![msg("user", "hi")],
            temperature: Some(0.7),
            top_p: Some(0.9),
            top_k: Some(40),
            frequency_penalty: None,
            presence_penalty: None,
            repetition_penalty: None,
            seed: None,
            stop_sequences: None,
            reasoning_mode: None,
            reasoning_effort: None,
            thinking_budget: None,
            max_tokens: Some(128),
        };
        let body = build_ollama_body(&req);
        assert_eq!(body["stream"], true);
        assert_eq!(body["options"]["num_predict"], 128);
    }

    #[test]
    fn request_bodies_follow_protocols() {
        let req = ChatRequest {
            stream_id: "s1".into(),
            protocol: "anthropic".into(),
            base_url: "https://api.anthropic.com/v1".into(),
            api_key: "k".into(),
            model: "claude-sonnet-4-5".into(),
            messages: vec![msg("system", "sys"), msg("user", "hi")],
            temperature: Some(1.4),
            top_p: Some(0.9),
            top_k: Some(40),
            frequency_penalty: Some(0.2),
            presence_penalty: Some(0.1),
            repetition_penalty: None,
            seed: None,
            stop_sequences: None,
            reasoning_mode: None,
            reasoning_effort: None,
            thinking_budget: None,
            max_tokens: None,
        };
        let body = build_anthropic_body(&req);
        assert_eq!(body["max_tokens"], 2048);
        assert_eq!(body["temperature"], 1.0);
        assert_eq!(body["system"], "sys");
        assert_eq!(body["messages"][0]["role"], "user");
        assert_eq!(body["top_p"], 0.9);
        assert_eq!(body["top_k"], 40);
        assert!(body.get("frequency_penalty").is_none());

        let openai = build_openai_body(&req);
        assert_eq!(openai["stream"], true);
    assert_eq!(openai["stream_options"]["include_usage"], true);
        assert_eq!(openai["model"], "claude-sonnet-4-5");
        assert_eq!(openai["temperature"], 1.4);
        assert_eq!(openai["top_p"], 0.9);
        assert_eq!(openai["frequency_penalty"], 0.2);
        assert_eq!(openai["presence_penalty"], 0.1);
        assert_eq!(openai["top_k"], 40);
        let mut thinking = req.clone();
        thinking.reasoning_mode = Some("effort".into());
        thinking.reasoning_effort = Some("high".into());
        thinking.max_tokens = Some(2048);
        let effort = build_openai_body(&thinking);
        assert_eq!(effort["reasoning_effort"], "high");
        assert_eq!(effort["max_completion_tokens"], 2048);
        assert!(effort.get("temperature").is_none());
        thinking.reasoning_mode = Some("thinking".into());
        assert_eq!(build_openai_body(&thinking)["thinking"]["type"], "enabled");
        thinking.reasoning_mode = Some("anthropic".into());
        thinking.thinking_budget = Some(4096);
        let anthropic = build_anthropic_body(&thinking);
        assert_eq!(anthropic["thinking"]["budget_tokens"], 4096);
        assert_eq!(anthropic["max_tokens"], 5120);
        assert!(anthropic.get("temperature").is_none());
        assert_eq!(openai["messages"].as_array().unwrap().len(), 2);
    }
}

#[cfg(test)]
mod sampler_passthrough_tests {
    use super::*;
    fn base_req() -> ChatRequest {
        ChatRequest {
            stream_id: "s".into(), protocol: "ollama".into(), base_url: "http://localhost:11434".into(),
            api_key: String::new(), model: "m".into(),
            messages: vec![ChatMessage { role: "user".into(), content: "你好".into() }],
            temperature: Some(0.7), top_p: Some(0.9), top_k: Some(40),
            frequency_penalty: Some(0.3), presence_penalty: Some(0.2), repetition_penalty: Some(1.1),
            seed: Some(7), stop_sequences: Some(vec!["###".into()]),
            reasoning_mode: None, reasoning_effort: None, thinking_budget: None, max_tokens: Some(512),
        }
    }

    #[test]
    fn ollama_passes_repetition_seed_and_stop() {
        let body = build_ollama_body(&base_req());
        assert_eq!(body["options"]["repeat_penalty"], json!(1.1));
        assert_eq!(body["options"]["seed"], json!(7));
        assert_eq!(body["options"]["stop"], json!(["###"]));
    }

    #[test]
    fn kobold_passes_stop_and_penalties_and_budget() {
        let body = build_kobold_body(&base_req());
        assert_eq!(body["stop_sequence"], json!(["###"]));
        assert_eq!(body["rep_pen"], json!(1.1));
        assert_eq!(body["seed"], json!(7));
    }

    #[test]
    fn anthropic_passes_stop_and_presence_penalty() {
        let body = build_anthropic_body(&base_req());
        assert_eq!(body["stop_sequences"], json!(["###"]));
        assert_eq!(body["max_tokens"], json!(512));
    }
}

#[cfg(test)]
mod embedding_response_tests {
    #[test]
    fn parses_openai_embeddings_ordered_by_index() {
        let value = serde_json::json!({ "data": [
            { "index": 1, "embedding": [0.5, 0.5] },
            { "index": 0, "embedding": [1.0, 0.0] }
        ]});
        let out = super::parse_openai_embeddings(&value).unwrap();
        assert_eq!(out.len(), 2);
        assert_eq!(out[0], vec![1.0, 0.0]);
        assert_eq!(out[1], vec![0.5, 0.5]);
        assert!(super::parse_openai_embeddings(&serde_json::json!({ "data": [{"index":0}] })).is_err());
    }
}

#[cfg(test)]
mod keychain_native_tests {
    use super::*;

    #[test]
    #[ignore = "touches real macOS Keychain and may wait on a system prompt; run explicitly with --ignored"]
    fn native_keychain_crud_without_command_line_args() {
        let nanos = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap().as_nanos();
        let service = format!("com.atelier.mac.unit-test.{nanos}");
        let account = "provider:unit-test";
        assert_eq!(keychain_get_in(&service, account).unwrap(), None);
        keychain_set_in(&service, account, "secret-v1-π").unwrap();
        assert_eq!(keychain_get_in(&service, account).unwrap().as_deref(), Some("secret-v1-π"));
        keychain_set_in(&service, account, "secret-v2").unwrap();
        assert_eq!(keychain_get_in(&service, account).unwrap().as_deref(), Some("secret-v2"));
        keychain_delete_in(&service, account).unwrap();
        assert_eq!(keychain_get_in(&service, account).unwrap(), None);
        keychain_delete_in(&service, account).unwrap();
    }

    #[test]
    fn keychain_input_validation_rejects_bad_accounts_and_sizes() {
        assert!(validate_keychain_account("provider:abc-123").is_ok());
        assert!(validate_keychain_account("api_key").is_ok());
        assert!(validate_keychain_account("").is_err());
        assert!(validate_keychain_account("bad account").is_err());
        assert!(validate_keychain_account("bad\nline").is_err());
        assert!(validate_keychain_account(&"a".repeat(161)).is_err());
        let service = format!("com.atelier.mac.unit-test.validation");
        assert!(keychain_set_in(&service, "provider:test", "").is_err());
        assert!(keychain_set_in(&service, "provider:test", &"x".repeat(16_385)).is_err());
    }
}

#[cfg(test)]
mod live_api_tests {
    use super::*;
    use std::time::Duration;
    use tauri::Listener;

    /// Exercises the real Tauri commands and event channel against a live provider.
    /// Run via `python3 ../scripts/live_api_check.py --model <model>` from source/.
    #[tokio::test(flavor = "multi_thread", worker_threads = 2)]
    #[ignore = "live network + Keychain smoke test; run scripts/live_api_check.py"]
    async fn live_provider_smoke() {
        let base_url = std::env::var("ATELIER_LIVE_BASE_URL").expect("ATELIER_LIVE_BASE_URL required");
        let api_key = std::env::var("ATELIER_LIVE_API_KEY").unwrap_or_default();
        let protocol = std::env::var("ATELIER_LIVE_PROTOCOL").unwrap_or_else(|_| "openai".into());
        let model = std::env::var("ATELIER_LIVE_MODEL").expect("ATELIER_LIVE_MODEL required");
        let account = std::env::var("ATELIER_LIVE_KEYCHAIN_ACCOUNT").unwrap_or_default();

        if !account.is_empty() {
            let temp_account = format!("{account}:smoke-{}", std::process::id());
            keychain_set(temp_account.clone(), api_key.clone()).await.expect("native keychain_set failed");
            let stored = keychain_get(temp_account.clone()).await.expect("native keychain_get failed").unwrap();
            assert_eq!(stored, api_key, "native keychain_get must roundtrip the provider key bytes exactly");
            keychain_delete(temp_account.clone()).await.expect("native keychain_delete failed");
            assert_eq!(keychain_get(temp_account).await.unwrap(), None, "deleted temp key must be gone");
            println!("LIVE native keychain set/get/delete roundtrip ok (service={KEYCHAIN_SERVICE}, temp account cleaned, value hidden)");
        }

        let models = list_models(ModelsRequest {
            base_url: base_url.clone(),
            api_key: api_key.clone(),
            protocol: protocol.clone(),
        }).await.expect("live list_models failed");
        assert!(!models.is_empty(), "provider returned an empty model list");
        println!("LIVE list_models ok: count={}, requested_model_present={}", models.len(), models.iter().any(|m| m == &model));

        let app = tauri::test::mock_app();
        let handle = app.handle().clone();
        let (tx, mut rx) = tokio::sync::mpsc::unbounded_channel::<Value>();
        let listener_id = handle.listen("chat-stream", move |event| {
            if let Ok(value) = serde_json::from_str::<Value>(event.payload()) {
                let _ = tx.send(value);
            }
        });

        let sid = format!("live-smoke-{}", std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap().as_millis());
        chat_stream(handle.clone(), ChatRequest {
            stream_id: sid.clone(),
            protocol: protocol.clone(),
            base_url: base_url.clone(),
            api_key: api_key.clone(),
            model: model.clone(),
            messages: vec![ChatMessage { role: "user".into(), content: "Reply with exactly one word: PONG".into() }],
            temperature: Some(0.0),
            top_p: None,
            top_k: None,
            frequency_penalty: None,
            presence_penalty: None,
            repetition_penalty: None,
            seed: None,
            stop_sequences: None,
            reasoning_mode: None,
            reasoning_effort: None,
            thinking_budget: None,
            max_tokens: Some(64),
        }).await.expect("chat_stream command rejected the request");

        let deadline = tokio::time::Instant::now() + Duration::from_secs(90);
        let mut text = String::new();
        let mut delta_count = 0usize;
        let mut http_status: Option<u64> = None;
        let mut content_type: Option<String> = None;
        let mut usage: Option<Value> = None;
        loop {
            let remaining = deadline.saturating_duration_since(tokio::time::Instant::now());
            assert!(!remaining.is_zero(), "timed out waiting for chat-stream events; partial text={text:?}");
            let event = tokio::time::timeout(remaining, rx.recv()).await
                .expect("chat-stream event timed out")
                .expect("chat-stream channel closed before done");
            if event.get("streamId").and_then(Value::as_str) != Some(sid.as_str()) {
                continue;
            }
            match event.get("kind").and_then(Value::as_str) {
                Some("delta") => {
                    if let Some(chunk) = event.get("text").and_then(Value::as_str) {
                        text.push_str(chunk);
                        delta_count += 1;
                    }
                }
                Some("diagnostic") => {
                    if let Some(diag) = event.get("diagnostic") {
                        if diag.get("kind").and_then(Value::as_str) == Some("response") {
                            http_status = diag.get("status").and_then(Value::as_u64);
                            content_type = diag.get("contentType").and_then(Value::as_str).map(str::to_string);
                        }
                        if diag.get("kind").and_then(Value::as_str) == Some("usage") {
                            usage = diag.get("usage").cloned();
                        }
                    }
                }
                Some("error") => panic!("live chat_stream failed: {}", event.get("message").and_then(Value::as_str).unwrap_or("unknown error")),
                Some("done") => break,
                _ => {}
            }
        }
        handle.unlisten(listener_id);

        for _ in 0..20 {
            if ABORT_MAP.lock().unwrap().get(&sid).is_none() { break; }
            tokio::time::sleep(Duration::from_millis(50)).await;
        }
        assert!(ABORT_MAP.lock().unwrap().get(&sid).is_none(), "ABORT_MAP leaked stream entry after completion");
        assert!(!text.trim().is_empty(), "stream finished with empty model text");
        assert_eq!(http_status, Some(200), "expected HTTP 200 diagnostic, got {http_status:?}");
        println!("LIVE chat_stream ok: http={http_status:?} content_type={content_type:?} deltas={delta_count} chars={} usage={usage:?}", text.trim().chars().count());
        println!("LIVE model reply preview: {:?}", text.trim().chars().take(80).collect::<String>());
    }

    #[test]
    fn sse_reasoning_fields_emit_reasoning_events_not_content() {
        let mut acc = String::new();
        let d1: Vec<String> = vec!["{\"choices\":[{\"delta\":{\"reasoning_content\":\"想\"}}]}".into()];
        assert!(matches!(super::dispatch_sse("openai", None, &d1, &mut acc), Some(super::SseOutcome::Reasoning(t)) if t == "想"));
        let d2: Vec<String> = vec!["{\"choices\":[{\"delta\":{\"content\":\"答\"}}]}".into()];
        assert!(matches!(super::dispatch_sse("openai", None, &d2, &mut acc), Some(super::SseOutcome::Delta(t)) if t == "答"));
        let a1: Vec<String> = vec!["{\"type\":\"content_block_delta\",\"delta\":{\"type\":\"thinking_delta\",\"thinking\":\"思\"}}".into()];
        assert!(matches!(super::dispatch_sse("anthropic", Some("content_block_delta"), &a1, &mut acc), Some(super::SseOutcome::Reasoning(t)) if t == "思"));
        let a2: Vec<String> = vec!["{\"type\":\"content_block_delta\",\"delta\":{\"type\":\"text_delta\",\"text\":\"正\"}}".into()];
        assert!(matches!(super::dispatch_sse("anthropic", Some("content_block_delta"), &a2, &mut acc), Some(super::SseOutcome::Delta(t)) if t == "正"));
        let o1: Vec<String> = vec!["{\"message\":{\"thinking\":\"考\",\"content\":\"\"}}".into()];
        assert!(matches!(super::dispatch_sse("ollama", None, &o1, &mut acc), Some(super::SseOutcome::Reasoning(t)) if t == "考"));
        assert_eq!(acc, "答正");
    }

    #[test]
    fn think_split_and_statusbar_doc_sanitization_work() {
        let (body, r) = super::split_think_text("前文<think>内部思考</think>后文");
        assert_eq!(body, "前文后文");
        assert_eq!(r.as_deref(), Some("内部思考"));
        let (body2, r2) = super::split_think_text("<thinking>没闭合的思考");
        assert_eq!(body2, "");
        assert_eq!(r2.as_deref(), Some("没闭合的思考"));

        let raw_html = "<base href=\"https://evil.example/\"><div id=\"s\">状态</div><script src=\"https://evil.example/x.js\"></script><script>document.getElementById('s').textContent = window.stat_data.hp;</script>";
        let doc = super::build_statusbar_document(raw_html, "tok123");
        assert!(!doc.contains("<base "));
        assert!(!doc.contains("https://evil.example/x.js"));
        assert!(!doc.contains("document.getElementById('s').textContent = window.stat_data.hp;</script>"));
        assert!(doc.contains("tok123"));
        assert!(doc.contains("connect-src 'none'"));
        assert!(super::STATUSBAR_CSP.contains("script-src 'unsafe-inline'"));
        assert!(!super::STATUSBAR_CSP.contains("script-src 'unsafe-inline' https:"));
        let html_long = "x".repeat(100);
        let _ = super::fnv1a_hex(&html_long);
    }
    #[test]
    fn mixed_reasoning_and_content_chunks_emit_both_without_dropping_text() {
        let mut acc = String::new();
        let d = r#"{"choices":[{"delta":{"reasoning_content":"想中","content":"正句"}}]}"#;
        match super::dispatch_sse("openai", None, &[d.to_string()], &mut acc) {
            Some(super::SseOutcome::Both(t, c)) => { assert_eq!(t, "想中"); assert_eq!(c, "正句"); }
            _ => panic!("expected Both for mixed openai chunk"),
        }
        assert_eq!(acc, "正句");
        let o = r#"{"message":{"thinking":"考","content":"答"}}"#;
        match super::dispatch_sse("ollama", None, &[o.to_string()], &mut acc) {
            Some(super::SseOutcome::Both(t, c)) => { assert_eq!(t, "考"); assert_eq!(c, "答"); }
            _ => panic!("expected Both for mixed ollama chunk"),
        }
    }

}
