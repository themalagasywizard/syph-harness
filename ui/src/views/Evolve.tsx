import { useEffect, useMemo, useState } from "react";
import { AlertTriangle, Check, ChevronDown, ChevronUp, FlaskConical, Gauge, RotateCcw, ShieldCheck, Sparkles, Trash2, TrendingUp, X } from "lucide-react";
import { useApp } from "../App";
import { ModelPicker } from "../components/ModelPicker";
import { api, relTime, type EvalSummary, type Job, type Proposal } from "../api";

function Spark({ data }: { data: number[] }) {
  if (data.length < 2) return <div className="spark-empty">Run evals twice to see a trend.</div>;
  const w = 300, h = 64, min = Math.min(...data) - 0.02, max = Math.max(...data) + 0.02;
  const pts = data.map((v, i) => [(i / (data.length - 1)) * w, h - ((v - min) / (max - min || 1)) * h]);
  const line = pts.map(([x, y], i) => `${i ? "L" : "M"}${x.toFixed(1)},${y.toFixed(1)}`).join(" ");
  return (
    <svg className="spark" viewBox={`0 0 ${w} ${h}`} preserveAspectRatio="none" aria-label="Eval score trend">
      <path d={`${line} L${w},${h} L0,${h} Z`} fill="var(--accent)" fillOpacity="0.08" />
      <path d={line} fill="none" stroke="var(--accent)" strokeWidth="1.5" vectorEffect="non-scaling-stroke" />
    </svg>
  );
}

function Diff({ text }: { text: string }) {
  const [expanded, setExpanded] = useState(false);
  const lines = useMemo(() => text.split("\n").filter((l) => !/^(---|\+\+\+|=+$|Index:)/.test(l)), [text]);
  const collapsible = lines.length > 18;
  const visible = collapsible && !expanded ? lines.slice(0, 12) : lines;
  return (
    <div>
      <pre className="diff">
        {visible.map((l, i) => (
          <div key={i} className={l.startsWith("+") ? "add" : l.startsWith("-") ? "del" : l.startsWith("@@") ? "hunk" : ""}>{l || " "}</div>
        ))}
      </pre>
      {collapsible && (
        <button className="btn ghost sm" style={{ marginTop: 6 }} onClick={() => setExpanded(!expanded)}>
          {expanded ? <><ChevronUp size={14} /> Show less</> : <><ChevronDown size={14} /> Show all {lines.length} lines</>}
        </button>
      )}
    </div>
  );
}

const pct = (x: number) => `${Math.round(x * 100)}%`;

