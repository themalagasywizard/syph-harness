import { useEffect, useState } from "react";
import { Check, LogIn, LogOut, X } from "lucide-react";
import { api } from "../api";
import { resetModels } from "./ModelPicker";

interface ChatGptStatus {
  connected: boolean;
  email?: string;
  plan?: string;
  pending?: boolean;
  manual?: boolean;
  authUrl?: string;
  error?: string;
}

const planName = (p?: string) => (p ? p.charAt(0).toUpperCase() + p.slice(1) : "");

/**
 * Sign in with a ChatGPT Plus/Pro account (the Codex CLI's OAuth flow). The browser comes back to
 * localhost:1455 on its own; if that fails, paste the address it lands on.
 */
export function ChatGptConnect({ onChange }: { onChange: () => void }) {
  const [status, setStatus] = useState<ChatGptStatus | null>(null);
  const [busy, setBusy] = useState(false);
  const [pasted, setPasted] = useState("");
  const [error, setError] = useState<string>();

  useEffect(() => {
    api.get<ChatGptStatus>("/chatgpt").then(setStatus).catch(() => setStatus({ connected: false }));
  }, []);

  // While the browser is out signing in, watch for it to come back.
  useEffect(() => {
    if (!status?.pending) return;
    const t = setInterval(async () => {
      const s = await api.get<ChatGptStatus>("/chatgpt").catch(() => null);
      if (!s) return;
      setStatus(s);
      if (s.connected && !s.pending) {
        resetModels();
        onChange();
      }
    }, 2000);
    return () => clearInterval(t);
  }, [status?.pending, onChange]);

  const act = async (fn: () => Promise<ChatGptStatus>, after?: (s: ChatGptStatus) => void) => {
    setBusy(true);
    setError(undefined);
    try {
      const s = await fn();
      setStatus(s);
      after?.(s);
    } catch (e) {
      setError((e as Error).message);
    }
    setBusy(false);
  };

  const signIn = () =>
    act(
      () => api.post<ChatGptStatus>("/chatgpt/login"),
      (s) => s.authUrl && window.open(s.authUrl, "_blank", "noopener"),
    );
  const done = () => {
    resetModels();
    onChange();
  };

  if (!status) return null;

  return (
    <div className="field" style={{ marginTop: 14, marginBottom: 0 }}>
      <label>Account</label>
      {status.connected && !status.pending ? (
        <div className="key-row">
          <span className="key-check ok" style={{ margin: 0 }}>
            <Check size={14} /> Signed in{status.email ? ` as ${status.email}` : ""}{status.plan ? ` · ${planName(status.plan)}` : ""}
          </span>
          <div className="spacer" />
          <button className="btn ghost sm" disabled={busy} onClick={signIn}>
            <LogIn size={14} /> Sign in again
          </button>
          <button className="btn ghost sm danger" disabled={busy} onClick={() => act(() => api.del<ChatGptStatus>("/chatgpt"), done)}>
            <LogOut size={14} /> Sign out
          </button>
        </div>
      ) : status.pending ? (
        <>
          <div className="key-row">
            <span className="hint">
              Finish signing in in your browser.{" "}
              <a href={status.authUrl} target="_blank" rel="noreferrer">
                Open the sign-in page again
              </a>
            </span>
            <div className="spacer" />
            <button className="btn ghost sm" disabled={busy} onClick={() => act(() => api.post<ChatGptStatus>("/chatgpt/cancel"))}>
              <X size={14} /> Cancel
            </button>
          </div>
          <form
            className="key-row"
            style={{ marginTop: 8 }}
            onSubmit={(e) => {
              e.preventDefault();
              if (pasted.trim() && !busy) act(() => api.post<ChatGptStatus>("/chatgpt/complete", { url: pasted }), () => (setPasted(""), done()));
            }}
          >
            <input className="input" spellCheck={false} placeholder="http://localhost:1455/auth/callback?code=…" value={pasted} onChange={(e) => setPasted(e.target.value)} />
            <button className="btn tonal" type="submit" disabled={!pasted.trim() || busy}>
              Finish
            </button>
          </form>
          <span className="hint">
            {status.manual
              ? "Another app (likely the Codex CLI) is using port 1455, so Syph can't catch the sign-in on its own. After you sign in, copy the whole address from the browser's address bar and paste it here."
              : "If the browser shows a page that can't be reached after you sign in, copy its whole address and paste it here."}
          </span>
          {status.error && <div className="key-check bad">{status.error}</div>}
        </>
      ) : (
        <>
          <div className="key-row">
            <button className="btn tonal" disabled={busy} onClick={signIn}>
              <LogIn size={14} /> Sign in with ChatGPT
            </button>
          </div>
          <span className="hint">
            Uses your ChatGPT Plus or Pro plan the way the Codex CLI does, so replies count against your plan's limits instead of an API bill. OpenAI tolerates this but doesn't officially support it, so it can stop working at any time; your other providers are unaffected. Tokens are kept in the secrets folder of your Syph data folder.
          </span>
        </>
      )}
      {error && <div className="key-check bad">{error}</div>}
    </div>
  );
}
