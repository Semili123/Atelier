/** 结构化生成候选项：独立后台调用生成多角色行动库，而非从正文解析 <options>（纯函数）。 */

export type CandidateCountMode = "few" | "medium" | "many";

export interface CandidateActor {
  name: string;
  actions: string[];
  routeTags?: string[];
}

export interface FeaturedCandidate {
  text: string;
  actors: string[];
  event?: boolean;
  scene?: boolean;
  routeTag?: string;
}

export interface StoryCandidateSet {
  actors: CandidateActor[];
  event?: string;
  scene?: string;
  featured: FeaturedCandidate[];
  eventRouteTag?: string;
  sceneRouteTag?: string;
}

export function cleanText(value: unknown, maxLen = 160): string {
  if (typeof value !== "string") return "";
  return value.replace(/\s+/g, " ").trim().slice(0, maxLen).trim();
}

function stringArray(value: unknown, maxItems = 4, maxLen = 160): string[] {
  if (!Array.isArray(value)) return [];
  const seen = new Set<string>();
  const out: string[] = [];
  for (const item of value) {
    const s = cleanText(item, maxLen);
    if (s && !seen.has(s)) { seen.add(s); out.push(s); }
    if (out.length >= maxItems) break;
  }
  return out;
}

/** 从模型原始输出稳健提取 JSON 并校验/补齐候选集合。 */
export function parseStoryCandidates(raw: string, countMode: CandidateCountMode = "few"): StoryCandidateSet {
  const cleaned = raw.replace(/<think>[\s\S]*?<\/think>/gi, "").replace(/```(?:json)?/gi, "");
  const start = cleaned.indexOf("{");
  const end = cleaned.lastIndexOf("}");
  if (start < 0 || end <= start) throw new Error("模型没有返回候选 JSON，请重试生成。");
  let parsed: unknown;
  try {
    parsed = JSON.parse(cleaned.slice(start, end + 1));
  } catch {
    throw new Error("候选项 JSON 解析失败，可以再点「生成候选项」。");
  }
  if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
    throw new Error("候选项格式不正确（不是对象）。");
  }
  const obj = parsed as Record<string, unknown>;
  const maxActors = countMode === "few" ? 2 : countMode === "medium" ? 3 : 4;
  const maxActions = 3;
  const actors: CandidateActor[] = [];
  if (Array.isArray(obj.actors)) {
    for (const item of obj.actors) {
      if (!item || typeof item !== "object") continue;
      const a = item as Record<string, unknown>;
      const name = cleanText(a.name, 40);
      const actions = stringArray(a.actions, maxActions, 120);
      if (!name || !actions.length) continue;
      if (actors.some(existing => existing.name === name)) continue;
      const routeTags = stringArray(a.routeTags, actions.length, 40);
      actors.push({ name, actions, ...(routeTags.length ? { routeTags } : {}) });
      if (actors.length >= maxActors) break;
    }
  }
  const event = cleanText(obj.event, 120) || undefined;
  const scene = cleanText(obj.scene, 120) || undefined;
  const maxFeatured = countMode === "few" ? 4 : countMode === "medium" ? 5 : 6;
  const featured: FeaturedCandidate[] = [];
  if (Array.isArray(obj.featured)) {
    for (const item of obj.featured) {
      if (!item || typeof item !== "object") continue;
      const f = item as Record<string, unknown>;
      const text = cleanText(f.text, 160);
      if (!text) continue;
      const actorNames = stringArray(f.actors, 4, 40).filter(n => actors.some(a => a.name === n));
      featured.push({
        text,
        actors: actorNames,
        ...(f.event === true ? { event: true } : {}),
        ...(f.scene === true ? { scene: true } : {}),
        ...(cleanText(f.routeTag, 40) ? { routeTag: cleanText(f.routeTag, 40) } : {}),
      });
      if (featured.length >= maxFeatured) break;
    }
  }
  // 容错补齐：模型漏给 featured 时，用演员动作 + 事件/场景组装精选项，保证用户总有可点选项。
  if (!featured.length) {
    for (const actor of actors.slice(0, 3)) {
      featured.push({ text: `${actor.name}：${actor.actions[0]}`, actors: [actor.name] });
    }
    if (event) featured.push({ text: `突发：${event}`, actors: [], event: true });
    if (scene && featured.length < 4) featured.push({ text: `转场：${scene}`, actors: [], scene: true });
  }
  if (!featured.length && !actors.length) throw new Error("这次模型返回的候选为空，可以再点「生成候选项」。");
  const eventRouteTag = cleanText(obj.eventRouteTag, 40) || undefined;
  const sceneRouteTag = cleanText(obj.sceneRouteTag, 40) || undefined;
  return { actors, ...(event ? { event } : {}), ...(scene ? { scene } : {}), featured,
    ...(eventRouteTag ? { eventRouteTag } : {}), ...(sceneRouteTag ? { sceneRouteTag } : {}) };
}

export interface CandidateTabOption {
  id: string;
  label: string;
}

export function candidateTabs(set: StoryCandidateSet): CandidateTabOption[] {
  const tabs: CandidateTabOption[] = [{ id: "featured", label: "精选" }];
  for (const actor of set.actors) tabs.push({ id: `actor:${actor.name}`, label: actor.name });
  if (set.event) tabs.push({ id: "event", label: "突发事件" });
  if (set.scene) tabs.push({ id: "scene", label: "场景转换" });
  return tabs;
}

export function candidateItemsForTab(set: StoryCandidateSet, tabId: string): string[] {
  if (!tabId || tabId === "featured") return set.featured.map(f => f.text);
  if (tabId === "event") return set.event ? [set.event] : [];
  if (tabId === "scene") return set.scene ? [set.scene] : [];
  if (tabId.startsWith("actor:")) {
    const name = tabId.slice("actor:".length);
    return set.actors.find(a => a.name === name)?.actions ?? [];
  }
  return [];
}

export function buildCandidatePrompt(input: {
  characterName: string;
  userName: string;
  countMode: CandidateCountMode;
  history: Array<{ role: string; content: string }>;
  memorySummary?: string;
  scenario?: string;
}): Array<{ role: "system" | "user"; content: string }> {
  const countSpec = input.countMode === "few"
    ? "精选 featured 给 3 项，actors 最多 2 位（每位的 actions 给 3 个不同方向），event 和 scene 各最多 1 个。"
    : input.countMode === "medium"
      ? "精选 featured 给 4 项，actors 最多 3 位（每位的 actions 给 3 个），event 和 scene 各最多 1 个。"
      : "精选 featured 给 5 项，actors 最多 4 位（每位的 actions 给 3 个），event 和 scene 各 1 个。";
  const system = `你是角色扮演剧情导演。根据当前剧情与人物性格，推演下一轮玩家可以采取的行动选项。
只输出一个 JSON 对象，不要输出任何解释、前言、Markdown 代码块或 XML。
JSON 结构：
{"actors":[{"name":"角色名","actions":["行动1","行动2","行动3"]}],"event":"一个符合当前氛围的新突发发展","scene":"一个推进时间/地点的场景转换","featured":[{"text":"完整的下一步行动指引","actors":["涉及角色"],"event":false,"scene":false}]}
规则：
1. ${countSpec}
2. 玩家角色名为「${input.userName}」，焦点对手为「${input.characterName}」。若存在玩家视角角色「${input.userName}」或在场对手，actions 要写给玩家或对应角色执行的具体动作（每条 25–70 字），每条都要真正推进剧情、关系或信息，不能只是眼神、姿势微调或原地重复。
3. 不同选项要覆盖明显不同的方向：稳步推进当前线索、一个符合人设的意外/转折、或引入新话题与行动。禁止选项之间高度雷同。
4. featured 把 1–2 个角色意图或「角色+突发事件/场景转换」融合成自然连贯、因果通顺的一步行动指引（40–90 字），不要机械拼接，标明涉及的 actors，包含 event/scene 时把对应字段设为 true。
5. 用故事的语言（中文故事用中文）输出，语气和尺度贴合当前故事氛围。`;
  const turns = input.history.slice(-10).map(m => `${m.role === "user" ? input.userName : m.role === "assistant" ? input.characterName : "系统"}：${m.content}`).join("\n\n");
  const user = [
    input.scenario ? `【场景背景】\n${input.scenario}` : "",
    input.memorySummary ? `【前情摘要】\n${input.memorySummary}` : "",
    `【最近剧情】\n${turns || "（刚开局，暂无后续）"}`,
    `请为「${input.userName}」规划下一步行动候选，只输出 JSON。`,
  ].filter(Boolean).join("\n\n");
  return [{ role: "system", content: system }, { role: "user", content: user }];
}
