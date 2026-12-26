import assert from "node:assert/strict";
import { generateKeyPairSync, sign as nodeSign, type KeyObject } from "node:crypto";
import { describe, it } from "node:test";
import { handleRequest, runMarketSignal, type FetchLike, type WorkerEnv } from "../src/handler.ts";

const TOKEN = "test-access-token-value-32chars!!";
const ENV: WorkerEnv = {
  OPENROUTER_API_KEY: "test-openrouter-key",
  HUD_ACCESS_TOKEN: TOKEN,
  OPENROUTER_MODEL: "deepseek/deepseek-v4.1-flash",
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

/// Map-backed KV mock speaking the same get/put/delete/list interface
/// as the real binding.
function memoryKV(store: Map<string, string>): WorkerEnv["SIGNALS_KV"] {
  return {
    get: async (key: string) => store.get(key) ?? null,
    put: async (key: string, value: string) => {
      store.set(key, value);
    },
    delete: async (key: string) => {
      store.delete(key);
    },
    list: async (opts?: { prefix?: string }) => ({
      keys: [...store.keys()]
        .filter((name) => !opts?.prefix || name.startsWith(opts.prefix))
        .map((name) => ({ name })),
    }),
  };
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
    assert.deepEqual(await response.json(), { reply: "先做最小的一步。", actions: [] });
    assert.equal(captured?.url, "https://openrouter.ai/api/v1/chat/completions");
    assert.equal(captured?.auth, "Bearer test-openrouter-key");
    const messages = captured?.body.messages as Array<{ role: string; content: string }>;
    assert.equal(messages[0]?.role, "system");
    assert.match(messages[0]?.content ?? "", /完成原型/);
    assert.equal(messages.at(-1)?.content, "那就给我一个最小动作。");
    assert.equal(captured?.body.model, "deepseek/deepseek-v4.1-flash");
    assert.deepEqual(captured?.body.plugins, [{ id: "web" }]);
  });

  it("skips the web plugin when web_search is false", async () => {
    let captured: { body: Record<string, unknown> } | undefined;
    const fetchFn = mockFetch(async (_url, init) => {
      captured = {
        body: JSON.parse(String(init?.body ?? "{}")) as Record<string, unknown>,
      };
      return Response.json({
        choices: [{ message: { content: "按已有知识答。" } }],
      });
    });

    const response = await handleRequest(
      request("/v1/chat", {
        method: "POST",
        headers: authHeaders(),
        body: JSON.stringify({
          messages: [{ role: "user", content: "比特币现在多少钱？" }],
          web_search: false,
        }),
      }),
      ENV,
      fetchFn,
    );

    assert.equal(response.status, 200);
    assert.equal(captured?.body.plugins, undefined);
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
              steps: [{ title: "读取主线", detail: "核对目标", tool: "readMission", needsConfirmation: false }],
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
      steps: [{ title: "读取主线", detail: "核对目标", tool: "readMission", needsConfirmation: false }],
    });
  });

  it("rejects an organize draft whose title is empty", async () => {
    const fetchFn = mockFetch(async () =>
      Response.json({
        choices: [{
          message: {
            content: JSON.stringify({ title: "", next: "", acceptance: "", assumption: "" }),
          },
        }],
      }),
    );

    const response = await handleRequest(
      request("/v1/organize", {
        method: "POST",
        headers: authHeaders(),
        body: JSON.stringify({ text: "把 HUD 聊天做出来" }),
      }),
      ENV,
      fetchFn,
    );
    assert.equal(response.status, 502);
    assert.deepEqual(await response.json(), { error: "provider_format" });
  });

  it("rejects an organize draft that is malformed JSON", async () => {
    const fetchFn = mockFetch(async () =>
      Response.json({
        choices: [{ message: { content: '{"title": "写出接口清单", "next": ' } }],
      }),
    );

    const response = await handleRequest(
      request("/v1/organize", {
        method: "POST",
        headers: authHeaders(),
        body: JSON.stringify({ text: "把 HUD 聊天做出来" }),
      }),
      ENV,
      fetchFn,
    );
    assert.equal(response.status, 502);
    assert.deepEqual(await response.json(), { error: "provider_format" });
  });

  it("still accepts plain-prose organize output as the title", async () => {
    const fetchFn = mockFetch(async () =>
      Response.json({
        choices: [{ message: { content: "跑步 200 下" } }],
      }),
    );

    const response = await handleRequest(
      request("/v1/organize", {
        method: "POST",
        headers: authHeaders(),
        body: JSON.stringify({ text: "跑步 200 下" }),
      }),
      ENV,
      fetchFn,
    );
    assert.equal(response.status, 200);
    assert.deepEqual(await response.json(), {
      title: "跑步 200 下",
      next: "",
      acceptance: "",
      assumption: "",
      steps: [],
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
      SIGNALS_KV: memoryKV(store),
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

  it("returns validated action proposals and drops malformed ones", async () => {
    const fetchFn = mockFetch(async () =>
      Response.json({
        choices: [{ message: { content: JSON.stringify({
          reply: "好，我提议建这个任务。",
          actions: [
            { type: "create_mission", title: "发版", next: "跑测试", acceptance: "全绿",
              obstacle: null, text: null, owner: null, health: null, energy: null,
              focus: null, training: null,
              steps: [{ title: "先核对主线", tool: "readMission", needsConfirmation: false }] },
            { type: "delete_everything", title: "x", next: null, acceptance: null,
              obstacle: null, text: null, owner: null, health: null, energy: null,
              focus: null, training: null },
            { type: "update_next", title: null, next: null, acceptance: null,
              obstacle: null, text: null, owner: null, health: null, energy: null,
              focus: null, training: null },
          ],
        }) } }],
      }));
    const response = await handleRequest(
      request("/v1/chat", {
        method: "POST",
        headers: authHeaders(),
        body: JSON.stringify({ messages: [{ role: "user", content: "建个发版任务" }] }),
      }),
      ENV, fetchFn,
    );
    assert.equal(response.status, 200);
    const body = await response.json() as { reply: string; actions: { type: string; steps: { tool: string }[] }[] };
    assert.equal(body.reply, "好，我提议建这个任务。");
    assert.deepEqual(body.actions.map((a) => a.type), ["create_mission"]);
    assert.equal(body.actions[0].steps[0].tool, "readMission");
  });

  it("accepts targeted step proposals and rejects invalid step ids", async () => {
    const stepID = "00000000-0000-4000-8000-000000000001";
    const fetchFn = mockFetch(async () => Response.json({ choices: [{ message: {
      content: JSON.stringify({ reply: "准备更新步骤。", actions: [
        { type: "add_step", title: "核对主线", tool: "readMission", needsConfirmation: false },
        { type: "update_step", stepID, detail: "核对目标" },
        { type: "update_step", stepID: "wrong", stepState: "done" },
      ] }),
    } }] }));
    const response = await handleRequest(request("/v1/chat", {
      method: "POST", headers: authHeaders(),
      body: JSON.stringify({ messages: [{ role: "user", content: "加一步" }] }),
    }), ENV, fetchFn);
    assert.equal(response.status, 200);
    const body = await response.json() as { actions: { type: string; stepID: string | null }[] };
    assert.deepEqual(body.actions.map((action) => action.type), ["add_step", "update_step"]);
    assert.equal(body.actions[1].stepID, stepID);
  });

  it("appends, lists and deletes cloud memory entries", async () => {
    const store = new Map<string, string>();
    const env = {
      ...ENV,
      SIGNALS_KV: memoryKV(store),
    };
    const noFetch = mockFetch(() => { throw new Error("memory must not call OpenRouter"); });
    const post = await handleRequest(
      request("/v1/memory", {
        method: "POST", headers: authHeaders(),
        body: JSON.stringify({ kind: "rule", content: "回复要短", source: "chat" }),
      }), env, noFetch);
    assert.equal(post.status, 200);
    const created = await post.json() as { entry: { id: string; kind: string } };
    assert.equal(created.entry.kind, "rule");
    const get = await handleRequest(
      request("/v1/memory", { headers: authHeaders() }), env, noFetch);
    const listed = await get.json() as { entries: { content: string }[]; storage: string };
    assert.equal(listed.storage, "kv");
    assert.deepEqual(listed.entries.map((e) => e.content), ["回复要短"]);
    const del = await handleRequest(
      request(`/v1/memory/${created.entry.id}`, { method: "DELETE", headers: authHeaders() }),
      env, noFetch);
    assert.equal(del.status, 200);
    const after = await handleRequest(
      request("/v1/memory", { headers: authHeaders() }), env, noFetch);
    assert.deepEqual((await after.json() as { entries: unknown[] }).entries, []);
  });

  it("ingests one source without clobbering other signals", async () => {
    const store = new Map<string, string>();
    const env = {
      ...ENV,
      SIGNALS_KV: memoryKV(store),
    };
    const noFetch = mockFetch(() => new Response());
    await handleRequest(request("/v1/signals", {
      method: "POST", headers: authHeaders(),
      body: JSON.stringify({ signals: [{ id: "m1", title: "masa 的信号", type: "review" }] }),
    }), env, noFetch);
    const ingest = await handleRequest(request("/v1/signals/ingest", {
      method: "POST", headers: authHeaders(),
      body: JSON.stringify({
        source: "mail",
        signals: [{ id: "mail1", title: "新邮件：验收结果" }],
      }),
    }), env, noFetch);
    assert.equal(ingest.status, 200);
    const get = await handleRequest(
      request("/v1/signals", { headers: authHeaders() }), env, noFetch);
    const body = await get.json() as { signals: { id: string; type: string }[] };
    assert.deepEqual(body.signals.map((s) => s.id).sort(), ["m1", "mail1"]);
    assert.equal(body.signals.find((s) => s.id === "mail1")?.type, "mail");
  });

  it("generates a morning brief from the context pack", async () => {
    let systemPrompt = "";
    const fetchFn = mockFetch(async (_url, init) => {
      const body = JSON.parse(String(init?.body ?? "{}")) as {
        messages: { role: string; content: string }[];
      };
      systemPrompt = body.messages[0]?.content ?? "";
      return Response.json({
        choices: [{ message: { content: "下一步跑测试。余量 1 天。" } }],
      });
    });
    const response = await handleRequest(
      request("/v1/brief", {
        method: "POST", headers: authHeaders(),
        body: JSON.stringify({
          context: { now: "主线时间余量：1 天。", mission: { title: "发版", next: "跑测试" } },
        }),
      }), ENV, fetchFn);
    assert.equal(response.status, 200);
    assert.deepEqual(await response.json(), { brief: "下一步跑测试。余量 1 天。" });
    assert.ok(systemPrompt.includes("晨间简报"));
  });
});

describe("hud-ai voice", () => {
  it("lists voice channels when authorized", async () => {
    const env = { ...ENV, ASSEMBLYAI_API_KEY: "aai-test-key" };
    const response = await handleRequest(
      request("/v1/voice/channels", { headers: authHeaders() }),
      env,
      mockFetch(() => {
        throw new Error("channels must not call providers");
      }),
    );
    assert.equal(response.status, 200);
    const body = await response.json() as { channels: Array<{ id: string; default?: boolean }> };
    assert.equal(body.channels.length, 2);
    assert.equal(body.channels[0]?.id, "assemblyai");
    assert.equal(body.channels[0]?.default, true);
  });

  it("mints AssemblyAI temporary tokens for a voice session", async () => {
    const env = { ...ENV, ASSEMBLYAI_API_KEY: "aai-test-key" };
    const response = await handleRequest(
      request("/v1/voice/session", {
        method: "POST",
        headers: authHeaders(),
        body: JSON.stringify({ channel: "assemblyai" }),
      }),
      env,
      mockFetch((url, init) => {
        assert.match(url, /token\.assemblyai\.com/);
        assert.equal(init?.method, "POST");
        const body = JSON.parse(String(init?.body ?? "{}")) as { product?: string };
        return new Response(
          JSON.stringify({ token: `temp-${body.product}`, expires_in_seconds: 60 }),
          { status: 200, headers: { "Content-Type": "application/json" } },
        );
      }),
    );
    assert.equal(response.status, 200);
    const body = await response.json() as {
      channel: string;
      stt: { token: string; websocket_url: string };
      tts: { token: string; websocket_url: string; voice_id?: string };
      chat: { path: string };
    };
    assert.equal(body.channel, "assemblyai");
    assert.equal(body.stt.token, "temp-streaming");
    assert.equal(body.tts.token, "temp-tts");
    assert.equal(body.tts.voice_id, "aai-mengling");
    assert.match(body.stt.websocket_url, /^wss:\/\/streaming/);
    assert.match(body.tts.websocket_url, /^wss:\/\/tts/);
    assert.equal(body.chat.path, "/v1/chat");
  });

  it("returns 402 for OpenRouter realtime when credits are empty", async () => {
    const response = await handleRequest(
      request("/v1/voice/session", {
        method: "POST",
        headers: authHeaders(),
        body: JSON.stringify({ channel: "openrouter" }),
      }),
      ENV,
      mockFetch((url) => {
        if (url.includes("/api/v1/key")) {
          return new Response(
            JSON.stringify({ data: { limit_remaining: 0, limit: 0 } }),
            { status: 200, headers: { "Content-Type": "application/json" } },
          );
        }
        return new Response("Payment Required", { status: 402 });
      }),
    );
    assert.equal(response.status, 402);
    const body = await response.json() as { error: string; channel: string };
    assert.equal(body.error, "insufficient_credits");
    assert.equal(body.channel, "openrouter");
  });
});

describe("hud-ai kv race", () => {
  /// KV mock that yields on every op, so concurrent writers interleave
  /// deterministically. Under the old whole-array model the second
  /// writer would clobber the first; with per-item keys every write
  /// lands on its own key and nothing is lost.
  function yieldingKV(store: Map<string, string>): WorkerEnv["SIGNALS_KV"] {
    const tick = () => new Promise((resolve) => setTimeout(resolve, 0));
    return {
      get: async (key: string) => {
        await tick();
        return store.get(key) ?? null;
      },
      put: async (key: string, value: string) => {
        await tick();
        store.set(key, value);
      },
      delete: async (key: string) => {
        await tick();
        store.delete(key);
      },
      list: async (opts?: { prefix?: string }) => {
        await tick();
        return {
          keys: [...store.keys()]
            .filter((name) => !opts?.prefix || name.startsWith(opts.prefix))
            .map((name) => ({ name })),
        };
      },
    };
  }

  it("concurrent ingest, market write and memory appends lose nothing", async () => {
    const store = new Map<string, string>();
    const env = { ...ENV, SIGNALS_KV: yieldingKV(store) };
    const noFetch = mockFetch(() => {
      throw new Error("must not call OpenRouter");
    });
    const marketFetch = mockFetch(async () =>
      Response.json({ bitcoin: { usd: 90000, usd_24h_change: 1.5 } }),
    );
    await Promise.all([
      handleRequest(request("/v1/signals/ingest", {
        method: "POST",
        headers: authHeaders(),
        body: JSON.stringify({ source: "mail", signals: [{ id: "mail1", title: "新邮件" }] }),
      }), env, noFetch),
      handleRequest(request("/v1/signals/ingest", {
        method: "POST",
        headers: authHeaders(),
        body: JSON.stringify({ source: "calendar", signals: [{ id: "cal1", title: "日程提醒" }] }),
      }), env, noFetch),
      runMarketSignal(env, marketFetch),
      handleRequest(request("/v1/memory", {
        method: "POST",
        headers: authHeaders(),
        body: JSON.stringify({ kind: "fact", content: "记忆一" }),
      }), env, noFetch),
      handleRequest(request("/v1/memory", {
        method: "POST",
        headers: authHeaders(),
        body: JSON.stringify({ kind: "rule", content: "记忆二" }),
      }), env, noFetch),
    ]);
    const signals = await handleRequest(
      request("/v1/signals", { headers: authHeaders() }), env, noFetch);
    const sbody = await signals.json() as { signals: { id: string }[] };
    assert.deepEqual(sbody.signals.map((s) => s.id).sort(), ["cal1", "mail1", "market-btc"]);
    const memory = await handleRequest(
      request("/v1/memory", { headers: authHeaders() }), env, noFetch);
    const mbody = await memory.json() as { entries: { content: string }[] };
    assert.deepEqual(mbody.entries.map((e) => e.content).sort(), ["记忆一", "记忆二"]);
  });

  it("falls back to Binance US when CoinGecko fails", async () => {
    const store = new Map<string, string>();
    const env = { ...ENV, SIGNALS_KV: memoryKV(store) };
    const fetchFn = mockFetch(async (url) => {
      if (url.includes("coingecko")) {
        return new Response("forbidden", { status: 403 });
      }
      assert.match(url, /api\.binance\.us/);
      return Response.json({ lastPrice: "91234.50", priceChangePercent: "-0.75" });
    });
    await runMarketSignal(env, fetchFn);
    const get = await handleRequest(
      request("/v1/signals", { headers: authHeaders() }), env,
      mockFetch(() => new Response()));
    const body = await get.json() as { signals: { id: string; title: string; content: string }[] };
    assert.equal(body.signals.length, 1);
    assert.equal(body.signals[0]?.id, "market-btc");
    assert.match(body.signals[0]?.title ?? "", /91,234/);
    assert.match(body.signals[0]?.content ?? "", /-0.75%/);
  });

  it("falls through to Kraken when CoinGecko and Binance US both fail", async () => {
    const store = new Map<string, string>();
    const env = { ...ENV, SIGNALS_KV: memoryKV(store) };
    const fetchFn = mockFetch(async (url) => {
      if (url.includes("coingecko")) {
        return new Response("forbidden", { status: 403 });
      }
      if (url.includes("binance.us")) {
        return new Response("unavailable", { status: 451 });
      }
      return Response.json({
        result: { XXBTZUSD: { c: ["91234.50", "1"], o: "92000.00" } },
      });
    });
    await runMarketSignal(env, fetchFn);
    const get = await handleRequest(
      request("/v1/signals", { headers: authHeaders() }), env,
      mockFetch(() => new Response()));
    const body = await get.json() as { signals: { id: string; title: string; content: string }[] };
    assert.equal(body.signals.length, 1);
    assert.match(body.signals[0]?.title ?? "", /91,234/);
    assert.match(body.signals[0]?.content ?? "", /-0.83%/);
  });

  it("writes nothing and throws nothing when all price sources fail", async () => {
    const store = new Map<string, string>();
    const env = { ...ENV, SIGNALS_KV: memoryKV(store) };
    const fetchFn = mockFetch(async () => new Response("nope", { status: 500 }));
    await runMarketSignal(env, fetchFn);
    const get = await handleRequest(
      request("/v1/signals", { headers: authHeaders() }), env,
      mockFetch(() => new Response()));
    const body = await get.json() as { signals: unknown[] };
    assert.deepEqual(body.signals, []);
  });

  it("re-ingesting a source replaces only that source's signals", async () => {
    const store = new Map<string, string>();
    const env = { ...ENV, SIGNALS_KV: memoryKV(store) };
    const noFetch = mockFetch(() => new Response());
    const ingest = (signals: unknown[]) => handleRequest(request("/v1/signals/ingest", {
      method: "POST",
      headers: authHeaders(),
      body: JSON.stringify({ source: "mail", signals }),
    }), env, noFetch);
    await ingest([{ id: "old1", title: "旧邮件一" }, { id: "old2", title: "旧邮件二" }]);
    await handleRequest(request("/v1/signals", {
      method: "POST",
      headers: authHeaders(),
      body: JSON.stringify({ signals: [{ id: "m1", title: "手动信号", type: "review" }] }),
    }), env, noFetch);
    await ingest([{ id: "new1", title: "新邮件" }]);
    const get = await handleRequest(
      request("/v1/signals", { headers: authHeaders() }), env, noFetch);
    const body = await get.json() as { signals: { id: string }[] };
    assert.deepEqual(body.signals.map((s) => s.id).sort(), ["m1", "new1"]);
  });
});

describe("hud-ai apple auth", () => {
  /// Mint a real ES256 Apple identityToken signed with the given key.
  function mintAppleToken(
    privateKey: KeyObject,
    claims: Record<string, unknown>,
  ): string {
    const header = Buffer.from(JSON.stringify({ alg: "ES256", kid: "test-kid-1", typ: "JWT" })).toString("base64url");
    const payload = Buffer.from(JSON.stringify({
      iss: "https://appleid.apple.com",
      aud: "com.hudlite.app",
      sub: "apple-user-123",
      exp: Math.floor(Date.now() / 1000) + 600,
      iat: Math.floor(Date.now() / 1000),
      ...claims,
    })).toString("base64url");
    const signingInput = `${header}.${payload}`;
    const sig = nodeSign(null, Buffer.from(signingInput), {
      key: privateKey,
      dsaEncoding: "ieee-p1363",
    });
    return `${signingInput}.${sig.toString("base64url")}`;
  }

  function setup() {
    const { publicKey, privateKey } = generateKeyPairSync("ec", { namedCurve: "P-256" });
    const jwk = publicKey.export({ format: "jwk" }) as Record<string, unknown>;
    jwk.kid = "test-kid-1";
    const store = new Map<string, string>();
    const env = { ...ENV, SIGNALS_KV: memoryKV(store) };
    const fetchFn = mockFetch(async (url) => {
      if (String(url).includes("appleid.apple.com/auth/keys")) {
        return Response.json({ keys: [jwk] });
      }
      throw new Error("apple auth must only fetch Apple JWKS, got " + url);
    });
    return { privateKey, env, fetchFn, store };
  }

  function authApple(env: unknown, fetchFn: FetchLike, body: unknown) {
    return handleRequest(request("/v1/auth/apple", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(body),
    }), env as WorkerEnv, fetchFn);
  }

  it("verifies a real Apple token and issues a 7-day session", async () => {
    const { privateKey, env, fetchFn, store } = setup();
    const response = await authApple(env, fetchFn, {
      identityToken: mintAppleToken(privateKey, {}),
    });
    assert.equal(response.status, 200);
    const body = await response.json() as {
      sessionToken: string; expiresAt: string; expiresIn: number;
    };
    assert.equal(typeof body.sessionToken, "string");
    assert.ok(body.sessionToken.length > 20);
    assert.equal(body.expiresIn, 604800);
    assert.ok(Date.parse(body.expiresAt) > Date.now());
    const sessionKeys = [...store.keys()].filter((k) => k.startsWith("session:"));
    assert.equal(sessionKeys.length, 1);
    const stored = JSON.parse(store.get(sessionKeys[0]!)!) as { sub: string };
    assert.equal(stored.sub, "apple-user-123");
  });

  it("rejects a missing identityToken with 400", async () => {
    const { env, fetchFn } = setup();
    const response = await authApple(env, fetchFn, {});
    assert.equal(response.status, 400);
  });

  it("rejects a token signed by another key with 401", async () => {
    const { env, fetchFn } = setup();
    const other = generateKeyPairSync("ec", { namedCurve: "P-256" });
    const response = await authApple(env, fetchFn, {
      identityToken: mintAppleToken(other.privateKey, {}),
    });
    assert.equal(response.status, 401);
  });

  it("rejects expired, wrong-audience and wrong-issuer tokens with 401", async () => {
    const { privateKey, env, fetchFn } = setup();
    const cases: Record<string, unknown>[] = [
      { exp: Math.floor(Date.now() / 1000) - 60 },
      { aud: "com.someone.else" },
      { iss: "https://evil.example" },
    ];
    for (const claims of cases) {
      const response = await authApple(env, fetchFn, {
        identityToken: mintAppleToken(privateKey, claims),
      });
      assert.equal(response.status, 401);
    }
  });
});

describe("hud-ai device auth", () => {
  function setup() {
    const store = new Map<string, string>();
    const env = { ...ENV, SIGNALS_KV: memoryKV(store) };
    const fetchFn = mockFetch(async () => {
      throw new Error("device auth must not fetch anything");
    });
    return { env, fetchFn, store };
  }

  function register(env: unknown, fetchFn: FetchLike, body: unknown) {
    return handleRequest(request("/v1/auth/device", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(body),
    }), env as WorkerEnv, fetchFn);
  }

  function authedHealth(env: unknown, fetchFn: FetchLike, token: string) {
    return handleRequest(request("/v1/health", {
      headers: { Authorization: `Bearer ${token}` },
    }), env as WorkerEnv, fetchFn);
  }

  it("registers a device without any token and returns a token", async () => {
    const { env, fetchFn, store } = setup();
    const deviceId = crypto.randomUUID();
    const response = await register(env, fetchFn, { deviceId });
    assert.equal(response.status, 200);
    const body = await response.json() as {
      token: string; deviceId: string; createdAt: string;
    };
    assert.equal(body.deviceId, deviceId);
    assert.equal(body.token.length, 43);
    assert.ok(Date.parse(body.createdAt) > 0);
    // Only hashes land in KV: the device record and the hash index.
    const deviceKeys = [...store.keys()].filter((k) => k.startsWith("device:"));
    const indexKeys = [...store.keys()].filter((k) => k.startsWith("device-token:"));
    assert.equal(deviceKeys.length, 1);
    assert.equal(indexKeys.length, 1);
    assert.equal(deviceKeys[0], `device:${deviceId}`);
    for (const value of store.values()) {
      assert.ok(!value.includes(body.token), "KV must never hold the token itself");
    }
    const record = JSON.parse(store.get(deviceKeys[0]!)!) as { tokenHash: string };
    assert.equal(record.tokenHash.length, 64);
  });

  it("accepts the issued token on an authorized endpoint", async () => {
    const { env, fetchFn } = setup();
    const issued = await register(env, fetchFn, { deviceId: crypto.randomUUID() });
    const { token } = await issued.json() as { token: string };
    const response = await authedHealth(env, fetchFn, token);
    assert.equal(response.status, 200);
  });

  it("rejects a missing or malformed deviceId with 400", async () => {
    const { env, fetchFn } = setup();
    for (const body of [{}, { deviceId: "" }, { deviceId: "not-a-uuid" }, { deviceId: 42 }]) {
      const response = await register(env, fetchFn, body);
      assert.equal(response.status, 400);
    }
  });

  it("rejects an unregistered token with 401", async () => {
    const { env, fetchFn } = setup();
    const response = await authedHealth(env, fetchFn, "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA");
    assert.equal(response.status, 401);
  });

  it("re-registering the same device rotates the token", async () => {
    const { env, fetchFn } = setup();
    const deviceId = crypto.randomUUID();
    const first = await (await register(env, fetchFn, { deviceId })).json() as { token: string };
    const second = await (await register(env, fetchFn, { deviceId })).json() as { token: string };
    assert.notEqual(first.token, second.token);
    assert.equal((await authedHealth(env, fetchFn, first.token)).status, 401);
    assert.equal((await authedHealth(env, fetchFn, second.token)).status, 200);
  });
});

