// Re-records contracts/fixtures/api from a server running on the demo data folder.
// Run after an intended, additive change to the API, then commit the fixtures with the change.
import { spawnSync } from "node:child_process";
const r = spawnSync("npm", ["test", "-w", "server"], { stdio: "inherit", shell: process.platform === "win32", env: { ...process.env, RECORD_FIXTURES: "1" } });
process.exit(r.status ?? 1);
