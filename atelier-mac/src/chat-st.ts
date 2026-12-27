import type { ChatMessage, ChatSession } from "@core/types.ts";

export interface ParsedStChat {
  userName: string;
  characterName: string;
  createdAt: string;
  chatMetadata: Record<string, unknown>;
  header: Record<string, unknown>;
  messages: ChatMessage[];
}

function toIso(value: unknown, fallback: string): string {
  if (typeof value === "string" && value.trim()) {
    const normalized = value.trim().replace(/^(\d{4}-\d{2}-\d{2}) (\d{2}:\d{2}:\d{2})/, "$1T$2");
    const ms = Date.parse(normalized);
    if (!Number.isNaN(ms)) return new Date(ms).toISOString();
  }
  return fallback;
}

let localSeq = 0;
function msgId(): string {
  localSeq++;
  return `msg-${Date.now().toString(36)}-${localSeq}`;
}

function rowToMessage(row: Record<string, unknown>, index: number, fallbackTime: string): ChatMessage {
  const mes = typeof row.mes === "string" ? row.mes : "";
  const isUser = Boolean(row.is_user);
  const isSystem = Boolean(row.is_system);
  let alternatives: string[] | undefined;
  let alternativeIndex: number | undefined;
  let content = mes;
  if (Array.isArray(row.swipes) && row.swipes.length > 0) {
    const list = row.swipes.map(s => String(s ?? ""));
    let idx = typeof row.swipe_id === "number" && Number.isFinite(row.swipe_id) ? Math.floor(row.swipe_id) : 0;
    idx = Math.max(0, Math.min(list.length - 1, idx));
    // ST 导出保证 mes 等于 swipes[swipe_id]；若不一致（例如手工编辑过），以 mes 为准并同步到当前槽位
    if (mes && list[idx] !== mes) list[idx] = mes;
    alternatives = list;
    alternativeIndex = idx;
    content = list[idx] ?? mes;
  }
  const name = typeof row.name === "string" && row.name ? row.name : undefined;
  return {
    id: msgId(),
    role: isUser ? "user" : "assistant",
    content,
    createdAt: toIso(row.send_date, fallbackTime),
    speakerName: name,
    ...(isSystem ? { isSystem: true, excludeFromContext: true } : {}),
    ...(alternatives ? { alternatives, alternativeIndex } : {}),
    sourceEntry: structuredClone(row),
  };
}

/** 解析 ST 聊天记录文件（支持 JSON 数组或 JSONL 行格式）。 */
export function parseStChatFile(text: string): ParsedStChat {
  const trimmed = text.replace(/^﻿/, "").trim();
  if (!trimmed) throw new Error("聊天记录文件为空");
  let rows: Record<string, unknown>[];
  try {
    const parsed = JSON.parse(trimmed);
    if (Array.isArray(parsed)) rows = parsed.filter(r => r && typeof r === "object");
    else throw new Error("not-array");
  } catch {
    rows = trimmed.split(/\r?\n/).map(l => l.trim()).filter(Boolean).map(line => {
      const obj = JSON.parse(line);
      return obj && typeof obj === "object" ? obj as Record<string, unknown> : {};
    });
  }
  if (!rows.length) throw new Error("聊天记录中没有内容");

  const first = rows[0];
  const looksLikeHeader = ("user_name" in first || "character_name" in first || "chat_metadata" in first || "create_date" in first) && !("mes" in first);
  const header = looksLikeHeader ? first : { user_name: "User", character_name: "角色", chat_metadata: {} };
  const dataRows = looksLikeHeader ? rows.slice(1) : rows;
  const chatMetadata = header.chat_metadata && typeof header.chat_metadata === "object" && !Array.isArray(header.chat_metadata)
    ? structuredClone(header.chat_metadata as Record<string, unknown>) : {};
  const createDate = toIso(header.create_date ?? header.createdAt, new Date().toISOString());
  const messages = dataRows.map((r, i) => rowToMessage(r, i, createDate)).filter(m => m.content || m.alternatives?.length || m.isSystem);
  return {
    userName: typeof header.user_name === "string" ? header.user_name : "用户",
    characterName: typeof header.character_name === "string" ? header.character_name : "角色",
    createdAt: createDate,
    chatMetadata,
    header: structuredClone(header),
    messages,
  };
}

/** 导出为 ST 兼容的 .json（数组）或 .jsonl（行分隔）字符串，保留未知元数据字段。 */
export function exportStChatFile(session: ChatSession, format: "json" | "jsonl", characterName: string, userName: string): string {
  const baseHeader = session.sourceChatHeader ?? {};
  const chatMetadata: Record<string, unknown> = {
    ...(session.chatMetadata ?? {}),
    ...(session.branchFrom ? { branch_from: session.branchFrom } : {}),
  };
  const header: Record<string, unknown> = {
    ...baseHeader,
    user_name: userName,
    character_name: characterName,
    create_date: baseHeader.create_date ?? session.createdAt,
    chat_metadata: chatMetadata,
  };
  const lines: Record<string, unknown>[] = session.messages.map(m => {
    const base = m.sourceEntry ? structuredClone(m.sourceEntry) : {};
    const row: Record<string, unknown> = {
      ...base,
      name: m.speakerName ?? (m.role === "user" ? userName : characterName),
      is_user: m.role === "user",
      send_date: base.send_date ?? m.createdAt,
      mes: m.content,
      extra: base.extra && typeof base.extra === "object" ? base.extra : {},
    };
    if (m.isSystem) row.is_system = true;
    else if ("is_system" in row) delete row.is_system;

    if (m.alternatives?.length) {
      const swipes = [...m.alternatives];
      const idx = Math.max(0, Math.min(swipes.length - 1, m.alternativeIndex ?? 0));
      swipes[idx] = m.content;
      row.swipes = swipes;
      row.swipe_id = idx;
      if (Array.isArray(base.swipe_info)) {
        const info = [...base.swipe_info];
        while (info.length < swipes.length) info.push({ send_date: m.createdAt });
        row.swipe_info = info.slice(0, swipes.length);
      }
    } else {
      delete row.swipes;
      delete row.swipe_id;
    }
    return row;
  });
  const all = [header, ...lines];
  return format === "jsonl" ? all.map(r => JSON.stringify(r)).join("\n") + "\n" : JSON.stringify(all, null, 2);
}