describe("hud-ai chat stream", () => {
  function sseFetch(chunks: string[]): FetchLike {
    return mockFetch(async () => {
      const encoder = new TextEncoder();
      const stream = new ReadableStream<Uint8Array>({
        start(controller) {
          for (const c of chunks) controller.enqueue(encoder.encode(c));
          controller.close();
        },
      });
      return new Response(stream, {
        status: 200,
        headers: { "Content-Type": "text/event-stream" },
      });
    });
  }

  it("streams reply deltas and ends with a done event", async () => {
    // Build the streamed chunks from the real reply JSON so no hand
    // escaping is needed: the model streams its JSON object in two
    // pieces, split inside the reply text.
    const replyJson = JSON.stringify({ reply: "先做最小的一步。", actions: [] });
    const cut = replyJson.indexOf("最小");
    const part1 = replyJson.slice(0, cut);
    const part2 = replyJson.slice(cut);
    const fetchFn = sseFetch([
      `data: ${JSON.stringify({ choices: [{ delta: { content: part1 } }] })}\n\n`,
      `data: ${JSON.stringify({ choices: [{ delta: { content: part2 } }] })}\n\n`,
      "data: [DONE]\n\n",
    ]);
    const response = await handleRequest(
      request("/v1/chat", {
        method: "POST",
        headers: { ...authHeaders(), Accept: "text/event-stream" },
        body: JSON.stringify({
          messages: [{ role: "user", content: "今天先做什么？" }],
          mission: { title: "完成原型", next: "列出接口" },
        }),
      }),
      ENV,
      fetchFn,
    );
    assert.equal(response.status, 200);
    assert.match(response.headers.get("Content-Type") ?? "", /text\/event-stream/);
    const text = await response.text();
    assert.match(text, /"delta":"先做"/);
    assert.match(text, /"delta":"最小的一步。"/);
    assert.match(text, /"done":true/);
    assert.match(text, /"reply":"先做最小的一步。"/);
    assert.match(text, /"actions":\[\]/);
  });

  it("returns a plain JSON error when the upstream fails before streaming", async () => {
    const fetchFn = mockFetch(async () => new Response("no credits", { status: 402 }));
    const response = await handleRequest(
      request("/v1/chat", {
        method: "POST",
        headers: { ...authHeaders(), Accept: "text/event-stream" },
        body: JSON.stringify({ messages: [{ role: "user", content: "今天先做什么？" }] }),
      }),
      ENV,
      fetchFn,
    );
    assert.equal(response.status, 502);
    const body = await response.json() as { error: string };
    assert.equal(body.error, "provider_error");
  });
});

