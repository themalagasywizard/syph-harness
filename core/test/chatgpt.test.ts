import { test } from "node:test";
import assert from "node:assert/strict";
import { createServer } from "node:http";
import { complete } from "../src/providers/llm.ts";
import { getProfile, listModels, resolveModel } from "../src/providers/models.ts";
import { authFromTokens, codexEffort, authorizeUrl, buildCodexBody, chatGptLimits, chatGptStatus, completeChatGptLogin, CHATGPT_DEFAULT, pkce, startChatGptLogin, toResponsesInput } from "../src/providers/chatgpt.ts";
import { tempHome } from "./helpers.ts";

const jwt = (claims: Record<string, unknown>) => `x.${Buffer.from(JSON.stringify(claims)).toString("base64url")}.sig`;
const access = (exp = Math.floor(Date.now() / 1000) + 3600) => jwt({ exp, "https://api.openai.com/auth": { chatgpt_account_id: "acct_123", chatgpt_plan_type: "plus" } });

/** A stand-in for auth.openai.com (/oauth/token) and chatgpt.com/backend-api/codex (/responses). */
async function fakeOpenAI(opts: { failFirst?: number; rejectInstructions?: boolean } = {}) {
  const tokenBodies: URLSearchParams[] = [];
  const bodies: any[] = [];
  const headers: Record<string, string | string[] | undefined>[] = [];
  let failures = opts.failFirst ?? 0;
  const srv = createServer((req, res) => {
    let raw = "";
    req.on("data", (c) => (raw += c));
    req.on("end", () => {
      if (req.url === "/oauth/token") {
        tokenBodies.push(new URLSearchParams(raw));
        res.setHeader("content-type", "application/json");
        return res.end(JSON.stringify({ access_token: access(), refresh_token: "rt_new", id_token: jwt({ email: "me@example.com" }), expires_in: 3600 }));
      }
      if (req.url?.startsWith("/codex/models")) return res.writeHead(404).end();
      if (req.url === "/codex/responses") {
        const body = JSON.parse(raw);
        bodies.push(body);
        headers.push(req.headers);
        if (failures > 0) {
          failures--;
          return res.writeHead(401).end(JSON.stringify({ error: { message: "token expired" } }));
        }
        res.setHeader("content-type", "text/event-stream");
        res.setHeader("x-codex-primary-used-percent", "12");
        res.setHeader("x-codex-primary-window-minutes", "300");
        res.setHeader("x-codex-secondary-used-percent", "40");
        res.setHeader("x-codex-secondary-window-minutes", "10080");
        const events = [
          { type: "response.reasoning_summary_text.delta", delta: "Reading the file." },
          { type: "response.output_text.delta", delta: "Let me " },
          { type: "response.output_text.delta", delta: "check." },
          { type: "response.output_item.added", item: { type: "function_call", id: "fc_1", call_id: "call_abc", name: "read_file", arguments: "" } },
          { type: "response.function_call_arguments.delta", item_id: "fc_1", delta: '{"path":' },
          { type: "response.function_call_arguments.delta", item_id: "fc_1", delta: '"a.txt"}' },
          { type: "response.output_item.done", item: { type: "function_call", id: "fc_1", call_id: "call_abc", name: "read_file", arguments: '{"path":"a.txt"}' } },
          { type: "response.completed", response: { usage: { input_tokens: 30, output_tokens: 9, input_tokens_details: { cached_tokens: 10 } } } },
        ];
        for (const e of events) res.write(`event: ${e.type}\ndata: ${JSON.stringify(e)}\n\n`);
        return res.end();
      }
      res.writeHead(404).end();
    });
  });
  await new Promise<void>((r) => srv.listen(0, r));
  const origin = `http://127.0.0.1:${(srv.address() as any).port}`;
  process.env.SYPH_CHATGPT_ISSUER = origin;
  return { srv, origin, bodies, headers, tokenBodies };
}

test("ChatGPT is a built-in provider with no API key, and needs a sign-in to be used", () => {
  const home = tempHome({ providers: [{ name: "openrouter", baseUrl: "https://openrouter.ai/api/v1", apiKeyEnv: "OPENROUTER_API_KEY" }] });
  assert.deepEqual(home.config().providers.find((p) => p.name === "chatgpt"), { name: "chatgpt", baseUrl: "https://chatgpt.com/backend-api/codex" });
  assert.throws(() => resolveModel(CHATGPT_DEFAULT, home), /Sign in/);
  assert.equal(getProfile(home, CHATGPT_DEFAULT).contextWindow, 500_000, "Sol gets its 500K Codex window");
  assert.equal(chatGptStatus(home).connected, false);
});

test("the authorize address is the Codex CLI's PKCE flow", () => {
  const { verifier, challenge } = pkce();
  assert.ok(verifier.length >= 43 && !/[+/=]/.test(verifier + challenge));
  const u = new URL(authorizeUrl("st", challenge));
  assert.equal(u.searchParams.get("client_id"), "app_EMoamEEZ73f0CkXaXp7hrann");
  assert.equal(u.searchParams.get("code_challenge_method"), "S256");
  assert.equal(u.searchParams.get("redirect_uri"), "http://localhost:1455/auth/callback");
  assert.match(u.searchParams.get("scope")!, /offline_access/);
});

test("the account id, plan and email are read from the tokens", () => {
  const a = authFromTokens({ access_token: access(), refresh_token: "rt", id_token: jwt({ email: "me@example.com" }) });
  assert.equal(a.accountId, "acct_123");
  assert.equal(a.plan, "plus");
  assert.equal(a.email, "me@example.com");
  assert.throws(() => authFromTokens({ access_token: jwt({}), refresh_token: "rt" }), /Plus or Pro/);
});

