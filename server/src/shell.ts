// The app window around the engine ("the shell"): it owns the in-app browser, the folder picker and
// opening files in their apps. Two shells exist and both speak the same messages:
//
//   Windows (Electron)  starts the engine as a child process and talks over Node IPC.
//   Mac (Swift)         starts the engine with SYPH_SHELL_TOKEN set, listens on GET /api/shell/events
//                       (server-sent events) and answers with POST /api/shell/reply. Both routes need
//                       the token in the x-syph-shell header, so nothing else on the machine can pose
//                       as the shell.
//
// Messages to the shell:   syph:browser:req {reqId, cmd, fromAgent}, syph:pickFolder {reqId},
//                          syph:open {path}, syph:reveal {path}
// Messages from the shell: syph:browser:res {reqId, ok, data?, error?}, syph:browser:state {state},
//                          syph:picked {reqId, path}
// The list lives in contracts/shell/messages.json.
import { timingSafeEqual } from "node:crypto";
import type { ServerResponse } from "node:http";

export type ShellMessage = { type: string; [k: string]: unknown };

export class ShellChannel {
  private clients = new Set<ServerResponse>();
  private listeners = new Set<(m: ShellMessage) => void>();
  private connectListeners = new Set<(connected: boolean) => void>();
  private heartbeat: ReturnType<typeof setInterval> | null = null;

  constructor(private token: string | undefined = process.env.SYPH_SHELL_TOKEN || undefined) {
    if (typeof process.send === "function") process.on("message", (m: any) => m && typeof m.type === "string" && this.receive(m));
  }

  /** Electron's IPC, when the engine runs inside Syph.exe. */
  get ipc() {
    return typeof process.send === "function";
  }

  /** A shell is listening right now. */
  get connected() {
    return this.ipc || this.clients.size > 0;
  }

  /** True when the Mac shell may connect (the engine was started with a token). */
  get acceptsEvents() {
    return !!this.token;
  }

  /** Does this header carry the shell's token? */
  authorized(header: string | string[] | undefined): boolean {
    if (!this.token || typeof header !== "string") return false;
    const a = Buffer.from(header);
    const b = Buffer.from(this.token);
    return a.length === b.length && timingSafeEqual(a, b);
  }

  send(m: ShellMessage): boolean {
    if (this.ipc) {
      process.send!(m);
      return true;
    }
    if (!this.clients.size) return false;
    for (const res of this.clients) if (!res.writableEnded) res.write(`data: ${JSON.stringify(m)}\n\n`);
    return true;
  }

  on(fn: (m: ShellMessage) => void) {
    this.listeners.add(fn);
    return () => this.listeners.delete(fn);
  }

  onConnection(fn: (connected: boolean) => void) {
    this.connectListeners.add(fn);
    return () => this.connectListeners.delete(fn);
  }

  receive(m: ShellMessage) {
    for (const fn of [...this.listeners]) fn(m);
  }

  /** Hold an SSE stream open for the Mac shell. */
  attach(res: ServerResponse) {
    res.writeHead(200, { "content-type": "text/event-stream", "cache-control": "no-cache", connection: "keep-alive" });
    res.flushHeaders?.();
    res.write(`data: ${JSON.stringify({ type: "syph:hello" })}\n\n`);
    const first = this.clients.size === 0;
    this.clients.add(res);
    if (!this.heartbeat) {
      this.heartbeat = setInterval(() => {
        for (const c of this.clients) if (!c.writableEnded) c.write(": ping\n\n");
      }, 20_000);
      this.heartbeat.unref?.();
    }
    if (first) for (const fn of this.connectListeners) fn(true);
    res.on("close", () => {
      this.clients.delete(res);
      if (this.clients.size) return;
      if (this.heartbeat) clearInterval(this.heartbeat);
      this.heartbeat = null;
      for (const fn of this.connectListeners) fn(false);
    });
  }

  /** Ask the shell something and wait for the message that answers it. */
  request<T extends ShellMessage>(m: ShellMessage & { reqId: string }, answer: string, timeoutMs: number): Promise<T | null> {
    return new Promise((resolve) => {
      let off = () => {};
      const timer = setTimeout(() => (off(), resolve(null)), timeoutMs);
      off = this.on((r) => {
        if (r.type !== answer || r.reqId !== m.reqId) return;
        clearTimeout(timer);
        off();
        resolve(r as T);
      });
      if (!this.send(m)) {
        clearTimeout(timer);
        off();
        resolve(null);
      }
    });
  }

  close() {
    for (const c of this.clients) c.end();
    this.clients.clear();
    if (this.heartbeat) clearInterval(this.heartbeat);
  }
}