describe("hud-ai failure paths (lane 5)", () => {
  /// 失败路径回归测试（Lane 5 第 4 件）。
  ///
  /// 重要局限——Map 模拟 KV 不是真实 KV（必读）：
  /// - 这里的 KV mock 只是内存 Map：get/put/delete/list 全部立即
  ///   一致，没有真实 KV 的最终一致性（刚写入的 key 可能几秒内
  ///   list 不到），也没有真实 KV 的分页 cursor。
  /// - 第 4 组（超 1000 key）用的 pagedKV，是按 Cloudflare 文档
  ///   “list 单次最多返回 1000 个 key”手工截断的模拟；真实 KV
  ///   还会返回 cursor、且返回顺序不保证与写入顺序一致。本组测
  ///   试只证明 handler 代码“只调一次 list、从不跟 cursor”的逻
  ///   辑，不保证真实 KV 下的行为。
  /// - 这些测试证明的是 handler 代码的逻辑，不是真实 KV 的保证。
  ///   线上 KV 的真实行为（一致性窗口、分页顺序、额度报错形态）
  ///   只能在线上验证，不能拿这里的模拟结果当保证。
  const noFetch = mockFetch(() => {
    throw new Error("failure-path tests must not call any provider");
  });

  /// KV mock whose list always throws (simulates the live KV list
  /// outage); get/put/delete keep working on the same Map.
  function failingListKV(store: Map<string, string>): WorkerEnv["SIGNALS_KV"] {
    const base = memoryKV(store)!;
    return {
      ...base,
      list: async () => {
        throw new Error("KV list quota exceeded (simulated)");
      },
    };
  }

  /// KV mock that returns at most `pageSize` keys per list call and
  /// never offers a cursor — the documented real-KV page shape.
  /// handler.ts never follows a cursor (its list interface has no
  /// cursor at all), so keys past the first page are invisible to it.
  function pagedKV(store: Map<string, string>, pageSize = 1000): WorkerEnv["SIGNALS_KV"] {
    return {
      get: async (key: string) => store.get(key) ?? null,
      put: async (key: string, value: string) => {
        store.set(key, value);
      },
      delete: async (key: string) => {
        store.delete(key);
      },
      list: async (opts?: { prefix?: string }) => ({
        keys: [...store.keys()]
          .filter((name) => !opts?.prefix || name.startsWith(opts.prefix))
          .slice(0, pageSize)
          .map((name) => ({ name })),
      }),
    };
  }

  function seedSignal(store: Map<string, string>, i: number): string {
    const id = `s${String(i).padStart(4, "0")}`;
    store.set(`signal:info:${id}`, JSON.stringify({
      id,
      title: `信号 ${id}`,
      content: "",
      type: "info",
      createdAt: new Date(Date.UTC(2026, 0, 1) + i * 1000).toISOString(),
      expiresAt: null,
    }));
    return id;
  }

  function seedMemory(store: Map<string, string>, i: number): string {
    const id = `m${String(i).padStart(4, "0")}`;
    store.set(`memory:${id}`, JSON.stringify({
      id,
      kind: "fact",
      content: `记忆 ${id}`,
      source: "seed",
      createdAt: new Date(Date.UTC(2026, 0, 1) + i * 1000).toISOString(),
      confirmed: true,
    }));
    return id;
  }

  function registerDevice(env: WorkerEnv, deviceId: string) {
    return handleRequest(request("/v1/auth/device", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ deviceId }),
    }), env, noFetch);
  }

  /// Mint a real ES256 Apple identityToken with its own kid, so the
  /// module-level JWKS cache (populated by the earlier apple-auth
  /// tests with kid "test-kid-1") cannot collide with this key.
  function mintLane5AppleToken(privateKey: KeyObject): string {
    const header = Buffer.from(JSON.stringify({ alg: "ES256", kid: "lane5-kid-1", typ: "JWT" })).toString("base64url");
    const payload = Buffer.from(JSON.stringify({
      iss: "https://appleid.apple.com",
      aud: "com.hudlite.app",
      sub: "apple-user-lane5",
      exp: Math.floor(Date.now() / 1000) + 600,
      iat: Math.floor(Date.now() / 1000),
    })).toString("base64url");
    const signingInput = `${header}.${payload}`;
    const sig = nodeSign(null, Buffer.from(signingInput), {
      key: privateKey,
      dsaEncoding: "ieee-p1363",
    });
    return `${signingInput}.${sig.toString("base64url")}`;
  }

  async function mintSessionToken(): Promise<{ sessionToken: string; store: Map<string, string> }> {
    const { publicKey, privateKey } = generateKeyPairSync("ec", { namedCurve: "P-256" });
    const jwk = publicKey.export({ format: "jwk" }) as Record<string, unknown>;
    jwk.kid = "lane5-kid-1";
    const store = new Map<string, string>();
    const env = { ...ENV, SIGNALS_KV: memoryKV(store) };
    const fetchFn = mockFetch(async (url) => {
      if (String(url).includes("appleid.apple.com/auth/keys")) {
        return Response.json({ keys: [jwk] });
      }
      throw new Error("apple auth must only fetch Apple JWKS, got " + url);
    });
    const response = await handleRequest(request("/v1/auth/apple", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ identityToken: mintLane5AppleToken(privateKey) }),
    }), env, fetchFn);
    assert.equal(response.status, 200);
    const { sessionToken } = await response.json() as { sessionToken: string };
    return { sessionToken, store };
  }

  // 1. KV list 失败 → 500，且不泄露内部错误细节。
  //    线上真实故障（GET /v1/signals、/v1/memory 报 500）的回归测试：
  //    只断言行为（500 + 通用 internal_error），不断言根因。
  it("returns 500 without internals when KV list fails on GET /v1/signals", async () => {
    const store = new Map<string, string>();
    const env = { ...ENV, SIGNALS_KV: failingListKV(store) };
    const response = await handleRequest(
      request("/v1/signals", { headers: authHeaders() }), env, noFetch);
    assert.equal(response.status, 500);
    const text = await response.text();
    assert.deepEqual(JSON.parse(text), { error: "internal_error" });
    assert.ok(!text.includes("quota"), "must not leak the KV error");
    assert.ok(!text.includes("simulated"), "must not leak the KV error");
  });

  it("returns 500 without internals when KV list fails on GET /v1/memory", async () => {
    const store = new Map<string, string>();
    const env = { ...ENV, SIGNALS_KV: failingListKV(store) };
    const response = await handleRequest(
      request("/v1/memory", { headers: authHeaders() }), env, noFetch);
    assert.equal(response.status, 500);
    assert.deepEqual(await response.json(), { error: "internal_error" });
  });

  it("returns 500 when KV list fails on POST /v1/memory (nothing is written)", async () => {
    const store = new Map<string, string>();
    const env = { ...ENV, SIGNALS_KV: failingListKV(store) };
    const response = await handleRequest(request("/v1/memory", {
      method: "POST", headers: authHeaders(),
      body: JSON.stringify({ kind: "rule", content: "回复要短" }),
    }), env, noFetch);
    assert.equal(response.status, 500);
    assert.deepEqual(await response.json(), { error: "internal_error" });
    // handlePostMemory lists before it puts, so the outage blocks the write.
    assert.equal(store.size, 0);
  });

  it("POST /v1/signals with a failing list still writes, then reports 500", async () => {
    const store = new Map<string, string>();
    const env = { ...ENV, SIGNALS_KV: failingListKV(store) };
    const post = await handleRequest(request("/v1/signals", {
      method: "POST", headers: authHeaders(),
      body: JSON.stringify({ signals: [{ id: "p1", title: "写后失败", type: "info" }] }),
    }), env, noFetch);
    assert.equal(post.status, 500);
    assert.deepEqual(await post.json(), { error: "internal_error" });
    // The puts land before the list call throws, so the signal is stored
    // even though the client got a 500 — a retry would re-put the same key.
    const goodEnv = { ...ENV, SIGNALS_KV: memoryKV(store) };
    const get = await handleRequest(
      request("/v1/signals", { headers: authHeaders() }), goodEnv, noFetch);
    assert.equal(get.status, 200);
    const body = await get.json() as { signals: { id: string }[] };
    assert.deepEqual(body.signals.map((s) => s.id), ["p1"]);
  });

  it("device-token auth still works while KV list is down (auth is one KV get)", async () => {
    const store = new Map<string, string>();
    const goodEnv = { ...ENV, SIGNALS_KV: memoryKV(store) };
    const issued = await registerDevice(goodEnv, crypto.randomUUID());
    assert.equal(issued.status, 200);
    const { token } = await issued.json() as { token: string };
    const badEnv = { ...ENV, SIGNALS_KV: failingListKV(store) };
    const health = await handleRequest(
      request("/v1/health", { headers: { Authorization: `Bearer ${token}` } }),
      badEnv, noFetch);
    assert.equal(health.status, 200);
    // Same outage, data path still 500: auth and list fail independently.
    const signals = await handleRequest(
      request("/v1/signals", { headers: { Authorization: `Bearer ${token}` } }),
      badEnv, noFetch);
    assert.equal(signals.status, 500);
  });

  // 2. CORS 行为：按现有 corsHeaders() 的实际行为断言。
  it("sends Access-Control-Allow-Origin * on JSON responses, including errors", async () => {
    const ok = await handleRequest(
      request("/v1/health", { headers: authHeaders() }), ENV, noFetch);
    assert.equal(ok.status, 200);
    assert.equal(ok.headers.get("Access-Control-Allow-Origin"), "*");
    const denied = await handleRequest(request("/v1/health"), ENV, noFetch);
    assert.equal(denied.status, 401);
    assert.equal(denied.headers.get("Access-Control-Allow-Origin"), "*");
    const missing = await handleRequest(request("/nope", { headers: authHeaders() }), ENV, noFetch);
    assert.equal(missing.status, 404);
    assert.equal(missing.headers.get("Access-Control-Allow-Origin"), "*");
  });

  it("answers OPTIONS preflight with 204 and the CORS allow-list", async () => {
    const response = await handleRequest(request("/v1/chat", {
      method: "OPTIONS",
      headers: {
        Origin: "https://example.com",
        "Access-Control-Request-Method": "POST",
        "Access-Control-Request-Headers": "authorization, content-type",
      },
    }), ENV, noFetch);
    assert.equal(response.status, 204);
    assert.equal(response.headers.get("Access-Control-Allow-Origin"), "*");
    assert.equal(response.headers.get("Access-Control-Allow-Methods"), "GET, POST, OPTIONS");
    assert.match(response.headers.get("Access-Control-Allow-Headers") ?? "", /Authorization/);
  });

  it("OPTIONS preflight also answers 204 on the DELETE memory path", async () => {
    const response = await handleRequest(request("/v1/memory/some-id", {
      method: "OPTIONS",
      headers: {
        Origin: "https://example.com",
        "Access-Control-Request-Method": "DELETE",
      },
    }), ENV, noFetch);
    assert.equal(response.status, 204);
    assert.equal(response.headers.get("Access-Control-Allow-Origin"), "*");
  });

  it("DELETE is not in Access-Control-Allow-Methods even though DELETE /v1/memory/:id exists", async () => {
    // 现状记录：corsHeaders() 只列 GET, POST, OPTIONS。浏览器对
    // DELETE /v1/memory/:id 做跨域预检时会被拒绝——App 是原生应用
    // 不走浏览器预检，所以线上不受影响；这是一处已知的不一致，
    // 不是“已支持 DELETE 跨域”的证明。改产品代码前先确认是否真
    // 需要浏览器跨域 DELETE。
    const response = await handleRequest(request("/v1/chat", {
      method: "OPTIONS",
      headers: { "Access-Control-Request-Method": "DELETE" },
    }), ENV, noFetch);
    const methods = response.headers.get("Access-Control-Allow-Methods") ?? "";
    assert.ok(!methods.includes("DELETE"), `Allow-Methods is currently: ${methods}`);
  });

  it("SSE chat responses carry no CORS headers (unlike JSON responses)", async () => {
    // 现状记录：handleChatStream 直接 new Response(stream)，没有拼
    // corsHeaders()。App 是原生应用不受影响；浏览器跨域读 SSE 流
    // 会被挡。这与上面 JSON 接口的行为不一致，记在这里，不断言为“应有”。
    const replyJson = JSON.stringify({ reply: "好。", actions: [] });
    const fetchFn = mockFetch(async () => {
      const stream = new ReadableStream<Uint8Array>({
        start(controller) {
          controller.enqueue(new TextEncoder().encode(
            `data: ${JSON.stringify({ choices: [{ delta: { content: replyJson } }] })}\n\n`,
          ));
          controller.enqueue(new TextEncoder().encode("data: [DONE]\n\n"));
          controller.close();
        },
      });
      return new Response(stream, {
        status: 200,
        headers: { "Content-Type": "text/event-stream" },
      });
    });
    const response = await handleRequest(request("/v1/chat", {
      method: "POST",
      headers: { ...authHeaders(), Accept: "text/event-stream" },
      body: JSON.stringify({ messages: [{ role: "user", content: "hi" }] }),
    }), ENV, fetchFn);
    assert.equal(response.status, 200);
    assert.match(response.headers.get("Content-Type") ?? "", /text\/event-stream/);
    assert.equal(response.headers.get("Access-Control-Allow-Origin"), null);
    await response.text();
  });

  // 3. sessionToken 死凭证：验证现状——Apple 登录发的 sessionToken
  //    调数据接口是 401。authorize() 只认静态钥匙、测试钥匙、设备
  //    钥匙，从不查 session: 前缀；这不是“应该通过”的测试。
  it("Apple sessionToken is rejected with 401 on data endpoints (dead credential)", async () => {
    const { sessionToken, store } = await mintSessionToken();
    assert.ok(sessionToken.length > 20);
    // The token is real: a session record exists in KV for its hash.
    assert.equal([...store.keys()].filter((k) => k.startsWith("session:")).length, 1);
    const headers = { Authorization: `Bearer ${sessionToken}` };
    for (const path of ["/v1/health", "/v1/signals", "/v1/memory"]) {
      const response = await handleRequest(
        request(path, { headers }), { ...ENV, SIGNALS_KV: memoryKV(store) }, noFetch);
      assert.equal(response.status, 401, `${path} must reject a sessionToken`);
      assert.deepEqual(await response.json(), { error: "unauthorized" });
    }
    const post = await handleRequest(request("/v1/memory", {
      method: "POST", headers,
      body: JSON.stringify({ kind: "fact", content: "x" }),
    }), { ...ENV, SIGNALS_KV: memoryKV(store) }, noFetch);
    assert.equal(post.status, 401);
    // Control: the static token still works against the same env.
    const control = await handleRequest(
      request("/v1/health", { headers: authHeaders() }),
      { ...ENV, SIGNALS_KV: memoryKV(store) }, noFetch);
    assert.equal(control.status, 200);
  });

  it("a forged session-shaped token is also 401 (no session lookup happens at all)", async () => {
    const fake = Buffer.from(crypto.getRandomValues(new Uint8Array(32))).toString("base64url");
    const response = await handleRequest(
      request("/v1/health", { headers: { Authorization: `Bearer ${fake}` } }),
      ENV, noFetch);
    assert.equal(response.status, 401);
  });

  // 4. 超 1000 key 分页：按真实 KV“单次 list 最多 1000 个 key、无
  //    cursor 就看不到后面的 key”的形状模拟。handler 只调一次
  //    list、从不跟 cursor，所以第一页之外的 key 对它是不可见的。
  it("GET /v1/signals with 1500 keys silently drops everything past the first 1000", async () => {
    const store = new Map<string, string>();
    for (let i = 0; i < 1500; i++) seedSignal(store, i);
    const env = { ...ENV, SIGNALS_KV: pagedKV(store) };
    const response = await handleRequest(
      request("/v1/signals", { headers: authHeaders() }), env, noFetch);
    assert.equal(response.status, 200);
    const body = await response.json() as { signals: { id: string }[] };
    const ids = body.signals.map((s) => s.id);
    // loadSignals sees only the first 1000 listed keys, then slices
    // the last MAX_SIGNALS (100) by createdAt: s0900..s0999.
    assert.equal(ids.length, 100);
    assert.equal(ids[0], "s0900");
    assert.equal(ids[99], "s0999");
    // The newest 500 signals are silently invisible — no error, no hint.
    assert.ok(!ids.includes("s1499"), "newest signal past page 1 must not appear");
    assert.ok(!ids.includes("s1000"), "first key past page 1 must not appear");
  });

  it("GET /v1/memory with 1200 entries silently drops everything past the first 1000", async () => {
    const store = new Map<string, string>();
    for (let i = 0; i < 1200; i++) seedMemory(store, i);
    const env = { ...ENV, SIGNALS_KV: pagedKV(store) };
    const response = await handleRequest(
      request("/v1/memory", { headers: authHeaders() }), env, noFetch);
    assert.equal(response.status, 200);
    const body = await response.json() as { entries: { id: string }[] };
    // loadMemory has no cap of its own: the 1000 here is purely the
    // list page size, and the newest 200 entries vanish without error.
    assert.equal(body.entries.length, 1000);
    assert.equal(body.entries[999]?.id, "m0999");
    assert.ok(!body.entries.some((e) => e.id === "m1199"));
  });

  it("POST /v1/signals full-replace leaves orphan keys past the first 1000", async () => {
    const store = new Map<string, string>();
    for (let i = 0; i < 1005; i++) seedSignal(store, i);
    const env = { ...ENV, SIGNALS_KV: pagedKV(store) };
    const post = await handleRequest(request("/v1/signals", {
      method: "POST", headers: authHeaders(),
      body: JSON.stringify({ signals: [{ id: "fresh", title: "新信号", type: "info" }] }),
    }), env, noFetch);
    assert.equal(post.status, 200);
    // Replace deletes only keys its one list call returns (s0000..s0999);
    // s1000..s1004 survive and reappear on the next read.
    const get = await handleRequest(
      request("/v1/signals", { headers: authHeaders() }), env, noFetch);
    const body = await get.json() as { signals: { id: string }[] };
    const ids = body.signals.map((s) => s.id).sort();
    assert.deepEqual(ids, ["fresh", "s1000", "s1001", "s1002", "s1003", "s1004"]);
  });

  // 5. /v1/auth/device 滥用：按现有代码的实际行为断言——没有任何
  //    限流，每次调用都发一把新钥匙。不要把下面读成“有限流”。
  it("minting tokens for 10 fresh devices in a row all succeed with distinct tokens", async () => {
    const store = new Map<string, string>();
    const env = { ...ENV, SIGNALS_KV: memoryKV(store) };
    const tokens = new Set<string>();
    for (let i = 0; i < 10; i++) {
      const response = await registerDevice(env, crypto.randomUUID());
      assert.equal(response.status, 200, `device ${i} must not be rate-limited`);
      assert.ok(!response.headers.get("Retry-After"), "no rate-limit signal is sent");
      const { token } = await response.json() as { token: string };
      assert.equal(token.length, 43);
      tokens.add(token);
      const health = await handleRequest(
        request("/v1/health", { headers: { Authorization: `Bearer ${token}` } }),
        env, noFetch);
      assert.equal(health.status, 200);
    }
    assert.equal(tokens.size, 10);
    assert.equal([...store.keys()].filter((k) => k.startsWith("device:")).length, 10);
    assert.equal([...store.keys()].filter((k) => k.startsWith("device-token:")).length, 10);
  });

  it("re-registering the same device 5 times in a row never hits a limit", async () => {
    const store = new Map<string, string>();
    const env = { ...ENV, SIGNALS_KV: memoryKV(store) };
    const deviceId = crypto.randomUUID();
    let lastToken = "";
    for (let i = 0; i < 5; i++) {
      const response = await registerDevice(env, deviceId);
      assert.equal(response.status, 200, `re-register ${i} must not be rate-limited`);
      lastToken = (await response.json() as { token: string }).token;
    }
    // Only one live token per device; the store holds no history of the
    // four rotated-out tokens.
    assert.equal([...store.keys()].filter((k) => k.startsWith("device-token:")).length, 1);
    const health = await handleRequest(
      request("/v1/health", { headers: { Authorization: `Bearer ${lastToken}` } }),
      env, noFetch);
    assert.equal(health.status, 200);
  });
});
