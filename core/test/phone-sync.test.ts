import assert from "node:assert/strict";
import { test } from "node:test";
import { applyPhonePush, phoneSnapshotChats, store, type PhoneSyncRunner } from "../src/index.ts";
import { tempHome } from "./helpers.ts";

test("a chat made on the phone comes in once, and a repeated sync updates it", () => {
  const home = tempHome();
  const first = store.importPhoneChat(home, {
    phoneId: "phone-1",
    title: "Trip ideas",
    model: "openrouter:x/y",
    turns: [
      { role: "user", content: "Where should I go in May?", createdAt: "2026-11-20T10:00:00.000Z" },
      { role: "assistant", content: "Lisbon.", model: "openrouter:x/y" },
    ],
  });
  assert.equal(first.title, "Trip ideas");
  assert.equal(first.turns.length, 2);
  assert.deepEqual(first.history, [
    { role: "user", content: "Where should I go in May?" },
    { role: "assistant", content: "Lisbon." },
  ]);

  const again = store.importPhoneChat(home, {
    phoneId: "phone-1",
    title: "Trip ideas",
    turns: [
      { role: "user", content: "Where should I go in May?" },
      { role: "assistant", content: "Lisbon." },
      { role: "user", content: "And June?" },
      { role: "assistant", content: "Porto." },
    ],
  });
  assert.equal(again.id, first.id);
  assert.equal(store.getChat(home, first.id)!.turns.length, 4);
  assert.equal(store.listChats(home).filter((c) => c.phoneId === "phone-1").length, 1);
});

test("a phone chat with an unknown project or bad turns is still safe to import", () => {
  const home = tempHome();
  const c = store.importPhoneChat(home, { phoneId: "p2", projectId: "nope", turns: [{ role: "system" as any, content: "x" }, { role: "user", content: "hi" }] });
  assert.equal(c.projectId, undefined);
  assert.equal(c.turns.length, 1);
  assert.throws(() => store.importPhoneChat(home, { phoneId: " ", turns: [] }));
});

// ---------- Two-way sync: one push with everything the phone did on its own ----------


function fakeRunner(live = new Set<string>()) {
  const started: { chatId: string; text: string; model?: string }[] = [];
  const queued: { chatId: string; text: string }[] = [];
  const stopped: string[] = [];
  const runner: PhoneSyncRunner = {
    isLive: (id) => live.has(id),
    startChat: (chatId, text, opts) => {
      started.push({ chatId, text, model: opts.model });
      live.add(chatId);
    },
    queueMessage: (chatId, text) => queued.push({ chatId, text }),
    stopChat: (id) => stopped.push(id),
  };
  return { runner, started, queued, stopped };
}

test("a push brings in phone projects and chats, runs queued prompts, and applies deletions", () => {
  const home = tempHome();
  const desk = store.createChat(home, { title: "On the computer" });
  const doomed = store.createChat(home, { title: "Delete me" });
  const { runner, started, queued, stopped } = fakeRunner();

  const body = {
    projects: [{ id: "phone-proj-1", name: "Garden", description: "Plants", instructions: "Be brief" }],
    chats: [{ phoneId: "phone-chat-1", title: "Tomatoes", projectId: "phone-proj-1", turns: [{ role: "user", content: "When to plant?" }, { role: "assistant", content: "April." }] }],
    prompts: [
      { id: "q1", chatId: desk.id, text: "Summarise this", model: "mock:main" },
      { id: "q2", chatId: desk.id, text: "And list next steps" },
      { id: "q3", chatId: "phone-chat-1", text: "Which variety?" },
      { id: "q4", chatId: "c_gone", text: "Lost" },
    ],
    deletedChatIds: [doomed.id],
  };
  const r = applyPhonePush(home, body, runner);

  const pid = r.projectIdMap["phone-proj-1"];
  assert.ok(pid);
  assert.equal(store.getProject(home, pid)!.name, "Garden");
  assert.equal(home.read(`projects/${pid}/instructions.md`), "Be brief");
  const imported = store.getChat(home, r.idMap["phone-chat-1"])!;
  assert.equal(imported.projectId, pid);
  assert.equal(imported.turns.length, 2);

  // The first prompt starts the chat; the second reaches it while it runs; the phone chat's prompt runs on its new id.
  assert.deepEqual(started.map((s) => [s.chatId, s.text, s.model]), [[desk.id, "Summarise this", "mock:main"], [imported.id, "Which variety?", undefined]]);
  assert.deepEqual(queued, [{ chatId: desk.id, text: "And list next steps" }]);
  assert.equal(r.queuedRuns, 3);
  assert.deepEqual(r.failed.map((f) => f.id), ["q4"]);

  assert.deepEqual(stopped, [doomed.id]);
  assert.equal(store.getChat(home, doomed.id), null);
  assert.equal(r.deletedChats, 1);

  // Sending the same push again changes nothing: no second project, chat or run.
  const again = fakeRunner();
  const r2 = applyPhonePush(home, body, again.runner);
  assert.equal(r2.projectIdMap["phone-proj-1"], pid);
  assert.equal(r2.idMap["phone-chat-1"], imported.id);
  assert.equal(store.listProjects(home).filter((p) => p.name === "Garden").length, 1);
  assert.equal(store.listChats(home).filter((c) => c.phoneId === "phone-chat-1").length, 1);
  assert.equal(again.started.length + again.queued.length, 0);
  assert.equal(r2.deletedChats, 0);
});

test("a push with junk in it is ignored safely", () => {
  const home = tempHome();
  const { runner, started } = fakeRunner();
  const r = applyPhonePush(home, { projects: [null, { name: "" }, 5], chats: [{}, null], prompts: [{ id: "x" }, null], deletedChatIds: [3, null] }, runner);
  assert.equal(r.importedChats, 0);
  assert.equal(r.queuedRuns, 0);
  assert.equal(started.length, 0);
  assert.deepEqual(applyPhonePush(home, null, runner).idMap, {});
});

test("the sync snapshot lists recent chats without their model history", () => {
  const home = tempHome();
  const a = store.createChat(home, { title: "A" });
  const b = store.createChat(home, { title: "B" });
  const chats = phoneSnapshotChats(home, { live: { [b.id]: "running" } });
  assert.deepEqual(new Set(chats.map((c) => c.id)), new Set([a.id, b.id]));
  assert.ok(chats.every((c) => !("history" in c)));
  assert.equal(chats.find((c) => c.id === b.id)!.running, true);
  assert.equal(phoneSnapshotChats(home, { since: "9999" }).length, 0);
});

test("a push can't reach files outside the chats folder, and deletes through the runner", () => {
  const home = tempHome();
  const keep = store.createChat(home, { title: "Keep me" });
  const gone = store.createChat(home, { title: "Delete me" });
  const removed: string[] = [];
  const { runner, started } = fakeRunner();
  runner.removeChat = (id) => removed.push(id);
  const r = applyPhonePush(home, {
    prompts: [{ id: "p1", chatId: `../chats/${keep.id}`, text: "hi" }],
    deletedChatIds: [`../chats/${keep.id}`, "../secrets/phone-sync-seen", gone.id],
  }, runner);
  assert.equal(started.length, 0);
  assert.equal(r.failed[0]?.error, "Not a chat id.");
  assert.deepEqual(removed, [gone.id]);
  assert.equal(r.deletedChats, 1);
  assert.ok(store.getChat(home, keep.id));
});
