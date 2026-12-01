// Two-way sync with the Syph iPhone app. While the phone works without the computer it can make
// projects and chats, delete chats, and queue prompts for chats that live here. When it reaches the
// computer again it sends all of that in one push; the computer applies it and the phone pulls a
// snapshot back. Every step is safe to repeat: a push that is sent twice changes nothing the second time.
import type { Home } from "./home.ts";
import * as store from "./store.ts";
import type { ChatRecord } from "./types.ts";
import { readJson, writeJson } from "./util.ts";

/** What the computer does with prompts and deletions (the harness, or a stand-in in tests). */
export interface PhoneSyncRunner {
  isLive(chatId: string): boolean;
  startChat(chatId: string, text: string, opts: { model?: string }): unknown;
  queueMessage(chatId: string, text: string): unknown;
  stopChat(chatId: string): unknown;
  /** Delete a chat the way the app does (a project thread also leaves its coordinator's list). Defaults to removing the file. */
  removeChat?(chatId: string): unknown;
}

export interface PhonePushResult {
  ok: true;
  syncedAt: string;
  /** Phone project id → project id here. */
  projectIdMap: Record<string, string>;
  /** Phone chat id → chat id here. */
  idMap: Record<string, string>;
  importedChats: number;
  queuedRuns: number;
  deletedChats: number;
  /** Prompts that could not run (the chat is gone, or the run was refused), with why. */
  failed: { id: string; error: string }[];
}

const str = (v: unknown) => (typeof v === "string" ? v : undefined);
/** Ids that name a chat or project file: never a path. */
const isId = (v: string | undefined): v is string => !!v && /^[\w-]{1,128}$/.test(v);
const SEEN_MAX = 500;

/** Prompt ids already run, so a repeated push doesn't run a prompt twice. */
function seenFile(home: Home) {
  return home.path("secrets", "phone-sync-seen.json");
}

export function applyPhonePush(home: Home, body: any, runner: PhoneSyncRunner): PhonePushResult {
  const projectIdMap: Record<string, string> = {};
  const idMap: Record<string, string> = {};
  const failed: { id: string; error: string }[] = [];
  let importedChats = 0;
  let queuedRuns = 0;
  let deletedChats = 0;

  // 1. Projects made on the phone. The same phone id always lands on the same project.
  const projects = store.listProjects(home);
  for (const p of Array.isArray(body?.projects) ? body.projects : []) {
    const phoneId = str(p?.id)?.trim();
    const name = str(p?.name)?.trim();
    if (!phoneId || !name) continue;
    let found = projects.find((x) => x.phoneId === phoneId);
    if (!found) {
      found = store.createProject(home, { name: name.slice(0, 120), description: str(p.description) ?? "", instructions: str(p.instructions) ?? "", color: str(p.color) });
      store.updateProject(home, found.id, { phoneId });
      projects.push({ ...found, phoneId });
    }
    projectIdMap[phoneId] = found.id;
  }
  const mapProject = (pid: string | undefined) => {
    if (!pid) return undefined;
    const id = projectIdMap[pid] ?? projects.find((x) => x.phoneId === pid)?.id ?? pid;
    return isId(id) ? id : undefined;
  };

  // 2. Chats made on the phone (same rules as POST /api/chats/import).
  for (const c of Array.isArray(body?.chats) ? body.chats : []) {
    const phoneId = str(c?.phoneId ?? c?.id)?.trim();
    if (!phoneId) continue;
    try {
      const rec = store.importPhoneChat(home, { phoneId, title: str(c.title), projectId: mapProject(str(c.projectId)), model: str(c.model), turns: Array.isArray(c.turns) ? c.turns : [] });
      idMap[phoneId] = rec.id;
      importedChats++;
    } catch {
      /* a bad chat doesn't stop the rest */
    }
  }
  const mapChat = (cid: string) => idMap[cid] ?? store.listChats(home).find((x) => x.phoneId === cid)?.id ?? cid;

  // 3. Prompts written on the phone for chats that live here: the computer runs them.
  const seen = new Set(readJson<string[]>(seenFile(home), []));
  for (const q of Array.isArray(body?.prompts) ? body.prompts : []) {
    const pid = str(q?.id);
    const text = str(q?.text)?.trim();
    const chatId = str(q?.chatId);
    if (!pid || !text || !chatId || seen.has(pid)) continue;
    const target = mapChat(chatId);
    if (!isId(target)) {
      failed.push({ id: pid, error: "Not a chat id." });
      seen.add(pid);
      continue;
    }
    try {
      if (!store.getChat(home, target)) throw new Error("That chat isn't on the computer any more.");
      if (runner.isLive(target)) runner.queueMessage(target, text);
      else runner.startChat(target, text, { model: str(q.model) });
      queuedRuns++;
      seen.add(pid);
    } catch (e) {
      failed.push({ id: pid, error: (e as Error).message });
      // A prompt for a chat that is gone will never run: don't send it again.
      if (!store.getChat(home, target)) seen.add(pid);
    }
  }
  writeJson(seenFile(home), [...seen].slice(-SEEN_MAX));

  // 4. Chats deleted on the phone.
  for (const raw of Array.isArray(body?.deletedChatIds) ? body.deletedChatIds : []) {
    const cid = str(raw);
    if (!cid) continue;
    const target = mapChat(cid);
    if (!isId(target) || !store.getChat(home, target)) continue;
    runner.stopChat(target);
    if (runner.removeChat) runner.removeChat(target);
    else store.deleteChat(home, target);
    deletedChats++;
  }

  return { ok: true, syncedAt: new Date().toISOString(), projectIdMap, idMap, importedChats, queuedRuns, deletedChats, failed };
}

/** Chats changed since `since` (newest first), in full but without the model-facing history. */
export function phoneSnapshotChats(home: Home, opts: { since?: string; limit?: number; live?: Record<string, unknown> } = {}) {
  const limit = Math.max(1, Math.min(80, opts.limit ?? 40));
  return store
    .listChats(home)
    .filter((c) => !opts.since || (c.updatedAt ?? "") > opts.since)
    .sort((a, b) => (b.updatedAt ?? "").localeCompare(a.updatedAt ?? ""))
    .slice(0, limit)
    .map((s) => store.getChat(home, s.id))
    .filter((c): c is ChatRecord => !!c)
    .map(({ history: _h, ...rest }) => ({ ...rest, running: !!opts.live?.[rest.id] }));
}
