import { handleRequest, runMarketSignal, type FetchLike, type WorkerEnv } from "./handler";

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    return handleRequest(request, env, fetch);
  },
  async scheduled(_event: ScheduledController, env: Env): Promise<void> {
    await runMarketSignal(env, fetch);
  },
} satisfies ExportedHandler<Env>;

export type { FetchLike, WorkerEnv };
