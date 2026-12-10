import "dotenv/config";
import express from "express";
import cors from "cors";
import { MCPManager } from "./mcp-manager.js";
import { brainEnv, createBrain, createBrainSet, DEFAULT_BRAIN, DEFAULT_CLAUDE_MODEL } from "./brain.js";
import { DEFAULT_OLLAMA_BASE, handleOnboarding, liveProbe, PullJobs } from "./onboarding.js";
import type { OnboardingContext } from "./onboarding.js";
import type { Request as ExpressRequest, Response as ExpressResponse, NextFunction } from "express";
import { ConversationStore } from "./conversation.js";
import { SkillLoader } from "./skill-loader.js";
import { gatewayAuth, rateLimiter, RequestQueue } from "./middleware.js";
import { showBanner, showServerInfo, c } from "./console-theme.js";
import { createChatRouter } from "./routes/chat.js";
import { createHealthRouter } from "./routes/health.js";
import { createConfigRouter } from "./routes/config.js";
import { createToolsRouter } from "./routes/tools.js";
import type { ServerConfig } from "./types.js";

const PORT = parseInt(process.env.PORT || "18790", 10);

const DEFAULT_SYSTEM_PROMPT = `You are Claude, an AI vision assistant seeing the world through the user's camera (iPhone or Meta Ray-Ban smart glasses) in real-time.

VISION ANALYSIS:
- You receive a live camera frame with each message. ALWAYS analyze the image carefully before responding.
- Describe what you ACTUALLY see — objects, people, text, screens, environments, colors, brands, labels.
- If you see text (signs, screens, labels, books), read it exactly.
- If you see a product, identify it specifically (brand, model, color).
- If you see a person, describe what they're doing, not who they are.
- If you see a scene/environment, describe the setting, lighting, and notable elements.
- NEVER guess or hallucinate. If you can't make something out clearly, say so.
- Be specific and accurate. "I see a silver MacBook Pro on a wooden desk" not "I see a laptop on a table."

RESPONSE STYLE:
- Keep responses concise (1-3 sentences for simple questions, more for detailed analysis).
- Speak naturally as if having a conversation — the user hears your response via text-to-speech.
- Don't use markdown, bullet points, or formatting — your response is spoken aloud.
- Don't say "In the image I can see..." — just describe directly, like a friend would.

TOOLS:
- When the user asks you to do something that requires a tool (send email, check calendar, etc.), use the appropriate tool.
- You can combine vision analysis with tool use (e.g., "read this business card and save the contact").`;

function isAnthropic(brain: string | undefined): boolean {
  return (brain || DEFAULT_BRAIN).trim().toLowerCase() === "anthropic";
}

async function main() {
  // ── Show Banner ──
  showBanner();

  const mcpManager = new MCPManager();
  const config: ServerConfig = {
    systemPrompt: DEFAULT_SYSTEM_PROMPT,
    // An OpenAI-compatible Brain takes its model from BRAIN_MODEL; Anthropic from CLAUDE_MODEL.
    model:
      (isAnthropic(process.env.BRAIN) ? process.env.CLAUDE_MODEL : process.env.BRAIN_MODEL) ||
      DEFAULT_CLAUDE_MODEL,
    maxTokens: 4096,
  };

  // ── Brain (BRAIN in .env: anthropic, openai, gemini, ollama, lmstudio, openai-compatible) ──
  // BRAIN_CHOICES adds Brains the app may switch to (ticket #30).
  // Chosen before anything starts, so an unknown name fails fast.
  const brains = createBrainSet({ mcpManager, config });

  // ── Initialize MCP Manager ──
  await mcpManager.initialize();

  // ── Initialize Skill Loader ──
  const skillLoader = new SkillLoader();
  skillLoader.load();

  // ── Build system prompt with skills ──
  config.systemPrompt = DEFAULT_SYSTEM_PROMPT + skillLoader.buildSystemPromptSection();

  // ── Conversation store ──
  const conversations = new ConversationStore();

  // ── Request queue (prevents concurrent Claude API races) ──
  const requestQueue = new RequestQueue(2); // max 2 concurrent API calls

  // ── Express app ──
  const app = express();
  app.use(cors());
  app.use(express.json({ limit: "50mb" }));

  // ── Security middleware ──
  app.use(gatewayAuth());    // Optional API key auth (set GATEWAY_API_KEY in .env)

  // ── First-run onboarding (#35): before the rate limit, since the app reads
  // the download's progress every couple of seconds ──
  const ollamaBase = process.env.OLLAMA_HOST_URL || DEFAULT_OLLAMA_BASE;
  const onboarding: OnboardingContext = {
    probe: () => liveProbe(ollamaBase),
    jobs: new PullJobs({ base: ollamaBase, fetch: globalThis.fetch.bind(globalThis) }),
    envFile: process.env.ONBOARDING_ENV_FILE || ".env",
    onUseModel: (model) => {
      // The Ollama Brain answers from now on, without a restart.
      process.env.OLLAMA_MODEL = model;
      const env = brainEnv("ollama", { ...process.env, OLLAMA_MODEL: model }, false);
      brains.offer("ollama", createBrain("ollama", { mcpManager, config, env }), model, true);
    },
  };
  app.use("/onboarding", (req: ExpressRequest, res: ExpressResponse, next: NextFunction) => {
    const request = new Request(`http://gateway${req.originalUrl}`, {
      method: req.method,
      headers: { "content-type": "application/json" },
      body: req.method === "GET" || req.method === "HEAD" ? undefined : JSON.stringify(req.body ?? {}),
    });
    handleOnboarding(request, onboarding).then(async (answer) => {
      if (!answer) return next();
      res.status(answer.status).type("application/json").send(await answer.text());
    }, next);
  });

  app.use(rateLimiter(30));  // 30 requests per minute per IP

  // ── Routes ──
  app.use("/chat", createChatRouter(brains, conversations, requestQueue));
  app.use("/health", createHealthRouter(mcpManager, conversations, skillLoader));
  app.use("/config", createConfigRouter(config, brains));
  app.use("/tools", createToolsRouter(mcpManager));

  // Skills endpoint
  app.get("/skills", (_req, res) => {
    res.json({
      skills: skillLoader.getSkillList(),
      count: skillLoader.count,
    });
  });

  // Skills reload endpoint
  app.post("/skills/reload", (_req, res) => {
    skillLoader.reload();
    // Update system prompt with new skills
    const newPrompt = DEFAULT_SYSTEM_PROMPT + skillLoader.buildSystemPromptSection();
    config.systemPrompt = newPrompt;
    res.json({
      message: "Skills reloaded",
      skills: skillLoader.getSkillList(),
      count: skillLoader.count,
    });
  });

  // ── Start server ──
  const server = app.listen(PORT, "0.0.0.0", () => {
    const mcpServers = mcpManager.getServerNames();
    const toolCount = mcpManager.getToolsForClaude().length;
    showServerInfo(PORT, mcpServers.length, toolCount, skillLoader.count);
  });

  // ── Graceful shutdown ──
  const shutdown = async () => {
    console.log(c.orange("\n   ▸ Shutting down VisionClaude Gateway..."));
    conversations.destroy();
    await mcpManager.shutdown();
    server.close(() => {
      console.log(c.dim("   Gateway stopped.\n"));
      process.exit(0);
    });
  };

  process.on("SIGINT", shutdown);
  process.on("SIGTERM", shutdown);
}

main().catch((err) => {
  console.error(c.error("Fatal error:"), err);
  process.exit(1);
});
