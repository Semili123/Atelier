import type { TextRule } from "./text-rules.ts";
import type { QuickCommand } from "./command-market.ts";

export interface SillyPackage {
  id: string;
  name: string;
  source: string;
  enabled: boolean;
  rules: TextRule[];
  commands: QuickCommand[];
}

type Obj = Record<string, unknown>;
const obj = (x: unknown): Obj => x && typeof x === "object" && !Array.isArray(x) ? x as Obj : {};
const str = (x: unknown): string => typeof x === "string" ? x : "";
const list = (x: unknown): unknown[] => Array.isArray(x) ? x : [];

export function parseSillyAssets(value: unknown, prefix: string): { rules: TextRule[]; commands: QuickCommand[]; skipped: number } {
  const root = obj(value);
  const rules: TextRule[] = [], commands: QuickCommand[] = [];
  let skipped = 0, index = 0;
  const regexes = Array.isArray(value) ? value : Array.isArray(root.regex_scripts) ? root.regex_scripts :
    Array.isArray(root.regexScripts) ? root.regexScripts : root.findRegex !== undefined ? [root] : [];
  for (const raw of regexes.slice(0, 200)) {
    const item = obj(raw);
    let pattern = str(item.findRegex), flags = "g";
    const wrapped = pattern.match(/^\/(.*)\/([a-z]*)$/s);
    if (wrapped) { pattern = wrapped[1]; flags = wrapped[2]; }
    const placement = list(item.placement);
    const user = placement.includes(1), assistant = placement.includes(2);
    if (!pattern || pattern.length > 500 || !/^[gimus]*$/.test(flags) ||
      list(item.trimStrings).length || (!user && !assistant)) { skipped++; continue; }
    try { new RegExp(pattern, flags); } catch { skipped++; continue; }
    rules.push({ id: prefix + "-r" + index++, name: str(item.scriptName) || "SillyTavern 正则",
      pattern, flags, replacement: str(item.replaceString).replace(/\{\{match\}\}/gi, "$&").replace(/\$0/g, "$&"),
      enabled: item.disabled !== true, scope: user && assistant ? "both" : user ? "user" : "assistant",
      promptOnly: item.promptOnly === true || item.markdownOnly === false && item.displayOnly === false,
      runOnDisplay: item.markdownOnly !== false && item.displayOnly !== false });
  }
  const replies = list(root.qrList ?? root.quickReplies);
  for (const raw of replies.slice(0, 200)) {
    const item = obj(raw), name = str(item.label || item.name), text = str(item.message);
    if (!name || !text || text.trimStart().startsWith("/") || item.isHidden === true) { skipped++; continue; }
    commands.push({ id: prefix + "-q" + index++, name, text, prompt: "", mode: "fill",
      rewrite: false, temporary: false, keepText: true, keepPrompt: false });
  }
  return { rules, commands, skipped };
}

export interface RepoFile { path: string; url: string }
export interface RepoListing { source: string; name: string; manifest: boolean; files: RepoFile[] }

export async function listSillyRepository(input: string): Promise<RepoListing> {
  const match = input.trim().match(/^(?:https:\/\/github\.com\/)?([\w.-]+)\/([\w.-]+?)(?:\.git)?\/?$/);
  if (!match) throw new Error("请输入 GitHub 仓库地址或 owner/repo。");
  const [, owner, repo] = match;
  const base = "https://api.github.com/repos/" + encodeURIComponent(owner) + "/" + encodeURIComponent(repo);
  async function get(url: string) {
    const response = await fetch(url);
    if (!response.ok) throw new Error("GitHub 请求失败（" + response.status + "），请稍后重试。");
    return response.json();
  }
  const meta = obj(await get(base)), branch = str(meta.default_branch);
  if (!branch) throw new Error("无法读取仓库默认分支。");
  const tree = obj(await get(base + "/git/trees/" + encodeURIComponent(branch) + "?recursive=1"));
  const paths = list(tree.tree).map(obj).filter(x => x.type === "blob").map(x => str(x.path));
  const files = paths.filter(path => /\.json$/i.test(path) &&
    (/(?:^|\/)(?:assets|regex|quick.?repl(?:y|ies)|scripts)(?:\/|[-_.])/i.test(path) ||
      /(?:regex|quick.?repl)/i.test(path)) &&
    !/(?:^|\/)(?:manifest|package|package-lock|tsconfig)\.json$/i.test(path))
    .slice(0, 100).map(path => ({ path, url: "https://raw.githubusercontent.com/" +
      encodeURIComponent(owner) + "/" + encodeURIComponent(repo) + "/" + encodeURIComponent(branch) + "/" +
      path.split("/").map(encodeURIComponent).join("/") }));
  return { source: "https://github.com/" + owner + "/" + repo, name: str(meta.name) || repo,
    manifest: paths.includes("manifest.json"), files };
}

export async function loadSillyFiles(files: RepoFile[], prefix: string) {
  const result = { rules: [] as TextRule[], commands: [] as QuickCommand[], skipped: 0 };
  for (const [index, file] of files.entries()) {
    const response = await fetch(file.url);
    if (!response.ok) throw new Error("无法读取 " + file.path);
    const body = await response.text();
    if (body.length > 2 * 1024 * 1024) throw new Error("文件过大：" + file.path);
    const parsed = parseSillyAssets(JSON.parse(body), prefix + "-" + index);
    result.rules.push(...parsed.rules);
    result.commands.push(...parsed.commands);
    result.skipped += parsed.skipped;
  }
  return result;
}
