// Session links: a chat that moves between computers, carried by the phone.
//
// The computers never talk to each other. The phone exports a chat from one computer (a bundle with its
// turns and project), keeps it until it reaches the other computer, and imports it there. Both copies
// share a link id. Only one copy is active at a time: the one it moved from is marked "handed off" and
// refuses new messages until it is taken back, so two agents never work on the same chat at once.
//
// Every step is safe to repeat: turns are merged by id, so importing the same bundle twice changes nothing.
import type { Home } from "./home.ts";
import * as store from "./store.ts";
import type { ChatLink, ChatRecord, Project, Turn } from "./types.ts";
import { id, now } from "./util.ts";

export const LINK_VERSION = 1;
const MAX_TURNS = 500;
const isId = (v: unknown): v is string => typeof v === "string" && /^[\w-]{1,128}$/.test(v);
const str = (v: unknown, max = 10_000) => (typeof v === "string" ? v.slice(0, max) : undefined);

export interface LinkBundle {
  version: number;
  linkId: string;
  /** How many turns the chat had when exported. */
  revision: number;
  origin: { serverId: string; computer: string; chatId: string };
  chat: { title: string; model?: string; turns: Turn[] };
  project?: { linkId: string; name: string; description?: string; instructions?: string; color?: string; repos?: { name: string; url: string }[] };
  exportedAt: string;
}

export interface LinkImportResult {
  ok: true;
  chatId: string;
  linkId: string;
  revision: number;
  /** False when the chat already had every turn in the bundle (a repeated import). */
  created: boolean;
  projectId?: string;
  /** Repositories the project uses that aren't cloned on this computer yet. */
  reposToClone?: string[];
  needsFolders?: string[];
}

export class LinkError extends Error {
  constructor(message: string, public status = 400) {
    super(message);
  }
}

/** The chat's link, made the first time it is exported. */
function ensureLink(home: Home, c: ChatRecord): ChatLink {
  if (c.link) return c.link;
  const link: ChatLink = { linkId: id("lnk_"), revision: c.turns.length, state: "active" };
  store.patchChat(home, c.id, (x) => (x.link = link));
  return link;
}

function ensureProjectLink(home: Home, p: Project): string {
  if (p.linkId) return p.linkId;
  const linkId = id("plk_");
  store.updateProject(home, p.id, { linkId });
  return linkId;
}

/** A chat packed for another computer. Refuses a chat that is still running. */
export function exportLink(home: Home, chatId: string, who: { serverId: string; computer: string }, isLive: (id: string) => boolean): LinkBundle {
  const c = store.getChat(home, chatId);
  if (!c) throw new LinkError(`No chat ${chatId}.`, 404);
  if (isLive(chatId)) throw new LinkError("This chat is still working. Move it once the answer is finished, or stop it first.", 409);
  const link = ensureLink(home, c);
  const p = c.projectId ? store.getProject(home, c.projectId) : null;
  const turns = c.turns.slice(-MAX_TURNS);
  return {
    version: LINK_VERSION,
    linkId: link.linkId,
    revision: turns.length,
    origin: { serverId: who.serverId, computer: who.computer, chatId: c.id },
    chat: { title: c.title, ...(c.model ? { model: c.model } : {}), turns },
    ...(p
      ? {
          project: {
            linkId: ensureProjectLink(home, p),
            name: p.name,
            description: p.description,
            instructions: home.read(`projects/${p.id}/instructions.md`) ?? "",
            color: p.color,
            repos: (p.repos ?? []).map((r) => ({ name: r.name, url: r.url })),
          },
        }
      : {}),
    exportedAt: now(),
  };
}

/** Keep only well-formed turns from another computer. */
function cleanTurns(raw: unknown): Turn[] {
  if (!Array.isArray(raw)) return [];
  return raw
    .filter((t) => t && (t.role === "user" || t.role === "assistant") && typeof t.content === "string" && isId(t.id))
    .slice(-MAX_TURNS)
    .map((t) => ({ ...t, createdAt: typeof t.createdAt === "string" ? t.createdAt : now() }) as Turn);
}

