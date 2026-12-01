import assert from "node:assert/strict";
import { test } from "node:test";
import { exportLink, handedOffReason, importLink, LinkError, markHandedOff, reclaimLink } from "../src/links.ts";
import * as store from "../src/store.ts";
import { tempHome } from "./helpers.ts";

const PC = { serverId: "srv_pc", computer: "Desktop PC" };
const MAC = { serverId: "srv_mac", computer: "MacBook" };
const idle = () => false;

function seedChat(home: ReturnType<typeof tempHome>) {
  const p = store.createProject(home, { name: "Website", instructions: "Keep it short." });
  store.updateProject(home, p.id, { repos: [{ name: "site", url: "https://github.com/me/site", path: "/x/site", connectedAt: "2026-01-01T00:00:00.000Z" }] });
  const c = store.createChat(home, { projectId: p.id, title: "Pricing page", model: "openrouter:x/y" });
  c.turns = [
    { id: "t_1", role: "user", content: "Build the pricing page", createdAt: "2026-12-01T10:00:00.000Z" },
    { id: "t_2", role: "assistant", content: "Done.", createdAt: "2026-12-01T10:01:00.000Z" },
  ];
  store.saveChat(home, c);
  return { p, c };
}

test("links: a chat moves PC → Mac with its project, and the PC copy is handed off", () => {
  const pc = tempHome();
  const mac = tempHome();
  const { c } = seedChat(pc);

  const bundle = exportLink(pc, c.id, PC, idle);
  assert.equal(bundle.revision, 2);
  assert.equal(bundle.chat.turns.length, 2);
  assert.equal(bundle.project?.name, "Website");
  assert.equal(bundle.project?.instructions, "Keep it short.");
  assert.ok(store.getChat(pc, c.id)?.link?.linkId, "export gives the chat a link id");

  const r = importLink(mac, JSON.parse(JSON.stringify(bundle)), idle);
  assert.equal(r.created, true);
  assert.deepEqual(r.reposToClone, ["https://github.com/me/site"]);
  const onMac = store.getChat(mac, r.chatId)!;
  assert.equal(onMac.turns.length, 2);
  assert.equal(onMac.history.length, 2, "the model-facing history is rebuilt so the chat carries on there");
  assert.equal(onMac.link?.state, "active");
  assert.equal(onMac.link?.origin, "Desktop PC");
  assert.equal(store.getProject(mac, r.projectId!)?.linkId, bundle.project?.linkId);

  // Importing the same bundle again changes nothing.
  const again = importLink(mac, bundle, idle);
  assert.equal(again.chatId, r.chatId);
  assert.equal(again.created, false);
  assert.equal(store.listChats(mac).filter((x) => x.link?.linkId === bundle.linkId).length, 1);
  assert.equal(store.listProjects(mac).length, 1);

  markHandedOff(pc, bundle.linkId, "MacBook");
  assert.match(handedOffReason(pc, c.id) ?? "", /continues on MacBook/);
});

test("links: new turns on the Mac flow back to the PC, merged by turn id", () => {
  const pc = tempHome();
  const mac = tempHome();
  const { c } = seedChat(pc);
  const out = exportLink(pc, c.id, PC, idle);
  markHandedOff(pc, out.linkId, "MacBook");
  const { chatId } = importLink(mac, out, idle);

  const m = store.getChat(mac, chatId)!;
  m.turns.push({ id: "t_3", role: "user", content: "Add a FAQ", createdAt: "2026-12-01T11:00:00.000Z" }, { id: "t_4", role: "assistant", content: "Added.", createdAt: "2026-12-01T11:01:00.000Z" });
  store.saveChat(mac, m);

  const back = exportLink(mac, chatId, MAC, idle);
  assert.equal(back.linkId, out.linkId, "the link id stays the same in both directions");
  const r = importLink(pc, back, idle);
  assert.equal(r.chatId, c.id, "lands on the original chat");
  const onPc = store.getChat(pc, c.id)!;
  assert.deepEqual(onPc.turns.map((t) => t.id), ["t_1", "t_2", "t_3", "t_4"]);
  assert.equal(onPc.link?.state, "active", "it is active here again");
  assert.equal(handedOffReason(pc, c.id), null);
});

test("links: running chats don't move, bad bundles are refused, a handed-off chat can be taken back", () => {
  const pc = tempHome();
  const { c } = seedChat(pc);
  assert.throws(() => exportLink(pc, c.id, PC, () => true), (e: unknown) => e instanceof LinkError && e.status === 409);
  assert.throws(() => exportLink(pc, "c_missing", PC, idle), (e: unknown) => e instanceof LinkError && e.status === 404);
  assert.throws(() => importLink(pc, { version: 99 }, idle), /newer or older/);
  assert.throws(() => importLink(pc, { version: 1, linkId: "../x" }, idle), /link id/);

  const out = exportLink(pc, c.id, PC, idle);
  markHandedOff(pc, out.linkId, "MacBook");
  reclaimLink(pc, c.id);
  assert.equal(handedOffReason(pc, c.id), null);
  assert.equal(store.getChat(pc, c.id)?.link?.state, "active");

  // Turns from another computer must be well formed: odd roles and ids are dropped.
  const mac = tempHome();
  const r = importLink(mac, { ...out, chat: { title: "x", turns: [...out.chat.turns, { id: "../bad", role: "user", content: "x" }, { id: "t_9", role: "system", content: "x" }] } }, idle);
  assert.equal(store.getChat(mac, r.chatId)?.turns.length, 2);
});
