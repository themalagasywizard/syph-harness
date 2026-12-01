import assert from "node:assert/strict";
import { chmodSync, mkdtempSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { defaultShell, shellLabel } from "../src/terminal.ts";
import { mergePath, readLoginPath } from "../src/loginpath.ts";

test("login PATH: the login shell's folders come first, nothing is repeated, the usual folders are always there", () => {
  const p = mergePath("/Users/me/.nvm/bin:/opt/homebrew/bin:/usr/bin", "/usr/bin:/bin:/custom");
  const parts = p.split(":");
  assert.deepEqual(parts.slice(0, 5), ["/Users/me/.nvm/bin", "/opt/homebrew/bin", "/usr/bin", "/bin", "/custom"]);
  assert.equal(new Set(parts).size, parts.length);
  assert.ok(parts.includes("/usr/local/bin"));
  assert.ok(mergePath(null, undefined).split(":").includes("/opt/homebrew/bin"), "works when the shell couldn't be read");
});

test("login PATH: read from a login shell, ignoring what its startup files print", { skip: process.platform === "win32" }, () => {
  const dir = mkdtempSync(join(tmpdir(), "syph-shell-"));
  const fake = join(dir, "fakesh");
  // A shell whose startup prints noise, like a chatty .zprofile.
  writeFileSync(fake, `#!/bin/sh\necho "Welcome back"\nPATH=/from/login:/usr/bin\nshift 2\nexport PATH\nexec /bin/sh -c "$1"\n`);
  chmodSync(fake, 0o755);
  assert.equal(readLoginPath(fake), "/from/login:/usr/bin");
  assert.equal(readLoginPath(join(dir, "missing")), null);
});

test("shell: zsh on macOS, PowerShell on Windows, sh elsewhere", () => {
  const want = process.platform === "win32" ? "powershell" : process.platform === "darwin" ? "zsh" : "sh";
  assert.equal(defaultShell(), want);
  assert.ok(shellLabel().length > 0);
});
