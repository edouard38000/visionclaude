import { Router } from "express";
import type { BrainSet } from "../brain.js";
import type { ConfigUpdate, ServerConfig } from "../types.js";

/**
 * Reads and updates the live settings every Brain reads on each reply, and which
 * Brain answers: `brain` is the active one, `brains` the ones the app may pick.
 */
export function createConfigRouter(config: ServerConfig, brains: BrainSet): Router {
  const router = Router();
  const view = () => ({ ...config, brain: brains.current.name, brains: brains.list() });

  router.get("/", (_req, res) => {
    res.json(view());
  });

  router.post("/", (req, res) => {
    const body = req.body as ConfigUpdate;

    const updated: string[] = [];
    if (body.brain !== undefined) {
      try {
        brains.use(body.brain);
      } catch (err) {
        res.status(400).json({ error: err instanceof Error ? err.message : String(err) });
        return;
      }
      updated.push("brain");
    }
    const updates: Partial<ServerConfig> = {};
    if (body.system_prompt !== undefined) updates.systemPrompt = body.system_prompt;
    if (body.model !== undefined) updates.model = body.model;
    if (body.max_tokens !== undefined) updates.maxTokens = body.max_tokens;

    Object.assign(config, updates);
    res.json({ updated: [...updated, ...Object.keys(updates)], config: view() });
  });

  return router;
}
