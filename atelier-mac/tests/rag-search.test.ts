import assert from "node:assert/strict";
import test from "node:test";
import { retrieveRag, ragContext } from "../../atelier-core/src/rag-search.ts";
import type { ChatMessage, RagDocument } from "../../atelier-core/src/types.ts";

const messages: ChatMessage[] = [
  { id: "m1", role: "user", content: "林青答应明天去中央车站。", createdAt: "" },
  { id: "m2", role: "assistant", content: "天气很安静。", createdAt: "" },
  { id: "m3", role: "user", content: "我们现在讨论车站的见面安排。", createdAt: "" },
];
const documents: RagDocument[] = [{
  id: "d1", title: "角色设定", content: "林青把银色钥匙藏在中央车站的旧书店。", source: "local.md",
  tags: ["设定"], enabled: true, createdAt: "", updatedAt: "",
}];

test("RAG mixes local documents and conversation hits with source metadata", () => {
  const hits = retrieveRag(messages, documents, "车站见面", 4);
  assert.deepEqual(hits.map(h => h.sourceId).sort(), ["d1", "m1", "m3"]);
  assert.ok(hits.some(hit => hit.sourceType === "document" && hit.source === "local.md"));
  assert.ok(hits.some(hit => hit.sourceType === "message" && hit.message?.id === "m3"));
});

test("RAG respects disabled and character-scoped documents", () => {
  const scoped = [{ ...documents[0], characterId: "other" }, { ...documents[0], id: "d2", enabled: false }];
  const hits = retrieveRag([], scoped, "车站", 4, "current");
  assert.equal(hits.length, 0);
});


test("unrelated content, duplicates and replaced replies stay out of retrieval", () => {
  assert.deepEqual(retrieveRag(messages, documents, "海底隧道"), []);
  assert.equal(retrieveRag([], [...documents, { ...documents[0], id: "dup" }], "车站").length, 1);
  const input = [messages[0], { ...messages[1], contextContent: "旧上下文" }, messages[2],
    { ...messages[0], id: "temp", excludeFromContext: true }, { ...messages[1], id: "old" }];
  const result = ragContext(input, "old");
  assert.equal(result.query, messages[2].content);
  assert.equal(result.history[1].content, "旧上下文");
  assert.equal(ragContext(input, "old", "temp").query, messages[0].content);
  assert.equal(ragContext([messages[1]]).query, "");
});

import { retrieveMemory, splitChunks } from "../../atelier-core/src/memory-search.ts";
test("memory requires a match and chunks preserve paragraphs and emoji", () => {
  assert.deepEqual(retrieveMemory(messages, "查无此事"), []);
  const long = "林".repeat(699) + "😀" + "青".repeat(1200);
  const chunks = splitChunks(long);
  assert.ok(chunks.every(c => c.length <= 700 && !c.endsWith("\ud83d")));
  assert.equal(chunks.join(""), long);
  assert.deepEqual(splitChunks("第一行\n第二行"), ["第一行\n第二行"]);
});
