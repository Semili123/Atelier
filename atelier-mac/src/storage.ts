import type { AppState } from "./state.ts";

/** 持久化层：运行时的 AppState 不变，落盘时按 meta/library/characters/sessions 分片，图片转为内容寻址的媒体文件。 */
export interface MediaAsset {
  reference: string;
  dataUrl: string;
  bytes: Uint8Array;
}

export interface SessionShard {
  characterId: string;
  current: unknown;
  archived: unknown;
}

export interface CharacterShards {
  order: string[];
  cards: Record<string, Record<string, unknown>>;
}

export interface StorageShards {
  meta: Record<string, unknown>;
  library: Record<string, unknown>;
  characters: CharacterShards;
  sessions: Record<string, SessionShard>;
}

export interface StorageWriter {
  writeShard(path: string, json: string): Promise<boolean>;
  deleteShard(path: string): Promise<void>;
  writeMedia(reference: string, bytes: Uint8Array): Promise<void>;
}

export interface SaveReport {
  written: string[];
  deleted: string[];
  media: number;
}

export const MEDIA_PREFIX = "media://";
export const STORAGE_LAYOUT_VERSION = 3;

const EXTENSIONS: Record<string, string> = {
  "image/png": "png",
  "image/jpeg": "jpg",
  "image/webp": "webp",
  "image/gif": "gif",
  "image/avif": "avif",
  "image/svg+xml": "svg",
};

function fnv1a(bytes: Uint8Array, seed: number): number {
  let hash = seed >>> 0;
  for (const byte of bytes) {
    hash = (hash ^ byte) >>> 0;
    hash = Math.imul(hash, 16777619) >>> 0;
  }
  return hash >>> 0;
}

/** 内容寻址键（非安全哈希）：两条 FNV-1a 通道加字节长度，保证同一图片引用稳定。 */
function contentKey(bytes: Uint8Array): string {
  const a = fnv1a(bytes, 2166136261).toString(16).padStart(8, "0");
  const b = fnv1a(bytes, 2166136261 ^ 0x9e3779b9).toString(16).padStart(8, "0");
  return `${a}${b}-${bytes.length.toString(36)}`;
}

function decodeBase64(payload: string): Uint8Array | null {
  try {
    const binary = atob(payload);
    const bytes = new Uint8Array(binary.length);
    for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
    return bytes;
  } catch {
    return null;
  }
}

export function decodeMedia(dataUrl: unknown): MediaAsset | null {
  if (typeof dataUrl !== "string") return null;
  const match = dataUrl.match(/^data:(image\/[a-z0-9.+-]+);base64,([A-Za-z0-9+/]+=*)$/i);
  if (!match) return null;
  const bytes = decodeBase64(match[2]);
  if (!bytes || !bytes.length) return null;
  const extension = EXTENSIONS[match[1].toLowerCase()] ?? "bin";
  return { reference: `${MEDIA_PREFIX}${contentKey(bytes)}.${extension}`, dataUrl, bytes };
}

function encodePathId(id: string): string {
  return Array.from(new TextEncoder().encode(id), byte => byte.toString(16).padStart(2, "0")).join("");
}

/** 把运行时状态拆成可独立写入的分片，同时抽出全部内联图片。 */
export function splitIntoShards(state: AppState): { shards: StorageShards; media: MediaAsset[] } {
  const media = new Map<string, MediaAsset>();
  const walk = (value: unknown): unknown => {
    const asset = decodeMedia(value);
    if (asset) {
      media.set(asset.reference, asset);
      return asset.reference;
    }
    if (Array.isArray(value)) return value.map(walk);
    if (value && typeof value === "object") {
      return Object.fromEntries(Object.entries(value as Record<string, unknown>).map(([key, item]) => [key, walk(item)]));
    }
    return value;
  };
  const sessionIds = new Set([...Object.keys(state.sessions ?? {}), ...Object.keys(state.chatArchives ?? {})]);
  const sessions: Record<string, SessionShard> = {};
  for (const id of sessionIds) {
    sessions[id] = {
      characterId: id,
      current: state.sessions?.[id] ?? null,
      archived: state.chatArchives?.[id] ?? [],
    };
  }
  const shards: StorageShards = {
    meta: {
      version: state.version,
      settings: state.settings,
      providers: state.providers,
      globalMacroVariables: state.globalMacroVariables ?? {},
      activeCharacterId: state.activeCharacterId,
      activeGroupId: state.activeGroupId ?? null,
      groups: state.groups ?? [],
      activePresetId: state.activePresetId,
      inspectorOpen: state.inspectorOpen,
      onboardingComplete: state.onboardingComplete === true,
    },
    library: {
      presets: state.presets,
      worldBooks: state.worldBooks ?? [],
      ragDocuments: state.ragDocuments ?? [],
      extensions: state.extensions ?? [],
      userPersonas: state.userPersonas ?? [],
      defaultPersonaId: state.defaultPersonaId ?? null,
      loginPersonaId: state.loginPersonaId ?? null,
      sillyPackages: state.sillyPackages ?? [],
      textRules: state.textRules ?? [],
      quickCommands: state.quickCommands ?? [],
      quickPhrases: state.quickPhrases ?? [],
      cardVersions: state.cardVersions ?? {},
      cardVersionActive: state.cardVersionActive ?? {},
      cardConversations: state.cardConversations ?? {},
    },
    characters: {
      order: state.characters.map(card => card.id),
      cards: Object.fromEntries(state.characters.map(card => [card.id, card as unknown as Record<string, unknown>])),
    },
    sessions,
  };
  return { shards: walk(shards) as StorageShards, media: [...media.values()] };
}

