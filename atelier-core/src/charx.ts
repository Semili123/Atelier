/** .charx（ZIP + card.json + assets/）解包器：零第三方依赖，基于 DecompressionStream 解压 deflate-raw 并校验 CRC32（纯函数）。 */

export interface CharxAsset {
  path: string;
  name: string;
  mime: string;
  bytes: Uint8Array;
}

export interface CharxPackage {
  cardJson: Record<string, unknown>;
  assets: CharxAsset[];
}

const CRC_TABLE = (() => {
  const table = new Uint32Array(256);
  for (let i = 0; i < 256; i++) {
    let c = i;
    for (let k = 0; k < 8; k++) c = (c & 1) ? (0xedb88320 ^ (c >>> 1)) : (c >>> 1);
    table[i] = c >>> 0;
  }
  return table;
})();

export function crc32(bytes: Uint8Array): number {
  let c = 0xffffffff;
  for (let i = 0; i < bytes.length; i++) c = CRC_TABLE[(c ^ bytes[i]) & 0xff] ^ (c >>> 8);
  return (c ^ 0xffffffff) >>> 0;
}

const B64_CHARS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
export function bytesToBase64(bytes: Uint8Array): string {
  let out = "";
  for (let i = 0; i < bytes.length; i += 3) {
    const b0 = bytes[i];
    const b1 = i + 1 < bytes.length ? bytes[i + 1] : 0;
    const b2 = i + 2 < bytes.length ? bytes[i + 2] : 0;
    out += B64_CHARS[b0 >> 2] + B64_CHARS[((b0 & 3) << 4) | (b1 >> 4)] +
      (i + 1 < bytes.length ? B64_CHARS[((b1 & 15) << 2) | (b2 >> 6)] : "=") +
      (i + 2 < bytes.length ? B64_CHARS[b2 & 63] : "=");
  }
  return out;
}

async function inflateRaw(data: Uint8Array): Promise<Uint8Array> {
  const DS = (globalThis as { DecompressionStream?: new (format: string) => TransformStream<Uint8Array, Uint8Array> }).DecompressionStream;
  if (!DS) throw new Error("当前环境不支持 deflate 解压（缺少 DecompressionStream）");
  const ds = new DS("deflate-raw");
  const writer = ds.writable.getWriter();
  const pump = (async () => {
    await writer.write(data);
    await writer.close();
  })();
  const bufPromise = new Response(ds.readable).arrayBuffer();
  const [_, buf] = await Promise.all([pump, bufPromise]);
  return new Uint8Array(buf);
}

export interface ZipEntryData {
  name: string;
  bytes: Uint8Array;
}

