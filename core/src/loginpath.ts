// A Mac app started from the Dock or Finder gets a bare PATH (/usr/bin:/bin:/usr/sbin:/sbin), so
// `git`, `node`, `brew` and friends installed by Homebrew or a version manager aren't found. Read the
// PATH the user's login shell sets up, once, and use it for every command and MCP server.
import { spawnSync } from "node:child_process";

const MARK = "__SYPH_PATH__";
const WELL_KNOWN = ["/opt/homebrew/bin", "/opt/homebrew/sbin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"];

/** The login shell's PATH first, then anything the current PATH has that it lacks, then the usual folders. */
export function mergePath(login: string | null, current: string | undefined): string {
  const out: string[] = [];
  for (const part of [...(login ?? "").split(":"), ...(current ?? "").split(":"), ...WELL_KNOWN]) {
    if (part && !out.includes(part)) out.push(part);
  }
  return out.join(":");
}

/** PATH as the user's login shell sees it, or null if it couldn't be read in time. */
export function readLoginPath(shell = process.env.SHELL || "/bin/zsh", timeoutMs = 4000): string | null {
  try {
    const r = spawnSync(shell, ["-l", "-c", `printf '${MARK}%s${MARK}' "$PATH"`], { encoding: "utf8", timeout: timeoutMs, stdio: ["ignore", "pipe", "ignore"], env: { ...process.env, TERM: "dumb" } });
    const m = (r.stdout ?? "").match(new RegExp(`${MARK}(.*?)${MARK}`, "s"));
    return m && m[1].trim() ? m[1].trim() : null;
  } catch {
    return null;
  }
}

/** On macOS, adopt the login shell's PATH for this process (and so for every command it starts). */
export function adoptLoginPath(env: NodeJS.ProcessEnv = process.env): string | undefined {
  if (process.platform !== "darwin" || env.SYPH_KEEP_PATH === "1") return env.PATH;
  env.PATH = mergePath(readLoginPath(env.SHELL || "/bin/zsh"), env.PATH);
  return env.PATH;
}
