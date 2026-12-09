import { Router } from "express";
import type { ConfigUpdate, ServerConfig } from "../types.js";

/** Reads and updates the live settings every Brain reads on each reply. */
export function createConfigRouter(config: ServerConfig): Router {
  const router = Router();

  router.get("/", (_req, res) => {
    res.json({ ...config });
  });

  router.post("/", (req, res) => {
    const body = req.body as ConfigUpdate;

    const updates: Partial<ServerConfig> = {};
    if (body.system_prompt !== undefined) updates.systemPrompt = body.system_prompt;
    if (body.model !== undefined) updates.model = body.model;
    if (body.max_tokens !== undefined) updates.maxTokens = body.max_tokens;

    Object.assign(config, updates);
    res.json({ updated: Object.keys(updates), config: { ...config } });
  });

  return router;
}