/** 分片路径：meta/library、角色索引与每角色一卡、sessions/<角色 id 的 hex>，杜绝路径穿越。 */
export function shardFiles(shards: StorageShards): Record<string, string> {
  const files: Record<string, string> = {
    meta: JSON.stringify(shards.meta),
    library: JSON.stringify(shards.library),
    "characters/index": JSON.stringify({ order: shards.characters.order }),
  };
  for (const id of shards.characters.order) {
    const card = shards.characters.cards[id];
    if (card) files[`characters/${encodePathId(id)}`] = JSON.stringify(card);
  }
  for (const [id, shard] of Object.entries(shards.sessions)) {
    files[`sessions/${encodePathId(id)}`] = JSON.stringify(shard);
  }
  return files;
}

export class StateSaver {
  private previous = new Map<string, string>();
  private writtenMedia = new Set<string>();
  private writer: StorageWriter;
  private queue: Promise<unknown> = Promise.resolve();
  private knownPaths = new Set<string>();

  constructor(writer: StorageWriter) {
    this.writer = writer;
  }

  /** 内容未变化的分片直接跳过；所有写盘串行入队，保证后发起的保存最后落盘，不会被慢的旧写覆盖。 */
  save(state: AppState): Promise<SaveReport> {
    const snapshot = structuredClone(state);
    const run = this.queue.then(() => this.writeNow(snapshot));
    this.queue = run.catch(() => undefined);
    return run;
  }

  private async writeNow(state: AppState): Promise<SaveReport> {
    const { shards, media } = splitIntoShards(state);
    const files = shardFiles(shards);
    const report: SaveReport = { written: [], deleted: [], media: 0 };
    for (const asset of media) {
      if (this.writtenMedia.has(asset.reference)) continue;
      await this.writer.writeMedia(asset.reference, asset.bytes);
      this.writtenMedia.add(asset.reference);
      report.media++;
    }
    for (const path of Object.keys(files).sort()) {
      if (this.previous.get(path) === files[path]) continue;
      await this.writer.writeShard(path, files[path]);
      this.previous.set(path, files[path]);
      this.knownPaths.add(path);
      report.written.push(path);
    }
    for (const path of [...this.knownPaths]) {
      if (path in files) continue;
      await this.writer.deleteShard(path);
      this.knownPaths.delete(path);
      this.previous.delete(path);
      report.deleted.push(path);
    }
    return report;
  }

  /** 导入备份或外部状态后调用：强制下一次全量写入，但保留已写路径清单用于清理废弃分片。 */
  reset(): void {
    this.previous.clear();
    this.writtenMedia.clear();
  }
}

/** 读取时把 media:// 引用还原成 data URL；文件缺失的字段直接移除。 */
export async function rehydrateMedia<T>(value: T, read: (reference: string) => Promise<string | null>): Promise<T> {
  const MISSING = Symbol("missing-media");
  const walk = async (item: unknown): Promise<unknown> => {
    if (typeof item === "string" && item.startsWith(MEDIA_PREFIX)) {
      const dataUrl = await read(item);
      return dataUrl === null ? MISSING : dataUrl;
    }
    if (Array.isArray(item)) {
      const entries = [];
      for (const entry of item) {
        const next = await walk(entry);
        if (next !== MISSING) entries.push(next);
      }
      return entries;
    }
    if (item && typeof item === "object") {
      const out: Record<string, unknown> = {};
      for (const [key, entry] of Object.entries(item as Record<string, unknown>)) {
        const next = await walk(entry);
        if (next !== MISSING) out[key] = next;
      }
      return out;
    }
    return item;
  };
  return (await walk(value)) as T;
}
