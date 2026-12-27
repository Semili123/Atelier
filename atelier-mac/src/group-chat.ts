import type { CharacterCard, ChatMessage, WorldInfoEntry } from "@core/types.ts";
import type { CharacterGroup } from "./state.ts";

/** 选择下一位发言角色：手动指定 > 点名优先（策略为 mention）> 轮询。 */
export function chooseNextSpeaker(
  group: CharacterGroup,
  messages: ChatMessage[],
  members: CharacterCard[],
  preferredSpeakerId?: string,
): CharacterCard | undefined {
  const validIds = group.memberIds.filter(id => members.some(m => m.id === id));
  if (!validIds.length) return undefined;
  if (preferredSpeakerId && validIds.includes(preferredSpeakerId)) return members.find(m => m.id === preferredSpeakerId);

  const lastUser = [...messages].reverse().find(m => m.role === "user");
  if (group.strategy === "mention" && lastUser) {
    const text = lastUser.content;
    const mentioned = validIds
      .map(id => members.find(m => m.id === id)!)
      .map(m => ({ m, atIdx: text.indexOf(`@${m.name}`), plainIdx: text.indexOf(m.name) }))
      .filter(x => x.atIdx >= 0 || x.plainIdx >= 0)
      .sort((x, y) => (x.atIdx >= 0 ? x.atIdx : x.plainIdx) - (y.atIdx >= 0 ? y.atIdx : y.plainIdx));
    if (mentioned.length) return mentioned[0].m;
  }

  // 轮询：找最后一条有 speakerId 的 assistant 消息，从它的下一位开始
  let lastSpoken: string | undefined;
  for (let i = messages.length - 1; i >= 0; i--) {
    const m = messages[i];
    if (m.role === "assistant" && (m.speakerId || m.speakerName)) {
      lastSpoken = m.speakerId ?? members.find(x => x.name === m.speakerName)?.id;
      break;
    }
  }
  if (lastSpoken && validIds.includes(lastSpoken)) {
    const idx = validIds.indexOf(lastSpoken);
    const nextId = validIds[(idx + 1) % validIds.length];
    return members.find(m => m.id === nextId);
  }
  return members.find(m => m.id === validIds[0]);
}

/** 合并群成员各自内嵌世界书（按内容去重）。 */
export function mergeGroupWorldInfo(members: CharacterCard[]): WorldInfoEntry[] {
  const out: WorldInfoEntry[] = [];
  const seen = new Set<string>();
  for (const member of members) {
    for (const entry of member.promptConfig?.worldInfo ?? []) {
      const key = entry.content.trim();
      if (!key || seen.has(key)) continue;
      seen.add(key);
      out.push(entry);
    }
  }
  return out;
}

/** 群聊规则块：说明在场成员、指定本次唯一发言者、禁止代写他人或用户台词。 */
export function buildGroupInstruction(group: CharacterGroup, speaker: CharacterCard, members: CharacterCard[]): string {
  const others = members.filter(m => m.id !== speaker.id).map(m => {
    const desc = (m.description || m.personality || "").trim().slice(0, 120);
    return desc ? `${m.name}（${desc}）` : m.name;
  });
  const roster = [`本次发言者：${speaker.name}`, others.length ? `其他在场角色：${others.join("、")}` : ""].filter(Boolean).join("；");
  return `【多角色群聊】你正在群聊《${group.name}》中参与对话。在场成员：${members.map(m => m.name).join("、")}。本次只扮演「${speaker.name}」一人发言、思考和行动，严禁代替其他角色或用户说话或做动作。${roster}。对话历史里的「【名字】」用于标明每条发言是谁说的。`;
}

/** 生成送入模型的群历史文本（加发言者前缀，不修改存储原消息）。 */
export function formatGroupHistoryMessage(message: ChatMessage, character: CharacterCard, userName: string): string {
  if (message.role === "system") return message.content;
  const name = message.role === "user"
    ? (message.personaName || userName || "用户")
    : (message.speakerName || character.name);
  return `【${name}】${message.content}`;
}
