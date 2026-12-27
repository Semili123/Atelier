self.onmessage = (event: MessageEvent<{ script: string; context: any }>) => {
  const { script, context } = event.data;
  try {
    const sandbox = Object.freeze({
      hook: context.hook,
      text: String(context.text ?? ""),
      messages: Object.freeze(Array.isArray(context.messages) ? context.messages.map((m: any) => Object.freeze({ role: String(m.role), content: String(m.content) })) : []),
      worldEntries: Object.freeze(Array.isArray(context.worldEntries) ? context.worldEntries.map((e: any) => Object.freeze({ id: String(e.id), content: String(e.content), order: Number(e.order) || 0, enabled: e.enabled !== false })) : []),
      characterName: String(context.characterName ?? ""),
      userName: String(context.userName ?? ""),
      generationType: String(context.generationType ?? "normal"),
    });
    const run = new Function("context", `"use strict";\n${script}\n`);
    const result = run(sandbox);
    if (typeof result === "string") self.postMessage({ raw: result });
    else self.postMessage({ raw: result && typeof result === "object" ? result : { text: sandbox.text } });
  } catch (error) {
    self.postMessage({ error: error instanceof Error ? error.message.slice(0, 300) : "脚本错误" });
  }
};
