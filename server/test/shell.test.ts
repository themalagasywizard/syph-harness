// The Mac app's channel to the engine (server/src/shell.ts): the engine asks the window for the
// in-app browser and the folder picker over server-sent events, and the window answers over POST.
import assert from "node:assert/strict";
import { request, type IncomingMessage } from "node:http";
import { mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { after, before, test } from "node:test";
import type { AddressInfo } from "node:net";
import { Harness } from "@syph/core";
import { createApp } from "../src/server.ts";

const TOKEN = "shell-test-token-0123456789";
let port = 0;
let app: ReturnType<typeof createApp>;
let h: Harness;

before(async () => {
  process.env.SYPH_SHELL_TOKEN = TOKEN;
  h = await new Harness(mkdtempSync(join(tmpdir(), "syph-shell-"))).init({ mcp: false, scheduler: false });
  app = createApp(h, { phonePort: 0 });
  delete process.env.SYPH_SHELL_TOKEN;
  await new Promise<void>((r) => app.listen(0, "127.0.0.1", () => r()));
  port = (app.address() as AddressInfo).port;
});
after(async () => {
  app.shell.close();
  await h.close();
  app.close();
});

const api = (path: string, init: RequestInit = {}) => fetch(`http://127.0.0.1:${port}${path}`, init);
const post = (path: string, body: unknown, headers: Record<string, string> = {}) => api(path, { method: "POST", headers: { "content-type": "application/json", ...headers }, body: JSON.stringify(body) });

/** Connect as the Mac app would, collecting the messages the engine sends. */
function connect(token: string) {
  const got: any[] = [];
  const waiters: { type: string; resolve: (m: any) => void }[] = [];
  let response: IncomingMessage | null = null;
  const opened = new Promise<number>((resolve) => {
    const req = request({ host: "127.0.0.1", port, path: "/api/shell/events", headers: { "x-syph-shell": token } }, (res) => {
      response = res;
      let buf = "";
      res.setEncoding("utf8");
      res.on("data", (d: string) => {
        buf += d;
        let i;
        while ((i = buf.indexOf("\n\n")) >= 0) {
          const chunk = buf.slice(0, i);
          buf = buf.slice(i + 2);
          if (!chunk.startsWith("data: ")) continue;
          const m = JSON.parse(chunk.slice(6));
          got.push(m);
          const w = waiters.findIndex((x) => x.type === m.type);
          if (w >= 0) waiters.splice(w, 1)[0].resolve(m);
        }
      });
      resolve(res.statusCode ?? 0);
    });
    req.end();
  });
  return {
    opened,
    got,
    next: (type: string) => {
      const have = got.find((m) => m.type === type && !m.seen);
      if (have) return Promise.resolve(((have.seen = true), have));
      return new Promise<any>((resolve) => waiters.push({ type, resolve }));
    },
    close: () => (response as IncomingMessage | null)?.destroy(),
  };
}

test("shell: the channel is hidden without the token, and phones can't reach it", async () => {
  assert.equal((await api("/api/shell/events")).status, 404);
  assert.equal((await api("/api/shell/events", { headers: { "x-syph-shell": "wrong" } })).status, 404);
  assert.equal((await post("/api/shell/reply", { type: "syph:picked" })).status, 404);
  const bad = connect("nope");
  assert.equal(await bad.opened, 404);
});

test("shell: the Mac window drives the in-app browser and the folder picker", async () => {
  assert.equal(((await (await api("/api/browser")).json()) as any).native, false, "no window yet: no native browser");
  assert.deepEqual(await (await post("/api/folders/pick", {})).json(), { supported: false, path: null });

  const mac = connect(TOKEN);
  assert.equal(await mac.opened, 200);
  await mac.next("syph:hello");
  assert.equal(((await (await api("/api/browser")).json()) as any).native, true, "the window's browser is the native one");

  // A browser command from the UI goes to the window, and the window's answer comes back.
  const pending = post("/api/browser/cmd", { action: "open", url: "https://example.com" });
  const req = await mac.next("syph:browser:req");
  assert.equal(req.cmd.action, "open");
  assert.equal(req.fromAgent, false);
  const reply = await post("/api/shell/reply", { type: "syph:browser:res", reqId: req.reqId, ok: true, data: { ok: true, url: "https://example.com/", title: "Example" } }, { "x-syph-shell": TOKEN });
  assert.equal(reply.status, 200);
  assert.deepEqual(await (await pending).json(), { ok: true, url: "https://example.com/", title: "Example" });

  // Live state from the window.
  await post("/api/shell/reply", { type: "syph:browser:state", state: { open: true, url: "https://example.com/", title: "Example" } }, { "x-syph-shell": TOKEN });
  assert.equal(((await (await api("/api/browser")).json()) as any).title, "Example");

  // The folder picker.
  const pick = post("/api/folders/pick", {});
  const ask = await mac.next("syph:pickFolder");
  await post("/api/shell/reply", { type: "syph:picked", reqId: ask.reqId, path: "/Users/demo/Code/site" }, { "x-syph-shell": TOKEN });
  assert.deepEqual(await (await pick).json(), { supported: true, path: "/Users/demo/Code/site" });

  // Bad replies are refused.
  assert.equal((await post("/api/shell/reply", { nope: 1 }, { "x-syph-shell": TOKEN })).status, 400);

  // The window closes: back to the fallback browser.
  mac.close();
  for (let i = 0; i < 50 && ((await (await api("/api/browser")).json()) as any).native; i++) await new Promise((r) => setTimeout(r, 20));
  assert.equal(((await (await api("/api/browser")).json()) as any).native, false);
});
