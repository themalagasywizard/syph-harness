// "ChatGPT subscription" provider: sign in with a ChatGPT Plus/Pro account through the same OAuth
// (PKCE) flow the Codex CLI uses, then call the ChatGPT Codex backend's Responses endpoint.
//
// This is tolerated by OpenAI but not an official API, so everything about it lives in this file:
// if the login or the backend is blocked or changes shape, only this provider fails, with a plain
// message, and every other provider keeps working.
import { createHash, randomBytes, randomUUID } from "node:crypto";
import { createServer, type Server } from "node:http";
import { chmodSync, existsSync, rmSync } from "node:fs";
import type { Home } from "../home.ts";
import type { ChatMessage, ToolCall } from "../types.ts";
import { readJson, readText, writeJson, writeText } from "../util.ts";
import { IDLE_MS, ProviderError, type CompletionRequest, type CompletionResult, type Transport } from "./client.ts";
import type { UsageMeter } from "./usage.ts";

// ---------- Constants (the Codex CLI's public OAuth client) ----------

export const CHATGPT_CLIENT_ID = "app_EMoamEEZ73f0CkXaXp7hrann";
const issuer = () => (process.env.SYPH_CHATGPT_ISSUER ?? "https://auth.openai.com").replace(/\/$/, "");
const callbackPort = () => Number(process.env.SYPH_CHATGPT_CALLBACK_PORT ?? 1455);
const redirectUri = () => `http://localhost:${callbackPort()}/auth/callback`;
/** The Codex CLI version Syph presents as; the backend hides newer models (Terra needs 0.159+) from older ones. */
const CODEX_CLIENT_VERSION = "0.160.0";
export const CHATGPT_BASE_URL = "https://chatgpt.com/backend-api/codex";

/** Where the tokens live: under secrets/, which the agent's file tools can't read or change. */
const AUTH_FILE = "secrets/chatgpt-auth.json";
const LIMITS_FILE = "cache/chatgpt-limits.json";
const INSTRUCTIONS_FILE = "cache/chatgpt-codex-instructions.md";

/**
 * Models a ChatGPT Plus/Pro plan can use through Codex. The backend's own model list is read when
 * it answers (see listChatGptModels); this list stands in when it doesn't.
 */
export const CHATGPT_MODELS = [
  // Current Codex models for ChatGPT sign-in (openai.com/index/introducing-gpt-6-2-astra-sol,
  // learn.chatgpt.com/docs/models). Astra is the frontier model, Sol the everyday one, Terra the fast
  // one for vision and computer use, Luna the cheapest. gpt-5.4 and gpt-5.3-codex are retired there.
  { id: "gpt-6.2-astra", label: "GPT-6.2 Astra", contextWindow: 272_000 },
  { id: "gpt-6.2-sol", label: "GPT-6.2 Sol", contextWindow: 500_000 },
  { id: "gpt-6.1-terra", label: "GPT-6.1 Terra", contextWindow: 272_000 },
  { id: "gpt-6-luna", label: "GPT-6 Luna", contextWindow: 272_000 },
  { id: "gpt-6.1-sol", label: "GPT-6.1 Sol", contextWindow: 272_000 },
  { id: "gpt-6-astra", label: "GPT-6 Astra", contextWindow: 272_000 },
  { id: "gpt-5.6", label: "GPT-5.6", contextWindow: 272_000 },
];
export const CHATGPT_DEFAULT = "chatgpt:gpt-6.2-sol";

// ---------- Stored sign-in ----------

export interface ChatGptAuth {
  access: string;
  refresh: string;
  /** Access token expiry, epoch ms. */
  expires: number;
  accountId: string;
  email?: string;
  plan?: string;
}

export interface ChatGptStatus {
  connected: boolean;
  email?: string;
  plan?: string;
  /** A sign-in is waiting for the browser to come back. */
  pending?: boolean;
  /** The local callback port was busy: paste the address the browser ends on instead. */
  manual?: boolean;
  authUrl?: string;
  error?: string;
}

