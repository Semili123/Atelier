import type { SillyPackage, RepoListing } from "./silly-packages.ts";
import type { WorldInfoEntry, Preset } from "@core/types.ts";

export type ExtensionPermission = "text" | "messages" | "world";

export interface AtelierExtension {
  version: 1;
  id: string;
  name: string;
  description: string;
  prompt: string;
  /** Optional sandboxed JavaScript. Must return replacement text or { text }. */
  script?: string;
  permissions?: ExtensionPermission[];
  worldInfo: WorldInfoEntry[];
  enabled: boolean;
}

export type ExtensionTab = "installed" | "catalog" | "import";
export const EXTENSION_CATALOG: AtelierExtension[] = [
  { version: 1, id: "continuity", name: "剧情连续性", description: "提醒模型保持时间线、人物关系与既有设定一致。",
    prompt: "续写前核对已发生的事件、时间线和人物关系。遇到不确定的细节保留开放性，避免擅自改写既有设定。", worldInfo: [], enabled: false },
  { version: 1, id: "pacing", name: "剧情节奏", description: "让场景推进自然，给用户留下回应空间。",
    prompt: "每次回复推进一个清晰的情节节点，结合动作与对话。把用户角色的决定留给用户。", worldInfo: [], enabled: false },
  { version: 1, id: "weather", name: "天气与环境", description: "通过关键词按需注入环境描写提示。",
    prompt: "", worldInfo: [{ id: "weather-rain", keys: ["雨", "下雨"], content: "雨水会改变光线、声音与地面状态。描写时注意环境的连续性。", order: 100, enabled: true }], enabled: false },
];

function record(value: unknown): Record<string, unknown> {
  return value && typeof value === "object" && !Array.isArray(value) ? value as Record<string, unknown> : {};
}
function str(value: unknown, max: number): string {
  return typeof value === "string" ? value.trim().slice(0, max) : "";
}

/** Atelier extensions are data packages containing prompts and lore entries. */
export function parseExtension(value: unknown): AtelierExtension {
  const raw = record(value);
  const id = str(raw.id, 80);
  const name = str(raw.name, 80);
  if (raw.version !== 1 || !/^[a-z0-9][a-z0-9_-]*$/i.test(id) || !name)
    throw new Error("扩展需要 version: 1、有效 id 和 name。");
  const prompt = str(raw.prompt, 12000);
  const script = str(raw.script, 20000);
  const permissions: ExtensionPermission[] = (Array.isArray(raw.permissions) ? raw.permissions : ["text"])
    .filter((value): value is ExtensionPermission => value === "text" || value === "messages" || value === "world");
  const worldInfo: WorldInfoEntry[] = (Array.isArray(raw.worldInfo) ? raw.worldInfo : []).slice(0, 200)
    .map((item, i): WorldInfoEntry => {
      const e = record(item);
      return { id: str(e.id, 80) || String(i), title: str(e.title, 80),
        keys: (Array.isArray(e.keys) ? e.keys : []).map(k => str(k, 100)).filter(Boolean).slice(0, 30),
        content: str(e.content, 12000), order: typeof e.order === "number" && Number.isFinite(e.order) ? e.order : i,
        enabled: e.enabled !== false, constant: e.constant === true,
        probability: typeof e.probability === "number" && Number.isFinite(e.probability) ? Math.max(0, Math.min(100, e.probability)) : undefined,
        group: str(e.group, 80),
        groupWeight: typeof e.groupWeight === "number" && Number.isFinite(e.groupWeight) ? Math.max(1, Math.min(1000, e.groupWeight)) : undefined,
        position: e.position === "beforeCharacter" || e.position === "afterCharacter" || e.position === "depth" ? e.position : undefined,
        depth: typeof e.depth === "number" && Number.isFinite(e.depth) ? Math.max(0, Math.min(200, Math.floor(e.depth))) : undefined,
        secondaryKeys: (Array.isArray(e.secondaryKeys) ? e.secondaryKeys : []).map(k => str(k, 100)).filter(Boolean).slice(0, 30),
        selectiveLogic: e.selectiveLogic === "any" || e.selectiveLogic === "all" || e.selectiveLogic === "notAny" || e.selectiveLogic === "notAll" ? e.selectiveLogic : undefined,
        recursive: e.recursive === true, caseSensitive: e.caseSensitive === true, wholeWord: e.wholeWord === true,
        scanDepth: typeof e.scanDepth === "number" && Number.isFinite(e.scanDepth) ? Math.max(0, Math.min(100, Math.floor(e.scanDepth))) : undefined,
        maxTokens: typeof e.maxTokens === "number" && Number.isFinite(e.maxTokens) && e.maxTokens > 0 ? Math.floor(e.maxTokens) : undefined };
    }).filter(e => e.content && (e.constant || e.keys.length));
  if (!prompt && !worldInfo.length && !script) throw new Error("扩展至少需要提示词、世界书条目或脚本。");
  return { version: 1, id, name, description: str(raw.description, 300), prompt, script, permissions, worldInfo, enabled: false };
}

export function applyExtensions(preset: Preset, extensions: AtelierExtension[]): Preset {
  const enabled = extensions.filter(e => e.enabled);
  return { ...preset,
    systemPrompt: [preset.systemPrompt, ...enabled.map(e => e.prompt).filter(Boolean)].join("\n\n"),
    worldInfo: [...preset.worldInfo, ...enabled.flatMap(e => e.worldInfo.map((entry, i) =>
      ({ ...entry, id: "extension:" + e.id + ":" + i })))],
  };
}