/** Plain-English summary of what files a proposal touches so non-technical users see the scope at a glance. */
function describeScope(p: Proposal): string {
  const changes = p.changes ?? [];
  if (!changes.length) return "";
  return changes
    .map((c) => {
      const action = c.before === null ? "Adds" : c.after === null ? "Removes" : "Updates";
      const skill = c.path.match(/^skills\/([\w-]+)\//);
      if (skill) return `${action} skill “${skill[1]}”`;
      if (c.path === "memory/user.md") return `${action} personal memory`;
      if (c.path.startsWith("memory/project-")) return `${action} project memory`;
      if (c.path === "prompts/system.md") return `${action} core system instructions (used in every chat)`;
      if (c.path.startsWith("profiles/")) return `${action} model settings (${c.path.replace(/^profiles\/|\.json$/g, "")})`;
      if (c.path.startsWith("extensions/")) return `${action} custom tool (${c.path.replace(/^extensions\/|\.ts$/g, "")})`;
      if (c.path.startsWith("ui/")) return `${action} interface button/page`;
      return `${action} ${c.path}`;
    })
    .join(" · ");
}

function TrustBadge({ p }: { p: Proposal }) {
  if (p.status !== "pending") return null;
  if (p.stale) return <span className="kind status-failed">Outdated</span>;
  if (p.gate?.passed) return <span className="kind status-accepted"><ShieldCheck size={12} style={{ verticalAlign: -2, marginRight: 3 }} />Tested & proven</span>;
  if (p.gate && !p.gate.passed) return <span className="kind status-failed">Did not pass evals</span>;
  if (p.source === "agent") return <span className="kind">From your chat</span>;
  return <span className="kind status-rolled_back">Untested suggestion</span>;
}

function GateLine({ p }: { p: Proposal }) {
  const g = p.gate;
  if (!g) {
    return (
      <span className="delta none">
        {p.source === "agent" ? "Proposed during chat" : "Not tested on evals yet"}
      </span>
    );
  }
  const d = Math.round(g.delta * 1000) / 10;
  return (
    <span className={`delta ${g.passed ? "" : "bad"}`} title={g.notes.join(" ")}>
      <TrendingUp size={14} /> {pct(g.baseline)} → {pct(g.candidate)} ({d >= 0 ? "+" : ""}{d} pts){g.regressions.length ? `, ${g.regressions.length} regressed` : ""}{g.passed ? "" : " · did not pass"}
    </span>
  );
}

function JobLog({ job }: { job: Job }) {
  return (
    <div className="job">
      <div className="job-head">
        <span className={`status-dot ${job.status === "running" ? "running" : job.status === "done" ? "ok" : "error"}`} />
        <span className="name">{job.title}</span>
        <span className="sub" style={{ marginLeft: "auto" }}>{job.status === "running" ? "Running…" : job.status === "done" ? "Done" : "Failed"}</span>
      </div>
      <pre className="job-log">{job.log.slice(-14).join("\n") || "Starting…"}</pre>
    </div>
  );
}

export function EvolveView() {
  const { state, jobs, tick, refresh } = useApp();
  const [items, setItems] = useState<Proposal[]>([]);
  const [evals, setEvals] = useState<{ cases: { id: string; heldOut: boolean }[]; history: EvalSummary[] }>({ cases: [], history: [] });
  const [filter, setFilter] = useState<"pending" | "history">("pending");
  const [model, setModel] = useState<string | undefined>();
  const [busy, setBusy] = useState<string | null>(null);
  const [rejectingId, setRejectingId] = useState<string | null>(null);
  const [rejectNote, setRejectNote] = useState("");

  const load = () => {
    api.get<Proposal[]>("/proposals").then(setItems);
    api.get<typeof evals>("/evals").then(setEvals);
  };
  useEffect(load, [tick]);
  useEffect(() => {
    if (!model && state) setModel(state.config.defaults.chatModel);
  }, [state, model]);
  const jobList = useMemo(() => Object.values(jobs).sort((a, b) => b.startedAt.localeCompare(a.startedAt)), [jobs]);
  const running = jobList.find((j) => j.status === "running");
  useEffect(() => {
    if (jobList[0]?.status !== "running") load();
  }, [jobList[0]?.status]);

  const decide = async (id: string, decision: string, note?: string) => {
    setBusy(id);
    try {
      await api.post(`/proposals/${id}/${decision}`, { model, ...(note?.trim() ? { note: note.trim() } : {}) });
      if (rejectingId === id) {
        setRejectingId(null);
        setRejectNote("");
      }
    } catch (e) {
      alert((e as Error).message);
    }
    setBusy(null);
    load();
    refresh();
  };

  const cleanup = async (mode: "stale" | "unmeasured") => {
    setBusy(mode);
    try {
      await api.post("/proposals/cleanup", { mode });
    } catch (e) {
      alert((e as Error).message);
    }
    setBusy(null);
    load();
    refresh();
  };

  const history = evals.history.filter((h) => !model || h.model === model);
  const scores = history.map((e) => e.score);
  const latest = history.at(-1);
  const first = history[0];
  const accepted = items.filter((p) => p.status === "accepted").length;
  const rolledBack = items.filter((p) => p.status === "rolled_back").length;
  const pendingItems = items.filter((p) => p.status === "pending");
  const staleCount = pendingItems.filter((p) => p.stale).length;
  const unmeasuredCount = pendingItems.filter((p) => p.source === "reflector" && !p.gate?.passed).length;
  const shown = items.filter((p) => (filter === "pending" ? p.status === "pending" : p.status !== "pending"));

  return (
    <div className="page">
      <div className="page-inner">
        <div className="page-head">
          <div>
            <h2>Evolve</h2>
            <p>Syph proposes targeted improvements to its skills, memory and settings. Accepted changes teach Syph what works; nothing changes until you approve it.</p>
          </div>
        </div>

        <div className="evolve-bar">
          <span className="hint">Improving</span>
          <ModelPicker value={model} onChange={setModel} align="left" up={false} />
          <div className="spacer" />
          <button className="btn tonal" disabled={!!running} onClick={() => api.post("/evals/run", { model })}><FlaskConical size={18} /> Run evals</button>
          <button className="btn primary" disabled={!!running} onClick={() => api.post("/evolve/run", { model })}><Sparkles size={18} /> Improve now</button>
        </div>

        {jobList.slice(0, 1).map((j) => <JobLog key={j.id} job={j} />)}

        <div className="stats">
          <div className="stat-card">
            <div className="k">Eval score{history.length ? ` · last ${Math.min(history.length, 12)} runs` : ""}</div>
            <div style={{ display: "flex", alignItems: "baseline", gap: 10 }}>
              <div className="v">{latest ? pct(latest.score) : "—"}</div>
              {latest && first && latest !== first && <div className="d"><TrendingUp size={13} style={{ verticalAlign: -2 }} /> {latest.score >= first.score ? "+" : ""}{Math.round((latest.score - first.score) * 100)} pts</div>}
            </div>
            <Spark data={scores.slice(-12)} />
            {latest && <div className="hint">Held-out {pct(latest.heldOutScore)} · {relTime(latest.startedAt)}</div>}
          </div>
          <div className="stat-card">
            <div className="k">Eval cases</div>
            <div className="v">{evals.cases.length}</div>
            <div className="hint">{evals.cases.filter((c) => c.heldOut).length} held out from the reflector</div>
          </div>
          <div className="stat-card">
            <div className="k">Changes accepted</div>
            <div className="v">{accepted}</div>
            <div className="hint">{rolledBack} rolled back · today ${((state?.spend.evolve ?? 0)).toFixed(2)} spent on evolve</div>
          </div>
        </div>

        <div className="tabs" style={{ display: "flex", alignItems: "center", gap: 8, flexWrap: "wrap" }}>
          <button className={`tab ${filter === "pending" ? "active" : ""}`} onClick={() => setFilter("pending")}>Waiting for you ({pendingItems.length})</button>
          <button className={`tab ${filter === "history" ? "active" : ""}`} onClick={() => setFilter("history")}>History ({items.filter((p) => p.status !== "pending").length})</button>
          {filter === "pending" && staleCount > 0 && (
            <button className="btn ghost sm" style={{ marginLeft: "auto" }} disabled={!!busy} onClick={() => cleanup("stale")}>
              <Trash2 size={14} /> Clear outdated ({staleCount})
            </button>
          )}
          {filter === "pending" && staleCount === 0 && unmeasuredCount >= 2 && (
            <button className="btn ghost sm" style={{ marginLeft: "auto" }} disabled={!!busy} onClick={() => cleanup("unmeasured")}>
              <Trash2 size={14} /> Clear untested ({unmeasuredCount})
            </button>
          )}
        </div>

        {shown.length === 0 && <div className="empty">{filter === "pending" ? "Nothing waiting. Rate answers in chat, then press Improve now." : "No decisions yet."}</div>}
        {shown.map((p) => {
          const scope = describeScope(p);
          const untestedReflector = p.status === "pending" && p.source === "reflector" && !p.gate?.passed;
          return (
            <div key={p.id} className="proposal" style={p.stale ? { opacity: 0.72 } : undefined}>
              <div className="proposal-head">
                <span className="kind">{p.kind}</span>
                <TrustBadge p={p} />
                <span className="target">{p.title}</span>
                {p.status !== "pending" && <span className={`kind status-${p.status}`}>{p.status.replace("_", " ")}</span>}
                <span className="when">{p.source === "reflector" ? "Auto-review" : p.source === "agent" ? "From chat" : "You"} · {relTime(p.createdAt)}</span>
              </div>
              {scope && <div className="hint" style={{ marginTop: 6, fontWeight: 500 }}>{scope}</div>}
              <p className="reason">{p.reason}</p>
              {p.status === "pending" && p.stale && (
                <p className="hint" style={{ color: "var(--err)", margin: "0 0 10px" }}>
                  <AlertTriangle size={13} style={{ verticalAlign: -2, marginRight: 5 }} />
                  This file changed after this suggestion was created, so it can no longer be applied cleanly. Delete it.
                </p>
              )}
              {p.status === "pending" && !p.stale && (p.conflictsWith?.length ?? 0) > 0 && (
                <p className="hint" style={{ color: "var(--warn)", margin: "0 0 10px" }}>
                  <AlertTriangle size={13} style={{ verticalAlign: -2, marginRight: 5 }} />
                  Touches the same file as {p.conflictsWith!.length} other waiting suggestion{p.conflictsWith!.length > 1 ? "s" : ""} — accepting one will replace or outdate the others.
                </p>
              )}
              {p.status === "pending" && !p.stale && p.warnings?.map((w, i) => (
                <p key={i} className="hint" style={{ margin: "0 0 8px" }}>{w}</p>
              ))}
              {p.status !== "pending" && p.decisionNote && (
                <p className="hint" style={{ margin: "0 0 8px" }}>Note: {p.decisionNote}</p>
              )}
              <Diff text={p.diff} />
              {p.gate?.notes.length ? <p className="hint" style={{ marginTop: 8 }}>{p.gate.notes.join(" ")}</p> : null}
              {p.status === "pending" && rejectingId === p.id && (
                <div className="feedback" style={{ flexWrap: "wrap", marginTop: 10 }}>
                  {["Too specific", "Too verbose", "Wrong rule"].map((preset) => (
                    <button key={preset} className="btn tonal sm" disabled={busy === p.id} onClick={() => decide(p.id, "reject", preset)}>
                      {preset}
                    </button>
                  ))}
                  <input
                    className="input"
                    style={{ flex: "1 1 200px", background: "var(--bg)" }}
                    placeholder="Optional note (teaches Syph what to avoid)…"
                    value={rejectNote}
                    onChange={(e) => setRejectNote(e.target.value)}
                    onKeyDown={(e) => {
                      if (e.key === "Enter") decide(p.id, "reject", rejectNote);
                      if (e.key === "Escape") { setRejectingId(null); setRejectNote(""); }
                    }}
                    autoFocus
                  />
                  <button className="btn primary sm" disabled={busy === p.id} onClick={() => decide(p.id, "reject", rejectNote)}>
                    Confirm reject
                  </button>
                  <button className="btn ghost sm" disabled={busy === p.id} onClick={() => { setRejectingId(null); setRejectNote(""); }}>
                    Cancel
                  </button>
                </div>
              )}
              <div className="proposal-foot">
                <GateLine p={p} />
                {p.status === "pending" && (
                  <>
                    <button className="btn ghost sm" title="Delete permanently" disabled={busy === p.id} onClick={() => decide(p.id, "delete")}><Trash2 size={15} /> Delete</button>
                    {!p.stale && (
                      <button
                        className="btn ghost sm"
                        disabled={busy === p.id}
                        onClick={() => {
                          if (rejectingId === p.id) { setRejectingId(null); setRejectNote(""); }
                          else { setRejectingId(p.id); setRejectNote(""); }
                        }}
                      >
                        <X size={16} /> Reject
                      </button>
                    )}
                    {!p.stale && !p.gate && p.kind !== "ui" && (
                      <button className={`btn ${untestedReflector ? "primary" : "tonal"} sm`} disabled={!!running || busy === p.id} onClick={() => decide(p.id, "gate")}>
                        <Gauge size={16} /> Test on evals
                      </button>
                    )}
                    {!p.stale && (
                      <button className={`btn ${untestedReflector || (p.gate && !p.gate.passed) ? "tonal" : "primary"} sm`} disabled={busy === p.id} onClick={() => decide(p.id, "accept")}>
                        <Check size={16} /> Accept
                      </button>
                    )}
                  </>
                )}
                {p.status === "accepted" && <button className="btn ghost sm" disabled={busy === p.id} onClick={() => decide(p.id, "rollback")}><RotateCcw size={16} /> Roll back</button>}
                {p.status !== "pending" && p.status !== "accepted" && (
                  <button className="btn ghost sm" title="Remove from history" disabled={busy === p.id} onClick={() => decide(p.id, "delete")}><Trash2 size={15} /> Delete</button>
                )}
              </div>
            </div>
          );
        })}
      </div>
    </div>
  );
}