export function readChatGptAuth(home: Home): ChatGptAuth | null {
  const a = readJson<ChatGptAuth | null>(home.path(AUTH_FILE), null);
  return a?.access && a.refresh && a.accountId ? a : null;
}

function saveAuth(home: Home, auth: ChatGptAuth) {
  writeJson(home.path(AUTH_FILE), auth);
  try {
    chmodSync(home.path(AUTH_FILE), 0o600);
  } catch {
    /* Windows */
  }
}

export function clearChatGptAuth(home: Home) {
  if (existsSync(home.path(AUTH_FILE))) rmSync(home.path(AUTH_FILE));
}

export const hasChatGptAuth = (home: Home) => !!readChatGptAuth(home);

/** The claims of a JWT, without checking the signature (OpenAI checks it; we only read our own token). */
export function decodeJwt(token: string): Record<string, any> | null {
  try {
    const part = token.split(".")[1];
    return JSON.parse(Buffer.from(part.replace(/-/g, "+").replace(/_/g, "/"), "base64").toString("utf8"));
  } catch {
    return null;
  }
}

/** Build the stored sign-in from a token answer: the account id, email and plan are in the tokens. */
export function authFromTokens(t: { access_token: string; refresh_token: string; id_token?: string; expires_in?: number }, now = Date.now()): ChatGptAuth {
  const access = decodeJwt(t.access_token) ?? {};
  const id = t.id_token ? decodeJwt(t.id_token) ?? {} : {};
  const claims = access["https://api.openai.com/auth"] ?? id["https://api.openai.com/auth"] ?? {};
  const accountId = claims.chatgpt_account_id ?? id.chatgpt_account_id ?? access.chatgpt_account_id;
  if (!accountId) throw new ProviderError("ChatGPT signed in, but the account has no ChatGPT workspace. Use an account with a Plus or Pro plan.", 403);
  const expires = t.expires_in ? now + t.expires_in * 1000 : typeof access.exp === "number" ? access.exp * 1000 : now + 3600_000;
  return {
    access: t.access_token,
    refresh: t.refresh_token,
    expires,
    accountId: String(accountId),
    email: id.email ?? access["https://api.openai.com/profile"]?.email,
    plan: claims.chatgpt_plan_type,
  };
}