test("chat history becomes Responses input, with tool calls and results paired", () => {
  const { system, input } = toResponsesInput([
    { role: "system", content: "Be brief." },
    { role: "user", content: "hi", images: ["data:image/png;base64,AA"] },
    { role: "assistant", content: null, tool_calls: [{ id: "c1", type: "function", function: { name: "ls", arguments: "" } }] },
    { role: "tool", tool_call_id: "c1", content: "a.txt" },
  ]);
  assert.equal(system, "Be brief.");
  assert.deepEqual(input, [
    { type: "message", role: "user", content: [{ type: "input_text", text: "hi" }, { type: "input_image", image_url: "data:image/png;base64,AA" }] },
    { type: "function_call", call_id: "c1", name: "ls", arguments: "{}" },
    { type: "function_call_output", call_id: "c1", output: "a.txt" },
  ]);
  const body = buildCodexBody({ baseUrl: "", model: "gpt-6.2-astra", messages: [{ role: "system", content: "S" }, { role: "user", content: "u" }], effort: "high" }, "OFFICIAL");
  assert.equal(body.instructions, "OFFICIAL");
  assert.equal((body.input[0] as any).role, "developer", "Syph's prompt moves into a developer message");
  assert.equal(body.store, false);
  assert.deepEqual(body.reasoning, { effort: "high", summary: "auto" });
  assert.equal(codexEffort("max", "gpt-6.2-astra"), "max", "GPT-6.x takes max");
  assert.equal(codexEffort("max", "gpt-5.1-codex-mini"), "high");
});

test("a sign-in pasted by hand is exchanged for tokens and stored outside the agent's reach", async () => {
  const { srv, tokenBodies } = await fakeOpenAI();
  const blocker = createServer().listen(0, "127.0.0.1");
  await new Promise((r) => blocker.once("listening", r));
  process.env.SYPH_CHATGPT_CALLBACK_PORT = String((blocker.address() as any).port); // taken, so manual
  const home = tempHome();
  try {
    const s = await startChatGptLogin(home);
    assert.equal(s.pending, true);
    assert.equal(s.manual, true);
    const state = new URL(s.authUrl!).searchParams.get("state");
    await assert.rejects(completeChatGptLogin(home, "http://localhost/auth/callback?code=abc&state=wrong"), /older attempt/);
    const done = await completeChatGptLogin(home, `http://localhost/auth/callback?code=abc&state=${state}`);
    assert.equal(done.connected, true);
    assert.equal(done.pending, undefined);
    assert.equal(done.email, "me@example.com");
    assert.equal(tokenBodies[0].get("grant_type"), "authorization_code");
    assert.equal(tokenBodies[0].get("code"), "abc");
    assert.ok(tokenBodies[0].get("code_verifier"));
    assert.equal(home.isEvolvable("secrets/chatgpt-auth.json"), false);
  } finally {
    srv.close();
    blocker.close();
    delete process.env.SYPH_CHATGPT_CALLBACK_PORT;
  }
});

test("ChatGPT calls stream text, thinking and tool calls, refresh a rejected token, and record plan limits", async () => {
  const { srv, origin, bodies, headers, tokenBodies } = await fakeOpenAI({ failFirst: 1 });
  const home = tempHome({ providers: [{ name: "chatgpt", baseUrl: `${origin}/codex` }] });
  const { writeJson } = await import("../src/util.ts");
  writeJson(home.path("secrets/chatgpt-auth.json"), { access: "old", refresh: "rt_old", expires: Date.now() + 3600_000, accountId: "acct_123" });
  try {
    const tokens: string[] = [];
    const tools = [{ name: "read_file", description: "Read a file", parameters: { type: "object", properties: { path: { type: "string" } } } }];
    const res = await complete(home, { model: CHATGPT_DEFAULT, messages: [{ role: "system", content: "You are Syph." }, { role: "user", content: "read a.txt" }], tools, onToken: (t) => tokens.push(t) });
    assert.equal(res.content, "Let me check.");
    assert.equal(tokens.join(""), "Let me check.");
    assert.equal(res.reasoning, "Reading the file.");
    assert.deepEqual(res.toolCalls, [{ id: "call_abc", type: "function", function: { name: "read_file", arguments: '{"path":"a.txt"}' } }]);
    assert.equal(res.promptTokens, 30);
    assert.equal(res.cachedTokens, 10);
    assert.equal(res.costUsd, 0, "a subscription doesn't count against the daily budget");
    assert.equal(tokenBodies[0].get("grant_type"), "refresh_token");
    assert.equal(tokenBodies[0].get("refresh_token"), "rt_old");
    assert.equal(headers[0].authorization, "Bearer old");
    assert.match(String(headers[1].authorization), /^Bearer x\./, "retried with the refreshed token");
    assert.equal(headers[1]["chatgpt-account-id"], "acct_123");
    const b = bodies[1];
    assert.equal(b.model, "gpt-6.2-sol");
    assert.equal(b.instructions, "You are Syph.");
    assert.equal(b.store, false);
    assert.equal(b.tools[0].name, "read_file");
    assert.equal(b.temperature, undefined);
    const limits = chatGptLimits(home)!;
    assert.deepEqual(limits.meters.map((m) => [m.label, m.used]), [["5-hour window", 12], ["Weekly", 40]]);
    const models = await listModels(home);
    assert.ok(models.some((m) => m.ref === "chatgpt:gpt-6.2-astra" && m.provider === "chatgpt"));
  } finally {
    srv.close();
  }
});
