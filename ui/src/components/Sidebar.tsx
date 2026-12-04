import { useCallback, useRef, useState } from "react";
import { BookOpen, Clock, Dna, FolderClosed, Loader2, Menu, Pin, PinOff, Plug, Plus, Search, Settings, Smartphone, Trash2 } from "lucide-react";
import { useApp, type View } from "../App";
import { api, type ChatSummary } from "../api";
import { Mark, Wordmark } from "./Logo";
import { ExtIcon, Slot, useSidebarPages } from "../ext";
import { shell } from "./TitleBar";
import { openProject } from "../views/Projects";
import { SearchBox, SearchResults, useSearchResults, useSearchShortcut, type SearchResult } from "./Search";

export function Sidebar({ view, collapsed, toggle }: { view: View; collapsed: boolean; toggle: () => void }) {
  const { state, go, refresh } = useApp();
  const pages = useSidebarPages();
  const [query, setQuery] = useState("");
  const [active, setActive] = useState(0);
  const inputRef = useRef<HTMLInputElement>(null);
  const { results, ws, searching } = useSearchResults(query);
  const focusSearch = useCallback(() => {
    if (!collapsed) return inputRef.current?.select();
    toggle();
    setTimeout(() => inputRef.current?.focus(), 220);
  }, [collapsed, toggle]);
  useSearchShortcut(focusSearch);
  const changeQuery = (q: string) => {
    setQuery(q);
    setActive(0);
  };
  const openResult = (r: SearchResult) => {
    go(r.view);
    changeQuery("");
    inputRef.current?.blur();
  };
  const onSearchKey = (e: React.KeyboardEvent) => {
    if (e.key === "Escape") {
      changeQuery("");
      inputRef.current?.blur();
    } else if (e.key === "ArrowDown" && results.length) {
      e.preventDefault();
      setActive((active + 1) % results.length);
    } else if (e.key === "ArrowUp" && results.length) {
      e.preventDefault();
      setActive((active - 1 + results.length) % results.length);
    } else if (e.key === "Enter" && results[active]) {
      openResult(results[active]);
    }
  };
  const searching_ = !collapsed && !!ws.length;
  const chats = state?.chats ?? [];
  const colorOf = (id?: string) => state?.projects.find((p) => p.id === id)?.color ?? "var(--faint)";
  const item = (active: boolean, onClick: () => void, icon: React.ReactNode, label: string, badge?: number) => (
    <button className={`nav-item ${active ? "active" : ""}`} onClick={onClick} title={label}>
      {icon}
      <span className="nav-label">{label}</span>
      {!!badge && <span className="badge">{badge}</span>}
    </button>
  );

  // Pinned: every project, then the chats you pinned. Recent: chats outside a project.
  // Tasks: chats a scheduled task started. A pinned chat shows only under Pinned.
  const isTask = (c: ChatSummary) => c.origin === "task" || !!c.progressKey?.startsWith("task-");
  const projects = state?.projects ?? [];
  const pinned = chats.filter((c) => c.pinned && c.role !== "coordinator");
  const recent = chats.filter((c) => !c.pinned && !c.projectId && !c.role && !isTask(c));
  const tasks = chats.filter((c) => !c.pinned && isTask(c));

  // A project opens on its coordinator chat, like the Projects page; its settings stay one click away there.
  const coordinatorOf = (pid: string) => chats.find((c) => c.role === "coordinator" && c.projectId === pid);
  const openProjectChat = (pid: string) => {
    const c = coordinatorOf(pid);
    if (c) go({ kind: "chat", chatId: c.id });
    else openProject(go, pid);
  };
  const isProjectOpen = (pid: string) =>
    (view.kind === "projects" && view.projectId === pid) || (view.kind === "chat" && !!view.chatId && view.chatId === coordinatorOf(pid)?.id);
  const projectActivity = (pid: string) => {
    const inProj = chats.filter((c) => c.projectId === pid);
    const working = inProj.filter((c) => c.status === "running" || (c.role === "thread" && !c.resolved && c.threadState === "queued"));
    const waiting = inProj.filter((c) => c.status === "waiting");
    return { working, waiting };
  };

  const setPinned = async (id: string, pin: boolean) => {
    await api.patch(`/chats/${id}`, { pinned: pin });
    refresh();
  };
  const chatRow = (c: ChatSummary) => (
    <div key={c.id} className={`nav-item chat-row ${view.kind === "chat" && view.chatId === c.id ? "active" : ""}`} onClick={() => go({ kind: "chat", chatId: c.id })} role="button" tabIndex={0} title={c.title}>
      <span className="dot" style={{ background: colorOf(c.projectId) }} />
      <span className="t">{c.title}</span>
      {c.status && <span className={`live-dot ${c.status}`} title={c.status === "waiting" ? "Waiting for your approval" : "Working"} />}
      <button className="row-del row-pin" aria-label={c.pinned ? "Unpin chat" : "Pin chat"} title={c.pinned ? "Unpin" : "Pin"} onClick={(e) => { e.stopPropagation(); setPinned(c.id, !c.pinned); }}>{c.pinned ? <PinOff size={14} /> : <Pin size={14} />}</button>
      <button className="row-del" aria-label="Delete chat" onClick={(e) => { e.stopPropagation(); remove(c.id); }}><Trash2 size={14} /></button>
    </div>
  );

  const remove = async (id: string) => {
    await api.del(`/chats/${id}`);
    if (view.kind === "chat" && view.chatId === id) go({ kind: "chat" });
    refresh();
  };

  return (
    <aside className={`sidebar ${collapsed ? "collapsed" : ""}`}>
      {/* In the desktop app the title bar holds the toggle and the name instead. */}
      {!shell && <div className="brand">
        <button className="icon-btn" onClick={toggle} aria-label="Toggle sidebar">{collapsed ? <Mark size={20} /> : <Menu size={20} />}</button>
        {!collapsed && <Wordmark />}
      </div>}

      <button className="new-chat" onClick={() => go({ kind: "chat" })} title="New chat">
        <Plus size={20} />
        {!collapsed && <span>New chat</span>}
      </button>

      {collapsed ? (
        <button className="new-chat side-search-icon" onClick={focusSearch} title="Search (Ctrl K)" aria-label="Search"><Search size={18} /></button>
      ) : (
        <SearchBox query={query} setQuery={changeQuery} inputRef={inputRef} onKeyDown={onSearchKey} />
      )}

      {searching_ && <SearchResults results={results} ws={ws} active={active} setActive={setActive} open={openResult} searching={searching} />}

      <div className="side-main" hidden={searching_}>

      <nav className="nav">
        {item(view.kind === "projects", () => go({ kind: "projects" }), <FolderClosed size={18} />, "Projects")}
        {item(view.kind === "tasks", () => go({ kind: "tasks" }), <Clock size={18} />, "Tasks")}
        {item(view.kind === "skills", () => go({ kind: "skills" }), <BookOpen size={18} />, "Skills")}
        {item(view.kind === "evolve", () => go({ kind: "evolve" }), <Dna size={18} />, "Evolve", state?.pendingProposals)}
        {item(view.kind === "connectors", () => go({ kind: "connectors" }), <Plug size={18} />, "Connectors")}
        {pages.map(({ ext, page }) => <span key={`${ext}/${page.id}`}>{item(view.kind === "page" && view.ext === ext && view.id === page.id, () => go({ kind: "page", ext, id: page.id }), <ExtIcon name={page.icon} size={18} />, page.label)}</span>)}
        <Slot name="sidebar" ctx={{ projectId: view.kind === "projects" ? view.projectId : view.kind === "chat" ? view.projectId : undefined }} variant="nav" />
      </nav>

      <div className="recent nav">
        <div className="section-label">Pinned</div>
        {projects.length === 0 && pinned.length === 0 && <div className="hint side-empty">Projects and pinned chats show here.</div>}
        {projects.map((p) => {
          const { working, waiting } = projectActivity(p.id);
          const tip = working.length
            ? `${p.name} — working: ${working.map((c) => c.title).join(", ")}${waiting.length ? ` (${waiting.length} waiting for approval)` : ""}`
            : waiting.length
              ? `${p.name} — waiting for your approval: ${waiting.map((c) => c.title).join(", ")}`
              : p.name;
          return (
            <div key={p.id} className={`nav-item chat-row proj-row ${isProjectOpen(p.id) ? "active" : ""}`} onClick={() => openProjectChat(p.id)} role="button" tabIndex={0} title={tip}>
              <FolderClosed size={15} className="row-icon" style={{ color: p.color ?? "var(--faint)" }} />
              <span className="t">{p.name}</span>
              {working.length > 0 ? (
                <span className="proj-activity" aria-label={`Working (${working.length})`}>
                  <Loader2 size={14} className="spin proj-spin" style={{ color: waiting.length ? "var(--warn)" : p.color ?? "var(--accent)" }} />
                  {working.length > 1 && <span className="proj-activity-count">{working.length}</span>}
                </span>
              ) : (
                waiting.length > 0 && <span className="live-dot waiting proj-wait-dot" title="Waiting for your approval" />
              )}
            </div>
          );
        })}
        {pinned.map(chatRow)}

        <div className="section-label">Recent</div>
        {recent.length === 0 && <div className="hint side-empty">No chats yet.</div>}
        {recent.slice(0, 60).map(chatRow)}

        {tasks.length > 0 && <>
          <div className="section-label">Tasks</div>
          {tasks.slice(0, 30).map(chatRow)}
        </>}
      </div>
      </div>

      <div className="sidebar-foot nav">
        {item(view.kind === "phone" || (view.kind === "settings" && view.section === "phone"), () => go({ kind: "phone" }), <Smartphone size={18} />, "Connect phone")}
        {item(view.kind === "settings" && view.section !== "phone", () => go({ kind: "settings" }), <Settings size={18} />, "Settings")}
      </div>
    </aside>
  );
}
