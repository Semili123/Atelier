import type { TextRule } from "./text-rules.ts";
import { applyRegexChain, type StRegexScript } from "./regex-engine.ts";
import { expandMacros } from "../../atelier-core/src/macros.ts";

self.onmessage = (event: MessageEvent) => {
  const data = event.data as {
    mode?: string;
    items: Array<{ text: string; role?: string; placement?: number; depth?: number }>;
    rules?: TextRule[];
    scripts?: StRegexScript[];
    options?: { isPrompt?: boolean; isMarkdown?: boolean; characterName?: string; userName?: string };
  };

  if (data.mode === "st") {
    const characterName = data.options?.characterName || "角色";
    const userName = data.options?.userName || "用户";
    const expandCache = new Map<string, string>();
    const expandMacro = (s: string): string => {
      if (!s.includes("{{")) return s;
      const cached = expandCache.get(s);
      if (cached !== undefined) return cached;
      const out = expandMacros(s, {
        character: { name: characterName, description: "", personality: "", scenario: "", firstMessage: "", exampleDialogues: [] },
        userName,
      }).text;
      expandCache.set(s, out);
      return out;
    };
    const results = data.items.map(item => applyRegexChain(data.scripts ?? [], item.text, {
      placement: item.placement ?? 2,
      isPrompt: data.options?.isPrompt === true,
      isMarkdown: data.options?.isMarkdown === true,
      depth: item.depth,
      expandMacro,
    }).text);
    self.postMessage(results);
    return;
  }

  const { items, rules } = event.data as { items: Array<{ text: string; role: string }>; rules: TextRule[] };
  const results = items.map(item => {
    let text = item.text;
    for (const rule of rules) {
      if (!rule.enabled || !rule.pattern || (rule.scope !== "both" && rule.scope !== item.role)) continue;
      try {
        if (rule.pattern.length > 500 || !/^[gimus]*$/.test(rule.flags)) throw new Error();
        const expression = new RegExp(rule.pattern, rule.flags);
        text = text.replace(expression, rule.replacement).slice(0, 100000);
      } catch { return { text: item.text, error: "表达式或标志无效：" + rule.name }; }
    }
    return { text };
  });
  self.postMessage(results);
};
