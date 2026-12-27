import type { WorldInfoEntry } from "@core/types.ts";

export function splitWorldKeys(value: string): string[] {
  const keys: string[] = [];
  let start = 0, regex = false, escaped = false;
  for (let i = 0; i < value.length; i++) {
    const ch = value[i];
    if (regex) {
      if (escaped) { escaped = false; continue; }
      if (ch === "\\") { escaped = true; continue; }
      if (ch === "/") regex = false;
      continue;
    }
    if (ch === "/" && !value.slice(start, i).trim()) { regex = true; continue; }
    if (ch === "," || ch === "，" || ch === "\n") {
      const key = value.slice(start, i).trim();
      if (key) keys.push(key);
      start = i + 1;
    }
  }
  const last = value.slice(start).trim();
  if (last) keys.push(last);
  return keys;
}

export function updateWorldEntryField(entry: WorldInfoEntry, field: string, value: string, checked = false): void {
  const split = () => splitWorldKeys(value);
  if (field.startsWith("scan:")) {
    const source = field.slice(5) as NonNullable<WorldInfoEntry["scanSources"]>[number];
    if (["persona", "description", "personality", "scenario", "depthPrompt", "creatorNotes"].includes(source)) {
      const sources = new Set(entry.scanSources ?? []);
      checked ? sources.add(source) : sources.delete(source);
      entry.scanSources = [...sources];
    }
    return;
  }
  switch (field) {
    case "title": entry.title = value; break;
    case "keys": entry.keys = split(); break;
    case "secondaryKeys": entry.secondaryKeys = split(); break;
    case "content": entry.content = value; break;
    case "group": entry.group = value.trim(); break;
    case "outletName": entry.outletName = value.trim(); break;
    case "generationTypes": entry.generationTypes = split(); break;
    case "selective": case "excludeRecursion": case "preventRecursion":
    case "groupOverride": case "useGroupScoring": case "ignoreBudget":
    case "constant": case "caseSensitive": case "wholeWord": case "recursive": entry[field] = checked; break;
    case "sticky": case "cooldown": case "delay": case "delayUntilRecursion":
      entry[field] = Math.max(0, Math.min(10000, Math.floor(Number(value) || 0))); break;
    case "order": entry.order = Math.floor(Number(value) || 0); break;
    case "scanDepth": entry.scanDepth = Math.max(0, Math.min(1000, Math.floor(Number(value) || 0))); break;
    case "maxTokens": entry.maxTokens = value.trim() && Number(value) > 0 ? Math.floor(Number(value)) : undefined; break;
    case "probability": entry.probability = value.trim() ? Math.max(0, Math.min(100, Number(value) || 0)) : 100; break;
    case "groupWeight": entry.groupWeight = Math.max(1, Math.min(10000, Number(value) || 100)); break;
    case "depth": entry.depth = Math.max(0, Math.min(200, Math.floor(Number(value) || 0))); break;
    case "selectiveLogic":
      if (value === "any" || value === "all" || value === "notAny" || value === "notAll") entry.selectiveLogic = value;
      break;
    case "role":
      if (value === "system" || value === "user" || value === "assistant") entry.role = value;
      break;
    case "position":
      if (["afterCharacter", "beforeCharacter", "depth", "beforeExamples", "afterExamples", "authorNoteTop", "authorNoteBottom", "outlet"].includes(value))
        entry.position = value as WorldInfoEntry["position"];
      break;
  }
}

export function validWorldEntry(entry: WorldInfoEntry): boolean {
  return Boolean(entry.content.trim() && (entry.constant || entry.keys.some(k => k.trim())) &&
    (entry.position !== "outlet" || entry.outletName?.trim()));
}

export function commitWorldEntry(entries: WorldInfoEntry[], entry: WorldInfoEntry): boolean {
  if (!validWorldEntry(entry)) return false;
  const index = entries.findIndex(e => e.id === entry.id);
  if (index < 0) entries.push(structuredClone(entry));
  else entries[index] = structuredClone(entry);
  return true;
}
