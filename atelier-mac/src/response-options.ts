export interface ParsedResponse {
  text: string;
  options: string[];
}

/** Parse the optional choice block without interpreting model output as HTML. */
export function parseResponseOptions(source: string, streaming = false): ParsedResponse {
  const options: string[] = [];
  let text = "";
  // Preserve fenced examples that happen to contain option tags.
  const segments = source.split(/(```[\s\S]*?```|`[^`\n]*`)/g);
  for (const rawSegment of segments) {
    if (rawSegment.startsWith("`")) { text += rawSegment; continue; }
    const segment = rawSegment.replace(/&lt;(\/?options?)\s*&gt;/ig, "<$1>");
    const open = /<options\s*>/ig;
    let cursor = 0;
    let match: RegExpExecArray | null;
    while ((match = open.exec(segment))) {
      text += segment.slice(cursor, match.index);
      const start = open.lastIndex;
      const close = /<\/options\s*>/ig;
      close.lastIndex = start;
      const end = close.exec(segment);
      const block = segment.slice(start, end?.index ?? segment.length);
      if (end || !streaming) {
        const tagged = [...block.matchAll(/<option\s*>([\s\S]*?)<\/option\s*>/ig)].map((m) => m[1]);
        const parts = tagged.length ? tagged : block.split(/[|｜\n]+/);
        for (const part of parts) {
          const value = part.replace(/<\/?option\s*>/ig, "")
            .replace(/^\s*(?:[-*•]|\d+[.、)])\s*/, "").trim();
          if (value && !options.includes(value)) options.push(value);
        }
      }
      cursor = end ? close.lastIndex : segment.length;
      open.lastIndex = cursor;
      if (!end) break;
    }
    let tail = segment.slice(cursor);
    if (streaming) {
      // A partial opening tag can arrive in a separate stream chunk.
      const partial = tail.match(/<(?:o(?:p(?:t(?:i(?:o(?:n(?:s\s*)?)?)?)?)?)?)?$/i);
      if (partial?.index !== undefined) tail = tail.slice(0, partial.index);
    }
    tail = tail.replace(/<\/options\s*>/ig, "");
    if (!streaming) tail = tail.replace(/<(?:op|opt|opti|optio|option|options)\s*$/i, "");
    text += tail;
  }
  return { text: text.trim(), options };
}
