/** STScript 在会话上的执行封装：原子更新会话变量与全局变量，本地输出以 excludeFromContext 系统消息落盘（不进 LLM 上下文）。 */
import type { ChatSession } from "../../atelier-core/src/types.ts";
import { runStScript, macroCharacterFromCard, type StScriptResult } from "../../atelier-core/src/stscript.ts";
import { state, scheduleSave } from "./app-state.ts";
import { newId, nowIso } from "./state.ts";
import { render, showToast } from "./app-render.ts";

export function executeStScriptOnSession(session: ChatSession, script: string): StScriptResult {
  const card = state.characters.find(c => c.id === session.characterId) ?? state.characters[0];
  const res = runStScript(script, {
    character: macroCharacterFromCard(card ?? {
      name: session.title || "角色", description: "", personality: "", scenario: "", firstMessage: "", exampleDialogues: [],
    }),
    userName: session.personaName || "用户",
    variables: {
      ...(session.macroVariables ?? {}),
      global: state.globalMacroVariables ?? {},
    },
    messages: session.messages,
  });
  if (res.ok || Object.keys(res.variables.chat ?? {}).length) {
    const { global, ...chatVars } = res.variables;
    session.macroVariables = chatVars;
    if (global) state.globalMacroVariables = global;
  }
  const content = res.ok
    ? (res.output || `脚本已执行（${res.executed} 条命令，未产生文本输出）`)
    : `脚本执行中止：${res.errors.join("；")}${res.output ? `\n已输出：${res.output}` : ""}`;
  session.messages.push({
    id: newId("script"), role: "system", content, createdAt: nowIso(), isSystem: true, excludeFromContext: true,
  });
  session.updatedAt = nowIso();
  scheduleSave();
  render();
  if (!res.ok) showToast(`STScript 出错：${res.errors[0]}`);
  else if (res.output) showToast(res.output.split("\n")[0].slice(0, 60));
  return res;
}
