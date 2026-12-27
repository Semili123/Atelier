import type { RagDocument } from "@core/types.ts";
import type { AppState } from "./state.ts";
import { uiIcon } from "./ui.ts";

type Escape = (value: string) => string;

export function readKnowledgeFile(name: string, body: string) {
  let title = name.replace(/\.(txt|md|json)$/i, "").trim() || name;
  let content = body.trim();
  let source = name;
  if (/\.json$/i.test(name)) {
    const raw = JSON.parse(body) as Record<string, unknown> | null;
    if (typeof raw?.content !== "string") throw new Error("JSON 文档需要文本类型的 content 字段。");
    content = raw.content.trim();
    if (typeof raw.title === "string" && raw.title.trim()) title = raw.title.trim();
    if (typeof raw.source === "string" && raw.source.trim()) source = raw.source.trim();
  }
  if (!content) throw new Error("文档没有正文，请检查文件内容。");
  if (content.length > 200_000) throw new Error("正文超过 20 万字符，请分拆后再导入。未保存此文件。");
  return { title: title.slice(0, 200), source: source.slice(0, 500), content };
}

export function renderDocuments(state: AppState, query: string, escape: Escape): string {
  const q = query.trim().toLowerCase();
  const docs = (state.ragDocuments ?? []).filter(d => !q || [d.title, d.source, ...d.tags].some(v => v?.toLowerCase().includes(q)));
  const active = state.characters.find(c => c.id === state.activeCharacterId);
  return docs.map((doc: RagDocument) => {
    const id = escape(doc.id);
    const owner = doc.characterId && state.characters.find(c => c.id === doc.characterId);
    const scope = doc.characterId ? (owner ? owner.name : "已删除的角色") : "全部角色";
    return `<article class="knowledge-item">
      <label class="capability-toggle"><strong>${escape(doc.title)}</strong>
        <input type="checkbox" role="switch" data-doc-enabled="${id}" ${doc.enabled ? "checked" : ""} aria-label="启用 ${escape(doc.title)}" /></label>
      <div class="hint">${escape(doc.source || "本地文档")} · ${doc.content.length.toLocaleString()} 字符</div>
      <div class="doc-controls"><span>${escape(scope)}</span>
        ${active || doc.characterId ? `<button class="link-btn" data-action="rag-scope" data-id="${id}">${doc.characterId ? "改为全局" : "仅当前角色"}</button>` : ""}
        <button class="link-btn danger" data-action="rag-remove" data-id="${id}">删除</button>
      </div></article>`;
  }).join("") || `<p class="knowledge-empty">${q ? "没有匹配的文档" : "还没有文档。导入设定或笔记，聊天时可自动引用相关片段。"}</p>`;
}

export function renderKnowledge(state: AppState, query: string, escape: Escape, busy: boolean): string {
  const { settings, ragDocuments = [] } = state;
  const active = state.characters.find(c => c.id === state.activeCharacterId);
  const available = ragDocuments.filter(d => d.enabled && (!d.characterId || d.characterId === active?.id)).length;
  const enabled = settings.ragEnabled !== false;
  return `<div class="section knowledge">
    ${active ? `<button class="memory-link" data-action="open-experience" data-tab="memory" ${busy ? "disabled" : ""}>
      ${uiIcon("memory")}<span><strong>${escape(active.name)} · 对话记忆</strong><small>摘要、长期记忆与历史消息检索</small></span><b>›</b></button>` : ""}
    <div class="section-title">历史与检索</div>
    <div class="capability-toggles">
      <label class="capability-toggle">记忆增强<input type="checkbox" role="switch" data-capability="memoryEnhancement" ${settings.memoryEnhancement ? "checked" : ""} /></label>
      <label class="capability-toggle">本地 RAG<input type="checkbox" role="switch" data-capability="ragEnabled" ${enabled ? "checked" : ""} /></label>
    </div>
    <p class="hint">对话历史最多筛选 ${settings.memoryEnhancement ? 200 : 25} 轮。${enabled ? "检索在本机完成，相关对话和文档片段会随提示词发给当前模型。" : "检索已关闭，不会额外引用历史和文档片段。"}</p>
    <label class="rag-limit">最多引用片段数 <input type="number" min="1" max="20" step="1" data-rag-topk value="${settings.ragTopK ?? 6}" ${enabled ? "" : "disabled"} /></label>
    <div class="platform-heading"><strong>本地知识库 · ${ragDocuments.length}</strong>
      <button class="ghost-btn" data-action="import-knowledge">${uiIcon("import")} 导入</button>
      <input id="rag-file" type="file" accept=".txt,.md,.json,text/plain,text/markdown,application/json" hidden />
    </div>
    <p class="hint">TXT、Markdown 或 JSON · 最多 20 万字符<br>新文档默认全局可用${enabled ? ` · 当前可检索 ${available} 份` : ""}</p>
    ${ragDocuments.length ? `<div class="field"><input id="knowledge-filter" type="search" aria-label="搜索知识库" placeholder="搜索标题、来源或标签" value="${escape(query)}" /></div>` : ""}
    <div id="rag-documents">${renderDocuments(state, query, escape)}</div>
  </div>`;
}