async function tokenRequest(params: Record<string, string>): Promise<ChatGptAuth> {
  let res: Response;
  try {
    res = await fetch(`${issuer()}/oauth/token`, {
      method: "POST",
      headers: { "content-type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams({ client_id: CHATGPT_CLIENT_ID, ...params }).toString(),
      signal: AbortSignal.timeout(20_000),
    });
  } catch {
    throw new ProviderError("Couldn't reach auth.openai.com. Check your connection.", undefined, true);
  }
  const text = await res.text().catch(() => "");
  if (!res.ok) {
    let msg = text.slice(0, 300);
    try {
      const j = JSON.parse(text);
      msg = j.error_description ?? j.error?.message ?? j.error ?? msg;
    } catch {
      /* not JSON (a block page, for example) */
    }
    throw new ProviderError(`ChatGPT sign-in failed (${res.status}): ${msg}`, res.status);
  }
  return authFromTokens(JSON.parse(text));
}

let refreshing: Promise<ChatGptAuth> | null = null;

/** A usable sign-in, refreshed when it is about to expire (one refresh at a time). */
export async function chatGptAuth(home: Home, force = false): Promise<ChatGptAuth> {
  const auth = readChatGptAuth(home);
  if (!auth) throw new ProviderError("Not signed in to ChatGPT. Sign in under Settings → Model providers → ChatGPT.", 401);
  if (!force && auth.expires - Date.now() > 60_000) return auth;
  refreshing ??= tokenRequest({ grant_type: "refresh_token", refresh_token: auth.refresh, scope: "openid profile email" })
    .then((next) => {
      // A refresh answer may leave out the refresh token or the email: keep the old ones.
      const merged = { ...auth, ...next, refresh: next.refresh || auth.refresh, email: next.email ?? auth.email, plan: next.plan ?? auth.plan };
      saveAuth(home, merged);
      return merged;
    })
    .catch((e) => {
      if (e instanceof ProviderError && (e.status === 400 || e.status === 401)) throw new ProviderError("Your ChatGPT sign-in has expired. Sign in again under Settings → Model providers → ChatGPT.", 401);
      throw e;
    })
    .finally(() => (refreshing = null));
  return refreshing;
}

// ---------- Sign-in flow (OAuth 2 with PKCE, callback on localhost:1455 like the Codex CLI) ----------

const b64url = (b: Buffer) => b.toString("base64").replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");

export function pkce() {
  const verifier = b64url(randomBytes(32));
  return { verifier, challenge: b64url(createHash("sha256").update(verifier).digest()) };
}

export function authorizeUrl(state: string, challenge: string) {
  const q = new URLSearchParams({
    response_type: "code",
    client_id: CHATGPT_CLIENT_ID,
    redirect_uri: redirectUri(),
    scope: "openid profile email offline_access",
    code_challenge: challenge,
    code_challenge_method: "S256",
    id_token_add_organizations: "true",
    codex_cli_simplified_flow: "true",
    state,
    originator: "codex_cli_rs",
  });
  return `${issuer()}/oauth/authorize?${q}`;
}

interface Login {
  state: string;
  verifier: string;
  url: string;
  server?: Server;
  manual: boolean;
  error?: string;
  timer: ReturnType<typeof setTimeout>;
}
let login: Login | null = null;

function endLogin() {
  if (!login) return;
  clearTimeout(login.timer);
  login.server?.close();
  login = null;
}

const page = (title: string, text: string) =>
  `<!doctype html><meta charset="utf-8"><title>${title}</title><body style="font:16px system-ui;display:grid;place-items:center;height:90vh;margin:0;background:#111;color:#eee"><div style="text-align:center"><h2>${title}</h2><p>${text}</p></div>`;

async function finish(home: Home, code: string, state: string | null) {
  const cur = login;
  if (!cur) throw new ProviderError("No ChatGPT sign-in is in progress. Start again from Settings.", 400);
  if (state !== null && state !== cur.state) throw new ProviderError("That sign-in link is from an older attempt. Start again from Settings.", 400);
  const auth = await tokenRequest({ grant_type: "authorization_code", code, code_verifier: cur.verifier, redirect_uri: redirectUri() });
  saveAuth(home, auth);
  endLogin();
  return auth;
}

/**
 * Start a sign-in: returns the address to open in the browser. A small server on localhost:1455
 * catches the browser coming back. If that port is taken (the Codex CLI may be signing in), the
 * user pastes the address the browser lands on into Settings instead.
 */
export async function startChatGptLogin(home: Home): Promise<ChatGptStatus> {
  endLogin();
  const { verifier, challenge } = pkce();
  const state = b64url(randomBytes(16));
  const url = authorizeUrl(state, challenge);
  const cur: Login = { state, verifier, url, manual: false, timer: setTimeout(endLogin, 10 * 60_000) };
  login = cur;
  const server = createServer(async (req, res) => {
    const u = new URL(req.url ?? "/", `http://localhost:${callbackPort()}`);
    if (u.pathname !== "/auth/callback") {
      res.writeHead(404).end();
      return;
    }
    res.setHeader("content-type", "text/html; charset=utf-8");
    const err = u.searchParams.get("error");
    const code = u.searchParams.get("code");
    if (err || !code) {
      cur.error = `ChatGPT sign-in was not completed: ${u.searchParams.get("error_description") ?? err ?? "no code returned"}`;
      res.end(page("Sign-in not completed", "You can close this tab and try again from Syph's Settings."));
      return;
    }
    try {
      await finish(home, code, u.searchParams.get("state"));
      res.end(page("Signed in to ChatGPT", "You can close this tab and go back to Syph."));
    } catch (e) {
      cur.error = (e as Error).message;
      res.end(page("Sign-in failed", (e as Error).message.replace(/</g, "&lt;")));
    }
  });
  await new Promise<void>((resolve) => {
    server.once("error", () => {
      cur.manual = true;
      resolve();
    });
    server.listen(callbackPort(), "127.0.0.1", () => {
      cur.server = server;
      resolve();
    });
  });
  return chatGptStatus(home);
}

/** Finish a sign-in by hand from the address the browser ended on (or just the code in it). */
export async function completeChatGptLogin(home: Home, pasted: string): Promise<ChatGptStatus> {
  const raw = pasted.trim();
  let code = raw;
  let state: string | null = null;
  if (/^https?:\/\//.test(raw) || raw.includes("code=")) {
    const u = new URL(raw.includes("://") ? raw : `http://x/?${raw.replace(/^\?/, "")}`);
    code = u.searchParams.get("code") ?? "";
    state = u.searchParams.get("state");
  }
  if (!code) throw new ProviderError("That address has no sign-in code in it. Copy the whole address from the browser's address bar.", 400);
  await finish(home, code, state);
  return chatGptStatus(home);
}

export function cancelChatGptLogin() {
  endLogin();
}

export function chatGptStatus(home: Home): ChatGptStatus {
  const auth = readChatGptAuth(home);
  return {
    connected: !!auth,
    email: auth?.email,
    plan: auth?.plan,
    ...(login ? { pending: true, manual: login.manual, authUrl: login.url, error: login.error } : {}),
  };
}

// ---------- Requests: chat messages → Responses API ----------

/** Chat-format history as Responses "input" items. System text is returned separately. */
export function toResponsesInput(messages: ChatMessage[]): { system: string; input: unknown[] } {
  const system: string[] = [];
  const input: unknown[] = [];
  for (const m of messages) {
    if (m.role === "system") {
      if (m.content) system.push(m.content);
    } else if (m.role === "user") {
      const content: unknown[] = [];
      if (m.content) content.push({ type: "input_text", text: m.content });
      for (const url of m.images ?? []) content.push({ type: "input_image", image_url: url });
      if (content.length) input.push({ type: "message", role: "user", content });
    } else if (m.role === "assistant") {
      if (m.content) input.push({ type: "message", role: "assistant", content: [{ type: "output_text", text: m.content }] });
      for (const c of m.tool_calls ?? []) input.push({ type: "function_call", call_id: c.id, name: c.function.name, arguments: c.function.arguments || "{}" });
    } else if (m.role === "tool") {
      input.push({ type: "function_call_output", call_id: m.tool_call_id, output: m.content ?? "" });
    }
  }
  return { system: system.join("\n\n"), input };
}

/** Syph's effort levels in the backend's terms: GPT-6.x takes up to max, recent GPT-5.x up to xhigh. */
export function codexEffort(effort: string | undefined, model: string): string | undefined {
  if (!effort || effort === "auto") return undefined;
  if (/^gpt-([6-9]|\d{2,})/.test(model)) return effort === "minimal" ? "low" : effort;
  if (effort === "xhigh" || effort === "max") return /codex-max|gpt-5\.[2-9]/.test(model) ? "xhigh" : "high";
  return effort === "minimal" ? "low" : effort;
}

export function buildCodexBody(req: CompletionRequest, instructions: string | null) {
  const { system, input } = toResponsesInput(req.messages);
  const effort = codexEffort(req.effort, req.model);
  // With the official instructions required, Syph's own system prompt goes first in the input as a
  // developer message, which the model follows the same way.
  const items = instructions !== null && system ? [{ type: "message", role: "developer", content: [{ type: "input_text", text: system }] }, ...input] : input;
  let instr = instructions ?? system;
  if (req.jsonMode) instr += "\n\nReply with a single JSON object and nothing else.";
  return {
    model: req.model,
    instructions: instr || "You are a helpful assistant.",
    input: items,
    tools: (req.tools ?? []).map((t) => ({ type: "function", name: t.function.name, description: t.function.description, parameters: t.function.parameters, strict: false })),
    tool_choice: req.toolChoice ?? "auto",
    parallel_tool_calls: true,
    reasoning: { ...(effort ? { effort } : {}), summary: "auto" },
    store: false,
    stream: true,
    include: ["reasoning.encrypted_content"],
  };
}

// The backend has at times accepted only the Codex CLI's own instructions. When it says so, fetch
// them once from the open-source Codex repository, cache them, and send Syph's prompt as a developer message.
let needsOfficial = false;
async function officialInstructions(home: Home, model: string): Promise<string> {
  const cached = readText(home.path(INSTRUCTIONS_FILE));
  if (cached) return cached;
  const file = /codex/.test(model) ? "gpt_5_codex_prompt.md" : "prompt.md";
  for (const name of [file, "prompt.md"]) {
    const res = await fetch(`https://raw.githubusercontent.com/openai/codex/main/codex-rs/core/${name}`, { signal: AbortSignal.timeout(10_000) }).catch(() => null);
    if (res?.ok) {
      const text = await res.text();
      if (text.trim()) {
        writeText(home.path(INSTRUCTIONS_FILE), text);
        return text;
      }
    }
  }
  throw new ProviderError("ChatGPT asked for the Codex CLI's instructions and they couldn't be downloaded from github.com. Try again later.", 400);
}

/** The limit headers on each answer ("x-codex-primary-used-percent" …), kept for the usage card. */
export function limitsFromHeaders(h: Headers, now = Date.now()): UsageMeter[] {
  const meters: UsageMeter[] = [];
  for (const [kind, fallback] of [["primary", "5-hour window"], ["secondary", "Weekly"]] as const) {
    const used = Number(h.get(`x-codex-${kind}-used-percent`));
    if (!h.has(`x-codex-${kind}-used-percent`) || !Number.isFinite(used)) continue;
    const mins = Number(h.get(`x-codex-${kind}-window-minutes`));
    const after = Number(h.get(`x-codex-${kind}-reset-after-seconds`));
    const label = Number.isFinite(mins) && mins > 0 ? windowLabel(mins) : fallback;
    meters.push({ label, used: Math.max(0, Math.min(100, used)), total: 100, unit: "percent", ...(Number.isFinite(after) && after >= 0 ? { resetsAt: now + after * 1000 } : {}) });
  }
  return meters;
}

const windowLabel = (mins: number) => (mins >= 7 * 1440 - 60 ? "Weekly" : mins >= 1440 ? `${Math.round(mins / 1440)}-day window` : `${Math.round(mins / 60)}-hour window`);

export function chatGptLimits(home: Home): { meters: UsageMeter[]; checkedAt: number } | null {
  return readJson<{ meters: UsageMeter[]; checkedAt: number } | null>(home.path(LIMITS_FILE), null);
}

/** A failed answer as a ProviderError with a message a person can act on. */
async function codexError(res: Response): Promise<ProviderError> {
  const text = await res.text().catch(() => "");
  let j: any = null;
  try {
    j = JSON.parse(text);
  } catch {
    /* not JSON */
  }
  const err = j?.error ?? j?.detail ?? j;
  const msg = typeof err === "string" ? err : err?.message ?? text.slice(0, 300);
  const type = String(err?.type ?? err?.code ?? "");
  if (res.status === 429 && /usage_limit|usage limit/i.test(type + msg)) {
    const secs = Number(err?.resets_in_seconds);
    const when = Number.isFinite(secs) && secs > 0 ? ` It resets in about ${secs >= 3600 ? `${Math.round(secs / 3600)}h` : `${Math.max(1, Math.round(secs / 60))}m`}.` : "";
    return new ProviderError(`ChatGPT usage limit reached for your plan.${when}`, 429, false);
  }
  if (res.status === 403 || /cloudflare|<html/i.test(text)) return new ProviderError(`ChatGPT refused the request (${res.status}). OpenAI may be blocking third-party apps right now; other providers still work. ${typeof msg === "string" && !/<html/i.test(msg) ? msg : ""}`.trim(), res.status, false);
  return new ProviderError(`ChatGPT ${res.status}: ${msg}`, res.status, res.status === 429 || res.status >= 500);
}

/** One streamed call to the Codex backend. */
async function codexOnce(home: Home, req: CompletionRequest, signal: AbortSignal, poke: () => void): Promise<CompletionResult> {
  let auth = await chatGptAuth(home);
  const sessionId = randomUUID();
  let instructions = needsOfficial ? await officialInstructions(home, req.model) : null;
  for (let attempt = 0; ; attempt++) {
    const res = await fetch(`${req.baseUrl.replace(/\/$/, "")}/responses`, {
      method: "POST",
      headers: {
        "content-type": "application/json",
        accept: "text/event-stream",
        authorization: `Bearer ${auth.access}`,
        "chatgpt-account-id": auth.accountId,
        "OpenAI-Beta": "responses=experimental",
        originator: "codex_cli_rs",
        session_id: sessionId,
      },
      body: JSON.stringify(buildCodexBody(req, instructions)),
      signal,
    });
    if (res.ok && res.body) {
      const meters = limitsFromHeaders(res.headers);
      if (meters.length) writeJson(home.path(LIMITS_FILE), { meters, checkedAt: Date.now() });
      return readCodexStream(res.body as unknown as AsyncIterable<Uint8Array>, req, poke);
    }
    if (attempt >= 2) throw await codexError(res);
    if (res.status === 401) {
      auth = await chatGptAuth(home, true); // an access token revoked early: refresh once and retry
      continue;
    }
    if (res.status === 400 && instructions === null) {
      const text = await res.clone().text().catch(() => "");
      if (/instructions/i.test(text)) {
        needsOfficial = true;
        instructions = await officialInstructions(home, req.model);
        continue;
      }
    }
    throw await codexError(res);
  }
}

/** Read the Responses event stream into a chat completion result. */
export async function readCodexStream(body: AsyncIterable<Uint8Array>, req: Pick<CompletionRequest, "onToken">, poke: () => void = () => {}): Promise<CompletionResult> {
  let content = "";
  let reasoning = "";
  const calls: ToolCall[] = [];
  const partial = new Map<string, ToolCall>();
  let promptTokens = 0, completionTokens = 0, cachedTokens = 0, finishReason: string | undefined;
  const decoder = new TextDecoder();
  let buf = "";
  const handle = (json: any) => {
    switch (json.type) {
      case "response.output_text.delta":
        if (json.delta) {
          content += json.delta;
          req.onToken?.(json.delta);
        }
        break;
      case "response.reasoning_summary_text.delta":
        if (json.delta) reasoning += json.delta;
        break;
      case "response.reasoning_summary_part.done":
        if (reasoning && !reasoning.endsWith("\n\n")) reasoning += "\n\n";
        break;
      case "response.output_item.added":
        if (json.item?.type === "function_call") partial.set(json.item.id ?? json.item.call_id, { id: json.item.call_id, type: "function", function: { name: json.item.name ?? "", arguments: json.item.arguments ?? "" } });
        break;
      case "response.function_call_arguments.delta": {
        const c = partial.get(json.item_id);
        if (c) c.function.arguments += json.delta ?? "";
        break;
      }
      case "response.output_item.done":
        if (json.item?.type === "function_call") {
          const it = json.item;
          calls.push({ id: it.call_id, type: "function", function: { name: it.name, arguments: it.arguments || partial.get(it.id ?? it.call_id)?.function.arguments || "{}" } });
          partial.delete(it.id ?? it.call_id);
        }
        break;
      case "response.completed":
      case "response.incomplete": {
        const r = json.response ?? {};
        promptTokens = r.usage?.input_tokens ?? promptTokens;
        completionTokens = r.usage?.output_tokens ?? completionTokens;
        cachedTokens = r.usage?.input_tokens_details?.cached_tokens ?? cachedTokens;
        finishReason = json.type === "response.incomplete" ? "length" : calls.length ? "tool_calls" : "stop";
        break;
      }
      case "response.failed":
      case "error": {
        const e = json.response?.error ?? json.error ?? json;
        const msg = e?.message ?? JSON.stringify(e).slice(0, 300);
        throw new ProviderError(`ChatGPT: ${msg}`, /usage_limit|rate_limit/.test(String(e?.code ?? e?.type)) ? 429 : undefined, false);
      }
    }
  };
  for await (const chunk of body) {
    poke();
    buf += decoder.decode(chunk, { stream: true });
    let nl: number;
    while ((nl = buf.indexOf("\n")) >= 0) {
      const line = buf.slice(0, nl).trim();
      buf = buf.slice(nl + 1);
      if (!line.startsWith("data:")) continue;
      const data = line.slice(5).trim();
      if (!data || data === "[DONE]") continue;
      let json: any;
      try {
        json = JSON.parse(data);
      } catch {
        continue;
      }
      handle(json);
    }
  }
  // Calls that were started but never closed (a cut stream) still count.
  for (const c of partial.values()) if (c.function.name) calls.push({ ...c, function: { ...c.function, arguments: c.function.arguments || "{}" } });
  return { content, toolCalls: calls, promptTokens, completionTokens, cachedTokens, costUsd: 0, finishReason, ...(reasoning.trim() ? { reasoning: reasoning.trim() } : {}) };
}

/** The transport for "chatgpt:" models: retries, idle timeout and token refresh, like httpTransport. */
export function chatGptTransport(home: Home): Transport {
  return async (req) => {
    let lastErr: unknown;
    for (let attempt = 0; attempt < 3; attempt++) {
      const idle = new AbortController();
      let timer: ReturnType<typeof setTimeout> | undefined;
      const poke = () => {
        clearTimeout(timer);
        timer = setTimeout(() => idle.abort(), IDLE_MS);
      };
      poke();
      const signal = req.signal ? AbortSignal.any([req.signal, idle.signal]) : idle.signal;
      try {
        return await codexOnce(home, req, signal, poke);
      } catch (e) {
        lastErr = idle.signal.aborted && !req.signal?.aborted ? new ProviderError(`${req.model} sent nothing for ${IDLE_MS / 60_000} minutes, so the request was stopped.`, undefined, true) : e;
        if (!(lastErr instanceof ProviderError) || !lastErr.retryable || req.signal?.aborted) throw lastErr;
        await new Promise((r) => setTimeout(r, 800 * 2 ** attempt));
      } finally {
        clearTimeout(timer);
      }
    }
    throw lastErr;
  };
}

/** The models this account can use: the backend's list when it answers, otherwise the known ones. */
export async function listChatGptModels(home: Home, baseUrl: string): Promise<{ id: string; label: string; contextWindow?: number }[]> {
  const out = CHATGPT_MODELS.map((m) => ({ ...m }));
  try {
    const auth = await chatGptAuth(home);
    const res = await fetch(`${baseUrl.replace(/\/$/, "")}/models?client_version=${CODEX_CLIENT_VERSION}`, {
      headers: { authorization: `Bearer ${auth.access}`, "chatgpt-account-id": auth.accountId, originator: "codex_cli_rs" },
      signal: AbortSignal.timeout(4000),
    });
    if (!res.ok) return out;
    const j: any = await res.json().catch(() => ({}));
    const listed: any[] = j?.models ?? j?.data ?? [];
    for (const m of listed) {
      const id = String(m?.slug ?? m?.id ?? "");
      if (!id || out.some((x) => x.id === id) || m?.visibility === "hide") continue;
      out.push({ id, label: (m?.display_name ?? id.replace(/^gpt-/, "GPT-").replace(/-codex/, " Codex").replace(/-(astra|sol|terra|luna)\b/, (x) => ` ${x[1].toUpperCase()}${x.slice(2)}`).replace(/-(max|mini)$/, (s) => ` ${s[1].toUpperCase()}${s.slice(2)}`)).replace(/-(astra|sol|terra|luna)\b/gi, (x: string) => ` ${x[1].toUpperCase()}${x.slice(2).toLowerCase()}`), contextWindow: m?.context_window ?? 272_000 });
    }
  } catch {
    /* not signed in or the list isn't there: the known models stand */
  }
  return out;
}
