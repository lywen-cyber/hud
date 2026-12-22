import { handleRequest, type FetchLike, type WorkerEnv } from "./handler";

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    return handleRequest(request, env, fetch);
  },
} satisfies ExportedHandler<Env>;

export type { FetchLike, WorkerEnv };