/** 读取 ZIP 中央目录并解出文件条目（支持 store 与 deflate，限制总量防解压炸弹）。 */
export async function readZipEntries(data: Uint8Array): Promise<ZipEntryData[]> {
  if (data.length < 22) throw new Error("ZIP 文件太小，不是有效的压缩包");
  const view = new DataView(data.buffer, data.byteOffset, data.byteLength);
  let eocd = -1;
  const minPos = Math.max(0, data.length - 65557);
  for (let i = data.length - 22; i >= minPos; i--) {
    if (view.getUint32(i, true) === 0x06054b50) { eocd = i; break; }
  }
  if (eocd < 0) throw new Error("找不到 ZIP 目录结尾，文件可能已损坏");
  const count = view.getUint16(eocd + 10, true);
  const cdSize = view.getUint32(eocd + 12, true);
  let ptr = view.getUint32(eocd + 16, true);
  if (count > 300) throw new Error("ZIP 内文件条目过多（>300）");
  if (ptr + cdSize > data.length) throw new Error("ZIP 中央目录越界");

  const decoder = new TextDecoder("utf-8");
  const out: ZipEntryData[] = [];
  let totalUncompressed = 0;
  for (let n = 0; n < count; n++) {
    if (ptr + 46 > data.length || view.getUint32(ptr, true) !== 0x02014b50) throw new Error("ZIP 中央目录条目损坏");
    const method = view.getUint16(ptr + 10, true);
    const crc = view.getUint32(ptr + 16, true);
    const compSize = view.getUint32(ptr + 20, true);
    const uncompSize = view.getUint32(ptr + 24, true);
    const nameLen = view.getUint16(ptr + 28, true);
    const extraLen = view.getUint16(ptr + 30, true);
    const commentLen = view.getUint16(ptr + 32, true);
    const localOffset = view.getUint32(ptr + 42, true);
    const rawName = decoder.decode(data.subarray(ptr + 46, ptr + 46 + nameLen));
    ptr += 46 + nameLen + extraLen + commentLen;

    const cleanName = rawName.replace(/\\/g, "/");
    if (cleanName.endsWith("/") || cleanName.startsWith("__MACOSX/")) continue;
    if (cleanName.split("/").some(seg => seg === "..") || cleanName.startsWith("/")) {
      throw new Error(`ZIP 含非法路径：${cleanName}`);
    }
    if (uncompSize > 24 * 1024 * 1024) throw new Error(`ZIP 单文件过大：${cleanName}`);
    totalUncompressed += uncompSize;
    if (totalUncompressed > 64 * 1024 * 1024) throw new Error("ZIP 解压后总体积超过 64 MB 安全上限");

    if (localOffset + 30 > data.length || view.getUint32(localOffset, true) !== 0x04034b50) {
      throw new Error("ZIP 本地文件头损坏");
    }
    const localNameLen = view.getUint16(localOffset + 26, true);
    const localExtraLen = view.getUint16(localOffset + 28, true);
    const dataStart = localOffset + 30 + localNameLen + localExtraLen;
    if (dataStart + compSize > data.length) throw new Error("ZIP 条目数据越界");
    const comp = data.subarray(dataStart, dataStart + compSize);
    let bytes: Uint8Array;
    if (method === 0) bytes = new Uint8Array(comp);
    else if (method === 8) bytes = await inflateRaw(comp);
    else throw new Error(`ZIP 不支持的压缩方式 ${method}`);
    if (bytes.length !== uncompSize) throw new Error(`ZIP 文件大小校验失败：${cleanName}`);
    if (crc32(bytes) !== crc) throw new Error(`ZIP CRC32 校验失败：${cleanName}`);
    out.push({ name: cleanName, bytes });
  }
  return out;
}

function imageMime(path: string): string | undefined {
  const ext = path.toLowerCase().split(".").pop();
  switch (ext) {
    case "png": return "image/png";
    case "jpg": case "jpeg": return "image/jpeg";
    case "webp": return "image/webp";
    case "gif": return "image/gif";
    case "avif": return "image/avif";
    default: return undefined;
  }
}

/** 解析 .charx 二进制内容：定位 card.json 并收集内嵌图片资产。 */
export async function extractCharxPackage(data: Uint8Array): Promise<CharxPackage> {
  const entries = await readZipEntries(data);
  const cardEntry = entries.find(e => e.name === "card.json")
    ?? [...entries].filter(e => e.name.endsWith("/card.json")).sort((a, b) => a.name.length - b.name.length)[0];
  if (!cardEntry) throw new Error("这不是有效的 .charx 卡包（压缩包内缺少 card.json）");
  let parsed: unknown;
  try {
    parsed = JSON.parse(new TextDecoder("utf-8").decode(cardEntry.bytes));
  } catch {
    throw new Error(".charx 内 card.json 不是合法 JSON");
  }
  if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) throw new Error("card.json 根节点必须是对象");
  const root = parsed as Record<string, unknown>;
  const inner = (root.data && typeof root.data === "object" ? root.data : root) as Record<string, unknown>;
  if (typeof inner.name !== "string" || !inner.name.trim()) throw new Error("card.json 缺少角色名称 name");

  const prefixDir = cardEntry.name === "card.json" ? "" : cardEntry.name.slice(0, -"card.json".length);
  const assets: CharxAsset[] = [];
  for (const e of entries) {
    if (e === cardEntry) continue;
    const mime = imageMime(e.name);
    if (!mime) continue;
    const rel = prefixDir && e.name.startsWith(prefixDir) ? e.name.slice(prefixDir.length) : e.name;
    const shortName = rel.split("/").pop() || rel;
    assets.push({ path: rel, name: shortName, mime, bytes: e.bytes });
  }
  return { cardJson: root, assets };
}