export function renderExtensions(installed: AtelierExtension[], tab: ExtensionTab, escape: (s: string) => string,
  packages: SillyPackage[] = [], repo?: RepoListing, repoInput = "", selected: string[] = [],
  runtimeLogs: Record<string, Array<{ hook: string; ok: boolean; durationMs: number; message?: string }>> = Object.create(null)): string {
  const list = tab === "catalog" ? EXTENSION_CATALOG : installed;
  return `<div class="section extensions-section">
    <div class="section-title">扩展管理</div>
    <div class="extension-tabs">${([["installed","已安装"],["catalog","扩展库"],["import","导入"]] as const).map(([id, label]) =>
      `<button class="ghost-btn ${tab === id ? "selected" : ""}" data-action="extension-tab" data-tab="${id}" aria-pressed="${tab === id}">${label}</button>`).join("")}</div>
    ${tab === "installed" ? '<button class="ghost-btn rules-link" data-action="open-rules">管理正则文本规则</button>' : ""}
    ${tab === "installed" ? packages.map(p => `<div class="extension-card"><strong>${escape(p.name)}</strong>
      <p class="hint">SillyTavern 数据包 · ${p.rules.length} 条正则 · ${p.commands.length} 条快捷回复</p>
      <div class="extension-actions"><label class="world-toggle"><input type="checkbox" data-silly-toggle="${escape(p.id)}" ${p.enabled ? "checked" : ""}/> 启用</label>
      <button class="link-btn danger" data-action="remove-silly-package" data-id="${escape(p.id)}">移除</button></div></div>`).join("") : ""}
    ${tab === "import" ? `<div class="field"><label>GitHub 上的 SillyTavern 扩展</label>
      <input id="silly-repo-url" value="${escape(repoInput)}" placeholder="https://github.com/作者/仓库" /></div>
      <button class="ghost-btn" data-action="inspect-silly-repo">读取仓库资源</button>
      <p class="hint">支持导入正则和纯文字快捷回复。需要 SillyTavern 运行环境的 JavaScript 扩展暂不执行。</p>
      ${repo ? `<div class="extension-card"><strong>${escape(repo.name)}</strong>
        <p class="hint">${repo.manifest ? "发现扩展 manifest.json" : "未发现根目录扩展清单"} · ${repo.files.length} 个候选 JSON</p>
        ${repo.files.map((f,i) => `<label class="repo-file"><input type="checkbox" data-repo-file="${i}" ${selected.includes(String(i)) ? "checked" : ""}/> ${escape(f.path)}</label>`).join("")}
        ${repo.files.length ? '<button class="primary-btn" data-action="install-silly-repo">导入选中资源</button>' : '<p class="hint">仓库没有找到可识别的资源文件。</p>'}</div>` : ""}
      <label class="ghost-btn upload-label">导入 ST 资源 JSON<input id="silly-file" type="file" accept=".json,application/json" hidden /></label>
      <div class="section-title">Atelier 扩展</div><p class="hint">导入 Atelier 扩展 JSON。扩展包含提示词或世界书条目。</p>
      <label class="ghost-btn upload-label">选择 JSON 文件<input id="extension-file" type="file" accept=".json,application/json" hidden /></label>
      <p class="hint">可从已安装扩展导出示例，修改后以新的 id 导入。</p>` :
      list.map(e => {
        const existing = installed.find(x => x.id === e.id);
        const logs = runtimeLogs[e.id] ?? [];
        const lastLog = logs[0];
        const runtimeHint = e.script ? ` · ${lastLog ? `最近 ${lastLog.hook} ${lastLog.ok ? `成功 · ${lastLog.durationMs}ms` : `失败 · ${escape(lastLog.message ?? "未知错误")}`}` : "尚未运行"}` : "";
        return `<div class="extension-card"><strong>${escape(e.name)}</strong><p class="hint">${escape(e.description)}${e.script ? " · 含沙盒脚本" : ""}${runtimeHint}</p>
          ${logs.length ? `<details class="extension-log"><summary>运行日志（${logs.length}）</summary>${logs.map(log => `<div class="hint">${escape(log.hook)} · ${log.ok ? "成功" : "失败"} · ${log.durationMs}ms${log.message ? ` · ${escape(log.message)}` : ""}</div>`).join("")}</details>` : ""}
          ${tab === "installed" && e.script ? `<label class="world-toggle"><input type="checkbox" data-extension-world="${escape(e.id)}" ${e.permissions?.includes("world") ? "checked" : ""}/> 允许修改世界书</label><label class="world-toggle"><input type="checkbox" data-extension-history="${escape(e.id)}" ${e.permissions?.includes("messages") ? "checked" : ""}/> 允许读取上下文（最近 40 条）</label>` : ""}
          <div class="extension-actions">${tab === "catalog" ?
            `<button class="ghost-btn" data-action="extension-install" data-id="${escape(e.id)}" ${existing ? "disabled" : ""}>${existing ? "已安装" : "安装"}</button>` :
            `<label class="world-toggle"><input type="checkbox" data-extension-toggle="${escape(e.id)}" ${e.enabled ? "checked" : ""}/> 启用</label>
             <button class="ghost-btn" data-action="extension-export" data-id="${escape(e.id)}">导出</button>
             <button class="link-btn danger" data-action="extension-remove" data-id="${escape(e.id)}">移除</button>`}</div></div>`;
      }).join("") || (tab === "installed" && packages.length ? "" : '<p class="hint">还没有扩展。可从扩展库安装。</p>')}
    <p class="hint">脚本在独立 Worker 内的 QuickJS WASM 虚拟机中运行，无法访问网络、DOM 或 Tauri 接口；默认仅可处理当前文本，勾选后才可读取最近 40 条上下文或修改世界书。</p>
  </div>`;
}
