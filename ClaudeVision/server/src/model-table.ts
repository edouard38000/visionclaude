// The one table of local vision models (spec #25): which Ollama model suits a
// computer, from its memory. The setup scripts (#29, through ollama-setup.ts
// `pick`) and the app's onboarding (#35, through /onboarding/specs) both read
// it here, so they always agree. No imports: the channel server loads it too.
//
// Model names from ollama.com/library/gemma4/tags, checked 2026-12-09 (Gemma 4
// is the model docs.ollama.com/capabilities/vision uses). Download sizes checked
// 2026-12-10: what `ollama pull` fetches, the sum of the tag's layers in the
// registry manifest (registry.ollama.ai/v2/library/gemma4/manifests/<tag>).
// Ollama on Apple Silicon pulls the MLX build instead (gemma4:e4b took 9.5 GB
// on a Mac with Ollama 0.40, the size of the e4b-nvfp4 tag), so a Mac has its
// own sizes: the -nvfp4 tags'.
// PLACEHOLDER: the default comes from the test script (#12) once it has run on
// Edouard's Mac and a Windows PC; until then these tiers and speeds are a
// reasoned guess.

export interface ModelTier {
  model: string;
  /** Smallest memory (GB) this tier is picked for. */
  minGb: number;
  /** Download size, for the README and the setup prompt. */
  download: string;
  /** Download size in bytes, for the free-disk check (rounded up). */
  downloadBytes: number;
  /** Expected speed, in plain words. */
  speed: string;
}

const GB = 1024 ** 3;

/** Below this much RAM (and no usable card) no vision model answers usefully. */
export const MIN_RAM_GB_FOR_ANY_MODEL = 8;

// Shown in decimal GB, as Ollama and ollama.com show them; bytes rounded up to whole GiB.
const E2B = { model: "gemma4:e2b", download: "~4.6 GB", downloadBytes: 5 * GB, speed: "quick, simple answers" };
const E4B = { model: "gemma4:e4b", download: "~6.6 GB", downloadBytes: 7 * GB, speed: "a few seconds per answer" };
const B26 = { model: "gemma4:26b", download: "~19 GB", downloadBytes: 18 * GB, speed: "slower, the most detailed answers" };

/** The MLX build Ollama pulls on Apple Silicon: 7.48, 9.46 and 16.15 GB. */
const APPLE_SILICON_SIZE: Record<string, Pick<ModelTier, "download" | "downloadBytes">> = {
  [E2B.model]: { download: "~7.5 GB", downloadBytes: 7 * GB },
  [E4B.model]: { download: "~9.5 GB", downloadBytes: 9 * GB },
  [B26.model]: { download: "~16 GB", downloadBytes: 16 * GB },
};

/** Tiers by RAM, for a Mac (unified memory) or a computer without a usable GPU. */
export const RAM_TIERS: ModelTier[] = [
  { ...E2B, minGb: MIN_RAM_GB_FOR_ANY_MODEL },
  { ...E4B, minGb: 16 },
  { ...B26, minGb: 32 },
];

/** Tiers by graphics card memory (Windows or Linux with an NVIDIA or AMD card). */
export const VRAM_TIERS: ModelTier[] = [
  { ...E2B, minGb: 0 },
  { ...E4B, minGb: 10 },
  { ...B26, minGb: 20 },
];

/** A graphics card with less than this is ignored: the model runs on the CPU. */
export const MIN_USEFUL_VRAM_GB = 6;
/** Without a GPU (not Apple Silicon, no usable card), bigger models answer too slowly. */
const CPU_ONLY_MAX = E4B.model;

/** Every model the table can pick. */
export const TABLE_MODELS: ModelTier[] = [...RAM_TIERS];

export interface Machine {
  platform: string;
  arch: string;
}

export interface Hardware extends Machine {
  ramGb: number;
  /** Dedicated graphics memory, when a card was found. */
  vramGb?: number;
}

export interface ModelChoice {
  /** Null when the computer is too small for any model of the table. */
  model: string | null;
  why: string;
  /** The tier picked; absent when `model` is null. */
  tier?: ModelTier;
}

function tierFor(tiers: ModelTier[], gb: number): ModelTier | undefined {
  return [...tiers].reverse().find((t) => gb >= t.minGb);
}

function gb(n: number): string {
  return `${Math.round(n)} GB`;
}

function isAppleSilicon(m: Machine): boolean {
  return m.platform === "darwin" && m.arch === "arm64";
}

/** `tier` with the download size `ollama pull` has on `machine`. */
function sizedFor(tier: ModelTier, machine: Machine): ModelTier {
  const mlx = isAppleSilicon(machine) ? APPLE_SILICON_SIZE[tier.model] : undefined;
  return mlx ? { ...tier, ...mlx } : tier;
}

/** The vision model that suits `hw`, or none when it is too small for any. */
export function pickModel(hw: Hardware): ModelChoice {
  const appleSilicon = isAppleSilicon(hw);
  if (!appleSilicon && hw.vramGb !== undefined && hw.vramGb >= MIN_USEFUL_VRAM_GB) {
    const tier = tierFor(VRAM_TIERS, hw.vramGb)!;
    return { model: tier.model, why: `${gb(hw.vramGb)} graphics memory`, tier };
  }
  let tier = tierFor(RAM_TIERS, hw.ramGb);
  if (!tier) {
    return {
      model: null,
      why: `${gb(hw.ramGb)} RAM: a local vision model needs at least ${MIN_RAM_GB_FOR_ANY_MODEL} GB`,
    };
  }
  if (appleSilicon) {
    return { model: tier.model, why: `${gb(hw.ramGb)} unified memory (Apple Silicon)`, tier: sizedFor(tier, hw) };
  }
  const capIndex = RAM_TIERS.findIndex((t) => t.model === CPU_ONLY_MAX);
  if (RAM_TIERS.indexOf(tier) > capIndex) tier = RAM_TIERS[capIndex];
  return { model: tier.model, why: `${gb(hw.ramGb)} RAM, no usable GPU (runs on the CPU)`, tier };
}

/**
 * The table's tier for `model`, when it is one of the table's models. Given the
 * machine, its download size is the one `ollama pull` has there.
 */
export function tierOf(model: string, machine?: Machine): ModelTier | undefined {
  const tier = TABLE_MODELS.find((t) => t.model === model);
  return tier && machine ? sizedFor(tier, machine) : tier;
}
