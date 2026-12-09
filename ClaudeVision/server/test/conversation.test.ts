// Gateway mode, no resend (ticket #6): an unchanged Frame is not sent again.
// Run with `bun test` from ClaudeVision/server.
import { expect, test } from "bun:test";
import { ConversationStore } from "../src/conversation.js";

test("a Frame already sent in a conversation is not sent again", () => {
  const store = new ConversationStore();
  try {
    const { id } = store.getOrCreate();
    expect(store.newFrames(id, ["AAAA", "AAAA"])).toEqual(["AAAA"]);
    // Not sent until Claude answered: a failed call is retried with the Frame.
    expect(store.newFrames(id, ["AAAA"])).toEqual(["AAAA"]);
    store.markFramesSent(id, ["AAAA"]);
    expect(store.newFrames(id, ["AAAA"])).toEqual([]);
    expect(store.newFrames(id, ["AAAA", "BBBB"])).toEqual(["BBBB"]);
    expect(store.newFrames(id, undefined)).toEqual([]);

    // Another conversation has not seen it.
    const other = store.getOrCreate();
    expect(store.newFrames(other.id, ["AAAA"])).toEqual(["AAAA"]);
    store.markFramesSent(other.id, ["AAAA"]);
  } finally {
    store.destroy();
  }
});
