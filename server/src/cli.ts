#!/usr/bin/env -S npx tsx
// syph serve | chat "<message>" | eval [model] | evolve [model] | cost [days] | export | home | demo-home <dir>
import { adoptLoginPath, costReport, formatCostReport, formatRunBreakdown, Harness, isCostCase, listCases, runBreakdown, runSuite, store } from "@syph/core";
import { createApp } from "./server.ts";
import { loadAppEnv } from "./env.ts";
import { seedDemoHome } from "./demo-home.ts";

loadAppEnv();

const [cmd = "serve", ...args] = process.argv.slice(2);
const flag = (name: string) => {
  const i = args.indexOf(`--${name}`);
  return i >= 0 ? args.splice(i, 2)[1] : undefined;
};

const homeDir = flag("home");
const port = Number(flag("port") ?? process.env.SYPH_PORT ?? 7337);

async function main() {
  if (cmd === "demo-home") {
    // A data folder with demo projects, chats and tasks, for tests and screenshots.
    const dir = args[0] ?? homeDir;
    if (!dir) throw new Error("Usage: syph demo-home <dir>");
    console.log(seedDemoHome(dir).root);
    return;
  }
  // macOS: an app opened from the Dock has a bare PATH; use the login shell's so git, node and brew are found.
  adoptLoginPath();
  const h = await new Harness(homeDir).init({ scheduler: cmd === "serve" });
  switch (cmd) {
    case "serve": {
      const server = createApp(h, { phonePort: port + 1 });
      server.listen(port, "127.0.0.1", () => {
        console.log(`Syph is running at http://localhost:${port}  (home: ${h.home.root})`);
        server.phone.init();
      });
      const stop = async () => {
        await h.close();
        server.phone.close();
        server.close();
        process.exit(0);
      };
      process.on("SIGINT", stop);
      process.on("SIGTERM", stop);
      // Started by the Mac app: stop when the app is gone (even after a crash), so no engine is left behind.
      const parent = Number(process.env.SYPH_PARENT_PID);
      if (parent > 1) {
        setInterval(() => {
          try {
            process.kill(parent, 0);
          } catch {
            void stop();
          }
        }, 2000).unref();
      }
      return;
    }
    case "chat": {
      const model = flag("model");
      const chat = store.createChat(h.home, { title: "CLI" });
      await h.chat(chat.id, args.join(" "), {
        model,
        emit: (e) => {
          if (e.type === "token") process.stdout.write(e.text);
          if (e.type === "tool_call") process.stdout.write(`\n[${e.name} ${JSON.stringify(e.args)}]\n`);
          if (e.type === "note") process.stdout.write(`\n(${e.text})\n`);
          if (e.type === "approval_request") {
            process.stdout.write(`\n[declined ${e.tool}: approve tools in the app]\n`);
            h.resolveApproval(e.id, false);
          }
          if (e.type === "run_end") process.stdout.write(`\n\n— ${e.usage.promptTokens}+${e.usage.completionTokens} tokens, $${e.usage.costUsd.toFixed(5)}\n`);
        },
      });
      break;
    }
    case "eval":
    case "evolve": {
      const job = cmd === "eval" ? h.runEvals(args[0], Number(flag("samples") ?? 1)) : h.evolve(args[0]);
      let shown = 0;
      await new Promise<void>((done) => {
        const off = h.on((e) => {
          if (e.type !== "job" || e.job.id !== job.id) return;
          for (; shown < e.job.log.length; shown++) console.log(e.job.log[shown]);
          if (e.job.status !== "running") {
            off();
            done();
          }
        });
      });
      break;
    }
    case "export":
      console.log(h.exportDatasets());
      break;
    case "home":
      console.log(h.home.root);
      break;
    case "cost": {
      // Cost per verified task over the last N days (default 7), from the run traces.
      const model = flag("model");
      const run = flag("run");
      if (run) {
        // Where one run's tokens went: steps, context per step, tool results.
        const b = runBreakdown(h.home, run);
        console.log(b ? formatRunBreakdown(b) : `No chat or task run ${run}.`);
        break;
      }
      const evalAt = args.indexOf("--eval");
      if (evalAt >= 0) {
        // The cost benchmarks (eval cases tagged "cost"), which the normal suite leaves out.
        args.splice(evalAt, 1);
        const ref = model ?? args[0] ?? h.home.config().defaults.taskModel;
        const ids = listCases(h.home).filter(isCostCase).map((c) => c.id);
        if (!ids.length) {
          console.log("No eval cases tagged \"cost\".");
          break;
        }
        const r = await runSuite(h.home, ref, { caseIds: ids, record: false });
        for (const c of r.results) console.log(`${c.id}: score ${Math.round(c.score * 100)}%, ${c.steps ?? "?"} steps, ${Math.round((c.promptTokens ?? 0) / 1000)}K prompt tokens (${c.promptTokens ? Math.round(((c.cachedTokens ?? 0) / c.promptTokens) * 100) : 0}% cached)${c.notes.length ? `: ${c.notes[0]}` : ""}`);
        break;
      }
      const days = Number(args[0] ?? 7) || 7;
      console.log(formatCostReport(costReport(h.home, { since: new Date(Date.now() - days * 86_400_000).toISOString(), model })));
      break;
    }
    default:
      console.log("Usage: syph [serve|chat <text>|eval [model]|evolve [model]|cost [days] [--run <id|latest>] [--eval]|export|home|demo-home <dir>] [--home <dir>] [--port <n>] [--model <ref>]");
  }
  await h.close();
}

main().catch((e) => {
  console.error(e.message ?? e);
  process.exit(1);
});
