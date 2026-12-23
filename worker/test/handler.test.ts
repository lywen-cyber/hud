import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { handleRequest, type FetchLike, type WorkerEnv } from "../src/handler.ts";

const TOKEN = "test-access-token-value-32chars!!";
const ENV: WorkerEnv = {
  OPENROUTER_API_KEY: "test-openrouter-key",
  HUD_ACCESS_TOKEN: TOKEN,
  OPENROUTER_MODEL: "openai/gpt-4o-mini",
};

function request(path: string, init: RequestInit = {}): Request {
  return new Request(`https://hud-ai.example${path}`, init);
}

function authHeaders(token = TOKEN): HeadersInit {
  return {
    Authorization: `Bearer ${token}`,
    "Content-Type": "application/json",
  };
}

function mockFetch(handler: (url: string, init?: RequestInit) => Response | Promise<Response>): FetchLike {
  return async (input, init) => handler(String(input), init);
}

describe("hud-ai worker", () => {
  it("returns public health without a token", async () => {
    const response = await handleRequest(request("/health"), ENV, mockFetch(() => {
      throw new Error("health must not call OpenRouter");
    }));
    assert.equal(response.status, 200);
    assert.deepEqual(await response.json(), { ok: true, service: "hud-ai" });
  });

  it("rejects authenticated health without a matching token", async () => {
    const missing = await handleRequest(request("/v1/health"), ENV, mockFetch(() => new Response()));
    assert.equal(missing.status, 401);

    const wrong = await handleRequest(
      request("/v1/health", { headers: { Authorization: "Bearer wrong-token" } }),
      ENV,
      mockFetch(() => new Response()),
    );
    assert.equal(wrong.status, 401);
  });

  it("accepts authenticated health with the shared token", async () => {
    const response = await handleRequest(
      request("/v1/health", { headers: { Authorization: `Bearer ${TOKEN}` } }),
      ENV,
      mockFetch(() => new Response()),
    );
    assert.equal(response.status, 200);
    assert.deepEqual(await response.json(), { ok: true, service: "hud-ai" });
  });

  it("sends multi-turn chat to OpenRouter and returns the reply", async () => {
    let captured: { url: string; body: Record<string, unknown>; auth: string | null } | undefined;
    const fetchFn = mockFetch(async (url, init) => {
      captured = {
        url,
        body: JSON.parse(String(init?.body ?? "{}")) as Record<string, unknown>,
        auth: new Headers(init?.headers).get("Authorization"),
      };
      return Response.json({
        choices: [{ message: { content: "先做最小的一步。" } }],
      });
    });

    const response = await handleRequest(
      request("/v1/chat", {
        method: "POST",
        headers: authHeaders(),
        body: JSON.stringify({
          messages: [
            { role: "user", content: "今天先做什么？" },
            { role: "assistant", content: "先看主线。" },
            { role: "user", content: "那就给我一个最小动作。" },
          ],
          mission: { title: "完成原型", next: "列出接口" },
        }),
      }),
      ENV,
      fetchFn,
    );

    assert.equal(response.status, 200);
    assert.deepEqual(await response.json(), { reply: "先做最小的一步。" });
    assert.equal(captured?.url, "https://openrouter.ai/api/v1/chat/completions");
    assert.equal(captured?.auth, "Bearer test-openrouter-key");
    const messages = captured?.body.messages as Array<{ role: string; content: string }>;
    assert.equal(messages[0]?.role, "system");
    assert.match(messages[0]?.content ?? "", /完成原型/);
    assert.equal(messages.at(-1)?.content, "那就给我一个最小动作。");
    assert.equal(captured?.body.model, "openai/gpt-4o-mini");
  });

  it("organizes a mission draft into the existing result shape", async () => {
    const fetchFn = mockFetch(async (_url, init) => {
      const body = JSON.parse(String(init?.body ?? "{}")) as {
        response_format?: { type?: string };
      };
      assert.equal(body.response_format?.type, "json_schema");
      return Response.json({
        choices: [{
          message: {
            content: JSON.stringify({
              title: "写出接口清单",
              next: "列出三个接口",
              acceptance: "清单可检查",
              assumption: "需求已确认",
            }),
          },
        }],
      });
    });

    const response = await handleRequest(
      request("/v1/organize", {
        method: "POST",
        headers: authHeaders(),
        body: JSON.stringify({ text: "把 HUD 聊天做出来" }),
      }),
      ENV,
      fetchFn,
    );
    assert.equal(response.status, 200);
    assert.deepEqual(await response.json(), {
      title: "写出接口清单",
      next: "列出三个接口",
      acceptance: "清单可检查",
      assumption: "需求已确认",
    });
  });

  it("rejects chat when the last message is not from the user", async () => {
    const response = await handleRequest(
      request("/v1/chat", {
        method: "POST",
        headers: authHeaders(),
        body: JSON.stringify({
          messages: [{ role: "assistant", content: "你好" }],
        }),
      }),
      ENV,
      mockFetch(() => {
        throw new Error("invalid chat must not call OpenRouter");
      }),
    );
    assert.equal(response.status, 400);
  });

  it("returns 503 when the access token secret is missing", async () => {
    const response = await handleRequest(
      request("/v1/chat", {
        method: "POST",
        headers: authHeaders(),
        body: JSON.stringify({ messages: [{ role: "user", content: "hi" }] }),
      }),
      { ...ENV, HUD_ACCESS_TOKEN: "" },
      mockFetch(() => new Response()),
    );
    assert.equal(response.status, 503);
    assert.deepEqual(await response.json(), { error: "missing_config" });
  });

  it("expands the assistant context pack into the system prompt", async () => {
    let systemPrompt = "";
    const fetchFn = mockFetch(async (_url, init) => {
      const body = JSON.parse(String(init?.body ?? "{}")) as {
        messages: { role: string; content: string }[];
      };
      systemPrompt = body.messages[0]?.content ?? "";
      return Response.json({ choices: [{ message: { content: "好。" } }] });
    });
    const response = await handleRequest(
      request("/v1/chat", {
        method: "POST",
        headers: authHeaders(),
        body: JSON.stringify({
          messages: [{ role: "user", content: "今天先做什么？" }],
          context: {
            profile: "回复要短。",
            now: "主线时间余量：1 天。",
            mission: { title: "发版", next: "跑测试", status: "进行中" },
            signals: ["时间余量不足：发版 · 余量 1 天"],
            recent: ["已收尾：旧任务。复盘：先验证再动手"],
            ideas: ["把简报做成一句话"],
          },
        }),
      }),
      ENV,
      fetchFn,
    );
    assert.equal(response.status, 200);
    for (const expected of ["回复要短", "余量：1 天", "目标：发版", "未处理信号", "先验证再动手", "把简报做成一句话"]) {
      assert.ok(systemPrompt.includes(expected), `missing ${expected}`);
    }
  });

  it("stores signals in KV and returns unexpired ones", async () => {
    const store = new Map<string, string>();
    const env = {
      ...ENV,
      SIGNALS_KV: {
        get: async (key: string) => store.get(key) ?? null,
        put: async (key: string, value: string) => { store.set(key, value); },
      },
    };
    const noFetch = mockFetch(() => { throw new Error("signals must not call OpenRouter"); });
    const post = await handleRequest(
      request("/v1/signals", {
        method: "POST",
        headers: authHeaders(),
        body: JSON.stringify({
          signals: [
            { id: "s1", title: "看验收", content: "协战待验收", type: "review",
              createdAt: "2026-12-23T00:00:00Z", expiresAt: "2999-01-01T00:00:00Z" },
            { id: "s2", title: "已过期", content: "", type: "info",
              createdAt: "2026-12-20T00:00:00Z", expiresAt: "2026-12-21T00:00:00Z" },
          ],
        }),
      }),
      env, noFetch,
    );
    assert.equal(post.status, 200);
    assert.deepEqual(await post.json(), { ok: true, count: 2, storage: "kv" });
    const get = await handleRequest(
      request("/v1/signals", { headers: authHeaders() }), env, noFetch);
    assert.equal(get.status, 200);
    const body = await get.json() as { signals: { id: string }[]; storage: string };
    assert.equal(body.storage, "kv");
    assert.deepEqual(body.signals.map((s) => s.id), ["s1"]);
  });

  it("rejects signals without auth or title", async () => {
    const noFetch = mockFetch(() => new Response());
    const unauth = await handleRequest(request("/v1/signals"), ENV, noFetch);
    assert.equal(unauth.status, 401);
    const bad = await handleRequest(
      request("/v1/signals", {
        method: "POST",
        headers: authHeaders(),
        body: JSON.stringify({ signals: [{ content: "no title" }] }),
      }),
      ENV, noFetch,
    );
    assert.equal(bad.status, 400);
  });
});
