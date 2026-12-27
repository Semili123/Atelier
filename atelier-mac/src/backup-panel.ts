import type { AppState } from "./state.ts";

export const BACKUP_FORMAT = "atelier-backup";
export const BACKUP_VERSION = 1;

/** 完整备份是自包含 JSON：图片保持 data URL，换机器也能直接导入。 */
export function serializeBackup(state: AppState): string {
  return JSON.stringify({ format: BACKUP_FORMAT, version: BACKUP_VERSION, exportedAt: new Date().toISOString(), state }, null, 2);
}

export function parseBackup(text: string): unknown {
  let parsed: unknown;
  try {
    parsed = JSON.parse(text);
  } catch {
    throw new Error("无法解析备份文件，请选择由 Atelier 导出的 JSON。");
  }
  const root = parsed as { format?: unknown; version?: unknown; state?: unknown } | null;
  if (!root || root.format !== BACKUP_FORMAT || !root.state) throw new Error("这不是 Atelier 备份文件。");
  if (root.version !== BACKUP_VERSION) throw new Error(`备份版本 ${String(root.version)} 暂不支持，当前支持 ${BACKUP_VERSION}。`);
  return root.state;
}

export function renderDataSettings(): string {
  return `<div class="section" id="data-section">
    <div class="section-title">本地数据</div>
    <p class="hint">角色、会话和设置分片保存在应用数据目录，修改只写入受影响的分片；头像与立绘单独存为媒体文件。每次启动自动保留最近 5 份备份，分片损坏时自动从备份恢复。</p>
    <div class="row">
      <button class="ghost-btn" data-action="create-backup">立即备份</button>
      <button class="ghost-btn" data-action="export-backup">导出备份</button>
      <label class="ghost-btn upload-label">导入备份<input id="backup-import-file" type="file" accept=".json,application/json" hidden /></label>
    </div>
    <p class="hint">导出的是包含全部角色、聊天与图片的单个 JSON。导入会覆盖当前数据，建议先导出或立即备份。</p>
  </div>`;
}
