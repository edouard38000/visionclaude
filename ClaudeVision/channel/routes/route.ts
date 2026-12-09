import type { Server } from 'bun'

/** Returned by a route that upgraded the request to a WebSocket. */
export const UPGRADED = Symbol('upgraded')

/**
 * One HTTP route. Returns its response, UPGRADED, or null when the request
 * is not for it (the next route in routes/index.ts then gets it).
 */
export type Route = (
  req: Request,
  url: URL,
  server: Server<undefined>,
) => Response | null | typeof UPGRADED | Promise<Response | null>
