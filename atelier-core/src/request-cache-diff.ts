/** 相邻两轮最终请求的前缀缓存差异分析：一致前缀 / 首处差异 / 差异之后 / 本次新增。 */
import type { Role } from "./types.ts";
import { countTokens } from "./tokenizer.ts";

export interface RequestMessageLike {
  role: Role | string;
  content: string;
}

export type CacheSlotStatus = "hit" | "break" | "cascade" | "appended";

export interface RequestCacheDiff {
  status: "no-previous" | "compared" | "identical";
  modelChanged: boolean;
  messageStatus: CacheSlotStatus[];
  breakIndex: number | null;
  breakReason?: string;
  totals: {
    totalTokens: number;
    hitTokens: number;
    breakTokens: number;
    cascadeTokens: number;
    appendedTokens: number;
    prefixHitRate: number | null;
  };
  counts: { hit: number; break: number; cascade: number; appended: number };
  /** 首处差异的简短行对比（最多各 3 行），帮助定位是哪段内容变动破坏了前缀。 */
  diffPreview?: { before: string[]; after: string[] };
}

function canonical(message: RequestMessageLike): string {
  return `${message.role}\u0000${message.content}`;
}

export function computeRequestCacheDiff(
  current: RequestMessageLike[],
  previous: RequestMessageLike[] | undefined,
  options: { model?: string; previousModel?: string; modelName?: string } = {},
): RequestCacheDiff {
  const modelName = options.modelName ?? options.model ?? "";
  const tokenCost = (m: RequestMessageLike) => countTokens(m.content, modelName) + 4;
  const messageStatus: CacheSlotStatus[] = [];
  const counts = { hit: 0, break: 0, cascade: 0, appended: 0 };
  let hitTokens = 0, breakTokens = 0, cascadeTokens = 0, appendedTokens = 0;
  const bump = (s: CacheSlotStatus, tokens: number) => {
    counts[s] += 1;
    if (s === "hit") hitTokens += tokens;
    else if (s === "break") breakTokens += tokens;
    else if (s === "cascade") cascadeTokens += tokens;
    else appendedTokens += tokens;
  };
  const totalTokens = current.reduce((sum, m) => sum + tokenCost(m), 0);

  if (!previous?.length) {
    for (const m of current) { messageStatus.push("appended"); bump("appended", tokenCost(m)); }
    return {
      status: "no-previous", modelChanged: false, messageStatus, breakIndex: null,
      totals: { totalTokens, hitTokens, breakTokens, cascadeTokens, appendedTokens, prefixHitRate: null },
      counts,
    };
  }

  const prevModel = options.previousModel ?? "";
  const modelChanged = Boolean(prevModel && options.model && prevModel !== options.model);
  let breakIndex: number | null = modelChanged ? 0 : null;
  let breakReason: string | undefined = modelChanged ? "模型已变更，所有请求前缀重新计算" : undefined;
  let diffPreview: { before: string[]; after: string[] } | undefined;

  const overlap = Math.min(current.length, previous.length);
  for (let i = 0; i < overlap; i++) {
    const curTokens = tokenCost(current[i]);
    if (breakIndex !== null) {
      messageStatus.push("cascade");
      bump("cascade", curTokens);
      continue;
    }
    if (canonical(current[i]) === canonical(previous[i])) {
      messageStatus.push("hit");
      bump("hit", curTokens);
    } else {
      breakIndex = i;
      if (current[i].role !== previous[i].role) breakReason = `第 ${i + 1} 条消息角色由 ${previous[i].role} 变为 ${current[i].role}`;
      else breakReason = `第 ${i + 1} 条 ${current[i].role} 消息正文发生变化`;
      const prevLines = previous[i].content.split("\n").filter(line => line.trim());
      const curLines = current[i].content.split("\n").filter(line => line.trim());
      diffPreview = { before: prevLines.slice(0, 3), after: curLines.slice(0, 3) };
      messageStatus.push("break");
      bump("break", curTokens);
    }
  }
  for (let i = overlap; i < current.length; i++) {
    const tokens = tokenCost(current[i]);
    if (breakIndex === null) {
      // 上次的前缀完整保留，多出来的是历史追加
      messageStatus.push("appended");
      bump("appended", tokens);
    } else {
      messageStatus.push("cascade");
      bump("cascade", tokens);
    }
  }
  // 当前比上次短（如删消息/截断），但 overlap 内前缀完全一致：交集前缀仍然命中
  const prefixHitRate = totalTokens > 0 ? hitTokens / totalTokens : null;
  return {
    status: breakIndex === null ? "identical" : "compared",
    modelChanged, messageStatus, breakIndex, breakReason, diffPreview,
    totals: { totalTokens, hitTokens, breakTokens, cascadeTokens, appendedTokens, prefixHitRate },
    counts,
  };
}
