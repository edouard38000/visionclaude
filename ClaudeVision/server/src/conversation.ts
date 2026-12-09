import { createHash } from "node:crypto";
import { v4 as uuidv4 } from "uuid";
import type { Turn } from "./brain.js";

const CONVERSATION_TTL_MS = 30 * 60 * 1000; // 30 minutes
const CLEANUP_INTERVAL_MS = 5 * 60 * 1000; // 5 minutes

interface ConversationEntry {
  turns: Turn[];
  lastAccess: number;
  /** SHA-256 of every Frame already sent to the Brain in this conversation. */
  sentFrames: Set<string>;
}

function frameHash(base64: string): string {
  return createHash("sha256").update(base64).digest("hex");
}

export class ConversationStore {
  private store = new Map<string, ConversationEntry>();
  private cleanupTimer: ReturnType<typeof setInterval>;

  constructor() {
    this.cleanupTimer = setInterval(() => this.cleanup(), CLEANUP_INTERVAL_MS);
  }

  getOrCreate(conversationId?: string): { id: string; turns: Turn[] } {
    const id = conversationId || uuidv4();
    const entry = this.store.get(id);

    if (entry) {
      entry.lastAccess = Date.now();
      return { id, turns: entry.turns };
    }

    const newEntry: ConversationEntry = {
      turns: [],
      lastAccess: Date.now(),
      sentFrames: new Set(),
    };
    this.store.set(id, newEntry);
    return { id, turns: newEntry.turns };
  }

  /**
   * No resend (spec #2, ticket #6): of the Frames (base64) the phone sent with
   * this message, returns only those not already sent to the Brain in this
   * conversation (and no duplicates). An unchanged Frame is dropped. Call
   * markFramesSent once the Brain has answered, so a failed call can be retried.
   */
  newFrames(conversationId: string, images: string[] = []): string[] {
    const sent = this.store.get(conversationId)?.sentFrames ?? new Set<string>();
    const seen = new Set<string>();
    return images.filter((img) => {
      const hash = frameHash(img);
      if (sent.has(hash) || seen.has(hash)) return false;
      seen.add(hash);
      return true;
    });
  }

  /** Remembers these Frames as sent to the Brain in this conversation. */
  markFramesSent(conversationId: string, images: string[]): void {
    const entry = this.store.get(conversationId);
    for (const img of images) entry?.sentFrames.add(frameHash(img));
  }

  append(conversationId: string, ...turns: Turn[]): void {
    const entry = this.store.get(conversationId);
    if (entry) {
      entry.turns.push(...turns);
      entry.lastAccess = Date.now();
    }
  }

  private cleanup(): void {
    const now = Date.now();
    for (const [id, entry] of this.store) {
      if (now - entry.lastAccess > CONVERSATION_TTL_MS) {
        this.store.delete(id);
      }
    }
  }

  get size(): number {
    return this.store.size;
  }

  destroy(): void {
    clearInterval(this.cleanupTimer);
    this.store.clear();
  }
}
