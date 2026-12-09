import { Router } from "express";
import { BrainUnavailableError, type Brain } from "../brain.js";
import type { ConversationStore } from "../conversation.js";
import type { RequestQueue } from "../middleware.js";
import type { ChatRequest, ChatResponse } from "../types.js";

export function createChatRouter(
  brains: { readonly current: Brain },
  conversations: ConversationStore,
  requestQueue?: RequestQueue
): Router {
  const router = Router();

  router.post("/", async (req, res) => {
    try {
      const body = req.body as ChatRequest;

      if (!body.text && (!body.images || body.images.length === 0)) {
        res.status(400).json({ error: "Must provide text or images" });
        return;
      }

      const { id, turns } = conversations.getOrCreate(body.conversation_id);
      // A Frame already sent in this conversation is not sent again.
      const frames = conversations.newFrames(id, body.images);
      const text = body.text || (frames.length ? "" : "(no new Frame)");

      const brain = brains.current;
      // Queue the API call to prevent concurrent races
      const replyFn = () => brain.reply({ text, frames, conversationId: id }, turns);

      const reply = requestQueue ? await requestQueue.enqueue(replyFn) : await replyFn();

      conversations.append(
        id,
        { role: "user", text, frames },
        { role: "assistant", text: reply.text }
      );
      conversations.markFramesSent(id, frames);

      const response: ChatResponse = {
        text: reply.text,
        tool_calls: reply.toolCalls,
        conversation_id: id,
        brain: brain.name,
        ...(reply.framesSkipped ? { frames_skipped: reply.framesSkipped } : {}),
      };

      res.json(response);
    } catch (err) {
      if (err instanceof BrainUnavailableError) {
        // The app falls back to its next Brain (ticket #30) instead of going silent.
        console.error("[Chat] Brain unavailable:", err.message);
        res.status(502).json({ error: err.message, brain: err.brain, fallback: true });
        return;
      }
      console.error("[Chat] Error:", err);
      const message = err instanceof Error ? err.message : "Internal error";
      res.status(500).json({ error: message });
    }
  });

  return router;
}