/** Bring in a chat from another computer, or update the copy already here. */
export function importLink(home: Home, body: any, isLive: (id: string) => boolean): LinkImportResult {
  if (!body || body.version !== LINK_VERSION) throw new LinkError("This session link comes from a newer or older Syph. Update Syph on both computers.");
  if (!isId(body.linkId)) throw new LinkError("A session link needs its link id.");
  const turns = cleanTurns(body.chat?.turns);
  const title = str(body.chat?.title, 200) || "Chat from another computer";
  const model = str(body.chat?.model, 200);
  const originName = str(body.origin?.computer, 120);

  // The project comes along by its link id, so the same project on both computers stays one project.
  let projectId: string | undefined;
  const reposToClone: string[] = [];
  if (body.project && isId(body.project.linkId) && str(body.project.name)) {
    const projects = store.listProjects(home);
    let p = projects.find((x) => x.linkId === body.project.linkId);
    if (!p) {
      p = store.createProject(home, { name: str(body.project.name, 120)!, description: str(body.project.description, 2000), instructions: str(body.project.instructions, 50_000), color: str(body.project.color, 20) });
      store.updateProject(home, p.id, { linkId: body.project.linkId });
    }
    projectId = p.id;
    const have = new Set((p.repos ?? []).map((r) => r.url.replace(/\.git$/, "").toLowerCase()));
    for (const r of Array.isArray(body.project.repos) ? body.project.repos : []) {
      const url = str(r?.url, 500);
      if (url && !have.has(url.replace(/\.git$/, "").toLowerCase())) reposToClone.push(url);
    }
  }

  const existing = store.listChats(home).find((c) => c.link?.linkId === body.linkId);
  if (existing && isLive(existing.id)) throw new LinkError("This chat is working on this computer right now. Try again when it has finished.", 409);
  const c = existing ? store.getChat(home, existing.id)! : store.createChat(home, { projectId, title, model });
  const known = new Set(c.turns.map((t) => t.id));
  const added = turns.filter((t) => !known.has(t.id));
  const created = !existing || added.length > 0;
  if (added.length) c.turns = [...c.turns, ...added].sort((a, b) => a.createdAt.localeCompare(b.createdAt)).slice(-MAX_TURNS);
  c.title = existing ? c.title : title;
  if (model) c.model = model;
  if (added.length || !existing) c.history = c.turns.map((t) => ({ role: t.role, content: t.content }));
  c.link = { linkId: body.linkId, revision: c.turns.length, state: "active", ...(originName ? { origin: originName } : {}) };
  store.saveChat(home, c);
  return { ok: true, chatId: c.id, linkId: body.linkId, revision: c.turns.length, created, ...(projectId ? { projectId } : {}), reposToClone, needsFolders: [] };
}

/** The chat now continues on another computer: this copy is read-only until taken back. */
export function markHandedOff(home: Home, linkId: unknown, to: unknown) {
  if (!isId(linkId)) throw new LinkError("A session link needs its link id.");
  const c = store.listChats(home).find((x) => x.link?.linkId === linkId);
  if (!c) throw new LinkError(`No chat with link ${linkId}.`, 404);
  store.patchChat(home, c.id, (x) => {
    x.link = { ...x.link!, state: "handed_off", handedOffTo: str(to, 120) || "another computer", handedOffAt: now() };
  });
  return { ok: true as const, chatId: c.id };
}

/** Carry on here with what this computer has (the other copy may have newer turns). */
export function reclaimLink(home: Home, chatId: string) {
  const c = store.getChat(home, chatId);
  if (!c) throw new LinkError(`No chat ${chatId}.`, 404);
  if (c.link) store.patchChat(home, chatId, (x) => (x.link = { linkId: x.link!.linkId, revision: x.turns.length, state: "active", ...(x.link!.origin ? { origin: x.link!.origin } : {}) }));
  return { ok: true as const };
}

/** Why a message can't be sent to this chat here, or null. */
export function handedOffReason(home: Home, chatId: string): string | null {
  const c = store.getChat(home, chatId);
  if (c?.link?.state !== "handed_off") return null;
  return `This chat continues on ${c.link.handedOffTo ?? "another computer"}. Take it back here first, or carry on there.`;
}
