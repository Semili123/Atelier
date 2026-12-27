/** 统一生成/请求错误合同：分类、脱敏、白名单详情与重试策略。 */

export type GenerationFailureCategory =
  | "content-filter"
  | "context-overflow"
  | "output-limit"
  | "reasoning-only"
  | "empty-response"
  | "timeout"
  | "network"
  | "auth"
  | "rate-limit"
  | "provider"
  | "preset";

export interface GenerationFailureDetails {
  httpStatus?: number;
  providerCode?: string;
  finishReason?: string;
  blockReason?: string;
}

export interface GenerationFailure {
  code: string;
  category: GenerationFailureCategory;
  message: string;
  retryable: boolean;
  /** 上游可能已扣费（流式已产出部分内容或超时中断）时为 true，禁止无提示自动重发。 */
  mayHaveCharged?: boolean;
  details: GenerationFailureDetails;
  /** 上下文超限时建议压缩而非直接重试。 */
  suggestCompaction?: boolean;
}

const SECRET_PATTERNS = [
  /sk-[A-Za-z0-9_-]{6,}/g,
  /Bearer\s+[A-Za-z0-9._~+/=-]{8,}/gi,
  /(?:api[_-]?key|authorization|token)\s*[=:]\s*["']?[^\s"'&,;]+/gi,
];

/** 脱敏并截断错误文本，绝不外泄 API Key 或大段响应体。 */
export function redactErrorText(input: unknown, maxLength = 300): string {
  let text = typeof input === "string" ? input : input instanceof Error ? input.message : String(input ?? "");
  text = text.replace(/https?:\/\/[^\s"'<>]+/gi, url => {
    try {
      const parsed = new URL(url);
      return `${parsed.origin}${parsed.pathname}`;
    } catch { return "[url]"; }
  });
  for (const pattern of SECRET_PATTERNS) text = text.replace(pattern, "[REDACTED]");
  return text.length > maxLength ? `${text.slice(0, maxLength)}…` : text;
}

function safeDetail(value: unknown, max = 60): string | undefined {
  if (typeof value !== "string" && typeof value !== "number") return undefined;
  const text = String(value).replace(/[^\w.:-]/g, "").slice(0, max);
  return text || undefined;
}

export function classifyGenerationError(raw: unknown, options: {
  httpStatus?: number;
  finishReason?: string;
  partialText?: string;
} = {}): GenerationFailure {
  const httpStatus = options.httpStatus;
  const lower = String(raw instanceof Error ? raw.message : typeof raw === "string" ? raw : JSON.stringify(raw ?? "")).toLowerCase();
  const details: GenerationFailureDetails = {
    httpStatus: typeof httpStatus === "number" ? httpStatus : undefined,
    finishReason: safeDetail(options.finishReason),
  };
  const partial = Boolean(options.partialText?.trim());
  const base = (category: GenerationFailureCategory, code: string, message: string, retryable: boolean, extra: Partial<GenerationFailure> = {}): GenerationFailure => ({
    code, category, message, retryable, details, ...extra,
  });

  if (httpStatus === 401 || httpStatus === 403 || /invalid api key|unauthoriz|forbidden|authentication/.test(lower)) {
    return base("auth", "AUTH_FAILED", "API Key 无效或无权限访问该模型。", false);
  }
  if (/context.{0,20}(?:exceed|too long|overflow|window)|maximum context|max_context_tokens|prompt is too long|token limit.*context/.test(lower)) {
    return base("context-overflow", "CONTEXT_OVERFLOW", "上下文超出模型窗口，请压缩历史或切换更大窗口的模型。", false, { suggestCompaction: true });
  }
  if (options.finishReason === "content_filter" || /content[_ -]?filter|safety|moderation|blocked.*policy|sensitive content/.test(lower)) {
    return base("content-filter", "CONTENT_FILTERED", "内容被上游安全策略拦截，可尝试改写输入或更换模型。", false, { mayHaveCharged: partial || undefined });
  }
  if (options.finishReason === "length" || options.finishReason === "max_tokens" || /max_tokens|output token|output length/.test(lower)) {
    return base("output-limit", "OUTPUT_LIMIT", "输出达到最大长度上限，可在设置中调大回复长度或续写。", true, { mayHaveCharged: partial || undefined });
  }
  if (options.finishReason === "reasoning_only") {
    return base("reasoning-only", "REASONING_ONLY", "模型只输出了思考过程而没有正文，请检查思考预算或换用模型。", true);
  }
  if (/empty.{0,12}(?:response|reply|choice)|no content|返回为空/.test(lower)) {
    return base("empty-response", "EMPTY_RESPONSE", "模型未返回正文，可重试或调整提示词。", true);
  }
  if (httpStatus === 408 || httpStatus === 504 || /timeout|timed out|etimedout/.test(lower)) {
    return base("timeout", "REQUEST_TIMEOUT", "请求超时。", true, { mayHaveCharged: partial || undefined });
  }
  if (httpStatus === 429 || /rate limit|too many requests|ratelimit/.test(lower)) {
    return base("rate-limit", "RATE_LIMITED", "触发上游限流，请稍后再试或切换模型。", true, { mayHaveCharged: partial || undefined });
  }
  if (/fetch failed|econnreset|enotfound|eai_again|socket hang up|network|connection|dns|网络/.test(lower)) {
    return base("network", "NETWORK_ERROR", "网络连接失败，请检查网络与平台地址。", true, { mayHaveCharged: partial || undefined });
  }
  if (httpStatus !== undefined && httpStatus >= 500) {
    return base("provider", "UPSTREAM_5XX", `上游服务异常（HTTP ${httpStatus}），可稍后重试。`, true, { mayHaveCharged: partial || undefined });
  }
  if (httpStatus !== undefined && httpStatus >= 400) {
    return base("preset", "BAD_REQUEST", redactErrorText(raw) || "请求参数被上游拒绝，请检查预设与采样参数。", false);
  }
  return base("provider", "GENERATION_FAILED", redactErrorText(raw) || "生成失败，请稍后重试。", !partial, { mayHaveCharged: partial || undefined });
}

/** 自动重试护栏：不可重试、上下文溢出或已有部分正文/可能扣费时不自动重发。 */
export function shouldAutoRetry(failure: GenerationFailure, retriesSoFar: number, maxRetries = 1): boolean {
  if (!failure.retryable || retriesSoFar >= maxRetries) return false;
  if (failure.category === "context-overflow" || failure.category === "content-filter" || failure.category === "auth") return false;
  if (failure.mayHaveCharged) return false;
  return true;
}
