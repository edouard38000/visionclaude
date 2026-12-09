// Gateway mode, no resend (ticket #6): an unchanged Frame is not sent again.
// Run: npx tsx --test test/conversation.test.ts
import assert from "node:assert/strict";
import { test } from "node:test";
import { ConversationStore } from "../src/conversation.js";

test("a Frame already sent in a conversation is not sent again", () => {
  const store = new ConversationStore();
  try {
    const { id } = store.getOrCreate();
    assert.deepEqual(store.newFrames(id, ["AAAA", "AAAA"]), ["AAAA"]);
    // Not sent until Claude answered: a failed call is retried with the Frame.
    assert.deepEqual(store.newFrames(id, ["AAAA"]), ["AAAA"]);
    store.markFramesSent(id, ["AAAA"]);
    assert.deepEqual(store.newFrames(id, ["AAAA"]), []);
    assert.deepEqual(store.newFrames(id, ["AAAA", "BBBB"]), ["BBBB"]);
    assert.deepEqual(store.newFrames(id, undefined), []);

    // Another conversation has not seen it.
    const other = store.getOrCreate();
    assert.deepEqual(store.newFrames(other.id, ["AAAA"]), ["AAAA"]);
    store.markFramesSent(other.id, ["AAAA"]);
  } finally {
    store.destroy();
  }
});
