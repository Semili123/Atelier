import type { ChatSession } from "@core/types.ts";

export interface ChatNode { session: ChatSession; children: ChatNode[] }

/** Preserve every session, including branches whose parents were deleted. */
export function buildChatTree(sessions: ChatSession[]): ChatNode[] {
  const nodes = new Map(sessions.map(s => [s.id, { session: s, children: [] } as ChatNode]));
  const roots: ChatNode[] = [];
  for (const node of nodes.values()) {
    const parentId = node.session.branchFrom?.sessionId;
    const parent = parentId ? nodes.get(parentId) : undefined;
    let cursor = parent;
    const seen = new Set([node.session.id]);
    let cycle = false;
    while (cursor) {
      if (seen.has(cursor.session.id)) { cycle = true; break; }
      seen.add(cursor.session.id);
      const next = cursor.session.branchFrom?.sessionId;
      cursor = next ? nodes.get(next) : undefined;
    }
    if (parent && !cycle) parent.children.push(node);
    else roots.push(node);
  }
  return roots;
}
