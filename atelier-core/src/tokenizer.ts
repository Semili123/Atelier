import { Tiktoken } from "js-tiktoken/lite";
import cl100kRanks from "js-tiktoken/ranks/cl100k_base";
import o200kRanks from "js-tiktoken/ranks/o200k_base";

export type TokenizerEncoding = "cl100k_base" | "o200k_base";

const rankCache = new Map<TokenizerEncoding, Tiktoken>();
const countCache = new Map<TokenizerEncoding, Map<string, number>>();
let selectedEncoding: TokenizerEncoding | undefined;
export function selectTokenizer(model: string, encoding?: TokenizerEncoding): TokenizerEncoding {
  if (encoding) return encoding;
  if (selectedEncoding) return selectedEncoding;
  const name = model.toLowerCase();
  if (/(?:claude|deepseek|qwen|llama|mistral|gemma|kobold|ollama)/.test(name)) return "cl100k_base";
  return /(?:^|[\/_-])(?:o[134]|gpt-4o|gpt-4\.1|gpt-5|chatgpt-4o)/.test(name) ? "o200k_base" : "cl100k_base";
}

/** Local, offline BPE tokenization; no prompt text is sent to a counting service. */
export function countTokens(text: string, model = "", override?: TokenizerEncoding): number {
  if (!text) return 0;
  const encoding = selectTokenizer(model, override);
  const cache = countCache.get(encoding) ?? new Map<string, number>();
  countCache.set(encoding, cache);
  const cached = cache.get(text);
  if (cached !== undefined) return cached;
  let tokenizer = rankCache.get(encoding);
  if (!tokenizer) {
    tokenizer = new Tiktoken(encoding === "o200k_base" ? o200kRanks : cl100kRanks);
    rankCache.set(encoding, tokenizer);
  }
  const count = tokenizer.encode(text).length;
  if (cache.size >= 2000) cache.clear();
  cache.set(text, count);
  return count;
}

export function tokenizerLabel(model = "", override?: TokenizerEncoding): string {
  const known = /^(?:.*\/)?(?:gpt-4o|gpt-4\.1|gpt-5|chatgpt-4o|o[134]|gpt-4|gpt-3\.5)(?:$|[-.])/i.test(model);
  return `${selectTokenizer(model, override)} · ${known && !selectedEncoding && !override ? "本地 BPE 估算" : "近似估算"}`;
}

/** Explicit encoding selection for custom providers that use a known BPE. */
export function setTokenizer(encoding: TokenizerEncoding | undefined): void {
  selectedEncoding = encoding;
}

function tokenizerFor(model: string, override?: TokenizerEncoding): { encoding: TokenizerEncoding; tokenizer: Tiktoken } {
  const encoding = selectTokenizer(model, override);
  let tokenizer = rankCache.get(encoding);
  if (!tokenizer) {
    tokenizer = new Tiktoken(encoding === "o200k_base" ? o200kRanks : cl100kRanks);
    rankCache.set(encoding, tokenizer);
  }
  return { encoding, tokenizer };
}

/** Decode only candidate token prefixes, never every prefix of a long text. */
export function truncateTokens(text: string, limit: number, model = "", override?: TokenizerEncoding): string {
  if (limit <= 0 || !text) return "";
  const { tokenizer } = tokenizerFor(model, override);
  const tokens = tokenizer.encode(text);
  if (tokens.length <= limit) return text;
  const clippedTokens = tokens.slice(0, limit);
  let output = tokenizer.decode(clippedTokens);
  // A byte-prefix can split a multi-byte character. Drop the incomplete suffix,
  // but never remove any other part of the text.
  while (output.endsWith("\uFFFD") && clippedTokens.length) {
    clippedTokens.pop();
    output = tokenizer.decode(clippedTokens);
  }
  return output.trimEnd();
}
