// The app's first-run onboarding (#35) on the channel server: the same routes
// as the gateway's (server/src/onboarding.ts), so the onboarding works whichever
// of the two the computer runs. Token required (see the guard in index.ts).
import { join } from 'path'
import {
  DEFAULT_OLLAMA_BASE,
  handleOnboarding,
  liveProbe,
  type OnboardingContext,
  PullJobs,
} from '../../server/src/onboarding'
import type { Route } from './route'

const ollamaBase = process.env.OLLAMA_HOST_URL || DEFAULT_OLLAMA_BASE

const context: OnboardingContext = {
  probe: () => liveProbe(ollamaBase),
  jobs: new PullJobs({ base: ollamaBase, fetch: globalThis.fetch.bind(globalThis) }),
  // The gateway's .env: the Ollama Brain is there the next time it starts.
  envFile: process.env.ONBOARDING_ENV_FILE || join(import.meta.dir, '..', '..', 'server', '.env'),
}

export const onboardingRoute: Route = (req, url) =>
  url.pathname.startsWith('/onboarding/') ? handleOnboarding(req, context) : null
