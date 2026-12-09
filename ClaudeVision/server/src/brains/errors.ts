// Kept apart from brain.ts so adapters can import it without an import cycle.
/**
 * The Brain could not answer: unreachable, timed out, or the endpoint refused.
 * The gateway answers 502 with `fallback: true`, so the app can try its next Brain.
 */
export class BrainUnavailableError extends Error {
  constructor(
    readonly brain: string,
    message: string,
    readonly status?: number
  ) {
    super(`${brain}: ${message}`);
    this.name = "BrainUnavailableError";
  }
}
