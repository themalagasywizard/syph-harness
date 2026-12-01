#!/usr/bin/env -S npx tsx
// syph serve | chat "<message>" | eval [model] | evolve [model] | cost [model] | trace-cost <trace|folder|runId> | export | home
import { costHistory, formatCostEval, formatTraceCost, Harness, runCostEval, store, traceCosts } from "@syph/core";
import { createApp } from "./server.ts";
import { loadAppEnv } from "./env.ts";

loadAppEnv();

const [cmd = "serve", ...args] = process.argv.slice(2);
const flag = (name: string) => {
  const i = args.indexOf(`--${name}`);
  return i >= 0 ? args.splice(i, 2)[1] : undefined;
};

const homeDir = flag("home");
const port = Number(flag("port") ?? process.env.SYPH_PORT ?? 7337);

async function main() {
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
      return;
    }
    case "chat": {
      const model = flag("model");
      // --folder <path> (repeatable) links a folder to this chat read-only, as the folder button does in the app.
      const folders: string[] = [];
      for (let f = flag("folder"); f !== undefined; f = flag("folder")) folders.push(f);
      const chat = store.createChat(h.home, { title: "CLI" });
      for (const path of folders) h.linkFolder({ chatId: chat.id, path, access: "read" });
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
    case "cost": {
      // Cost per verified task on the report cases in evals/cost. Spends real tokens.
      const caseIds: string[] = [];
      for (let c = flag("case"); c !== undefined; c = flag("case")) caseIds.push(c);
      const samples = Number(flag("samples") ?? 1);
      const model = args[0] ?? h.home.config().defaults.chatModel;
      const previous = costHistory(h.home).filter((r) => r.model === model).at(-1);
      console.log(`Running the cost eval on ${model}…`);
      const s = await runCostEval(h.home, model, { samples, caseIds, onRun: (r) => console.log(`  ${r.verified ? "PASS" : "FAIL"} ${r.caseId} (${r.promptTokens} prompt tokens)`) });
      console.log(`\n${formatCostEval(s, previous)}`);
      break;
    }
    case "trace-cost": {
      // Where a run's tokens went. Give trace files, a traces folder, run ids, or "latest".
      const budget = Number(flag("budget") ?? 128_000);
      const top = Number(flag("top") ?? 10);
      const costs = traceCosts(h.home, args.length ? args : ["latest"], budget);
      if (!costs.length) console.log("No traces found.");
      for (const t of costs.slice(0, top)) console.log(`${formatTraceCost(t)}\n`);
      break;
    }
    case "export":
      console.log(h.exportDatasets());
      break;
    case "home":
      console.log(h.home.root);
      break;
    default:
      console.log("Usage: syph [serve|chat <text>|eval [model]|evolve [model]|cost [model] [--samples n] [--case id]|trace-cost [trace.jsonl|folder|runId|latest] [--budget tokens] [--top n]|export|home] [--home <dir>] [--port <n>] [--model <ref>] [--folder <path>]");
  }
  await h.close();
}

main().catch((e) => {
  console.error(e.message ?? e);
  process.exit(1);
});
