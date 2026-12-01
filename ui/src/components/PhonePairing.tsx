import { useCallback, useEffect, useRef, useState } from "react";
import { Check, Copy, Globe, QrCode, RefreshCw, Smartphone, Trash2, Wifi, X } from "lucide-react";
import { api, relTime } from "../api";
import { Toggle } from "./Toggle";

interface Device {
  id: string;
  name: string;
  createdAt: string;
  lastSeen?: string;
}
interface Endpoint {
  ip: string;
  url: string;
  kind: "lan" | "tailscale" | "mdns";
  iface: string;
}
interface PhoneStatus {
  listening: boolean;
  port: number | null;
  serverId?: string;
  computer?: string;
  addresses: string[];
  endpoints?: Endpoint[];
  tailscale?: string | null;
  shareKeysForOffline?: boolean;
  pairing: { expiresAt: string } | null;
  devices: Device[];
}
interface Pairing {
  link: string;
  url: string;
  urls?: string[];
  endpoints?: Endpoint[];
  svg: string;
  expiresAt: string;
}

/** Show a QR code the Syph iPhone app scans to pair, list paired phones, and manage offline sync. */
export function PhonePairing({ autoStart = false }: { autoStart?: boolean }) {
  const [status, setStatus] = useState<PhoneStatus | null>(null);
  const [pairing, setPairing] = useState<Pairing | null>(null);
  const [busy, setBusy] = useState(false);
  const [copied, setCopied] = useState(false);
  const [error, setError] = useState<string>();
  const [now, setNow] = useState(Date.now());
  const autoStarted = useRef(false);

  const load = useCallback(() => api.get<PhoneStatus>("/phone").then(setStatus).catch((e) => setError(e.message)), []);

  const start = useCallback(async () => {
    setBusy(true);
    setError(undefined);
    try {
      const next = await api.post<Pairing>("/phone/pair");
      setPairing(next);
      setNow(Date.now());
      load();
    } catch (e) {
      setError((e as Error).message);
    }
    setBusy(false);
  }, [load]);

  useEffect(() => {
    load();
  }, [load]);

  useEffect(() => {
    if (!autoStart || autoStarted.current || !status) return;
    autoStarted.current = true;
    start();
  }, [autoStart, status, start]);

  // While a QR is showing: tick the countdown, and notice when the phone has paired.
  useEffect(() => {
    if (!pairing) return;
    const t = setInterval(async () => {
      setNow(Date.now());
      const s = await api.get<PhoneStatus>("/phone").catch(() => null);
      if (!s) return;
      setStatus(s);
      if (!s.pairing) setPairing(null);
    }, 1500);
    return () => clearInterval(t);
  }, [pairing]);

  const cancel = async () => {
    setPairing(null);
    setStatus(await api.del<PhoneStatus>("/phone/pair"));
  };
  const remove = async (id: string) => setStatus(await api.del<PhoneStatus>(`/phone/devices/${id}`));
  const toggleShareKeys = async (on: boolean) => {
    try {
      setStatus(await api.put<PhoneStatus>("/phone/options", { shareKeysForOffline: on }));
    } catch (e) {
      setError((e as Error).message);
    }
  };
  const copyLink = async () => {
    if (!pairing) return;
    try {
      await navigator.clipboard.writeText(pairing.link);
      setCopied(true);
      setTimeout(() => setCopied(false), 1800);
    } catch {
      /* clipboard blocked */
    }
  };

  const left = pairing ? Math.max(0, Math.round((Date.parse(pairing.expiresAt) - now) / 1000)) : 0;
  const endpoints = (pairing?.endpoints ?? status?.endpoints ?? []).filter((e) => e.kind !== "mdns");

  return (
    <div className="card">
      <div className="provider">
        <div className="pi"><Smartphone size={20} /></div>
        <div style={{ minWidth: 0 }}>
          <h3>Syph on your iPhone</h3>
          <p>
            Pair once with a QR code. After that, your iPhone reconnects automatically over Wi-Fi (even if your IP changes) or Tailscale, works standalone when offline, and syncs everything once connected.
          </p>

          {!!endpoints.length && (
            <div className="pair-endpoints">
              {endpoints.map((ep) => (
                <span key={ep.url} className={`pair-chip ${ep.kind}`}>
                  {ep.kind === "tailscale" ? <Globe size={12} /> : <Wifi size={12} />}
                  <span>{ep.kind === "tailscale" ? "Tailscale · works anywhere" : ep.iface || "Wi-Fi"}</span>
                  <code>{ep.ip}{status?.port ? `:${status.port}` : ""}</code>
                </span>
              ))}
            </div>
          )}

          {pairing ? (
            <div className="pair-box">
              <div className="pair-qr" dangerouslySetInnerHTML={{ __html: pairing.svg }} aria-label="Pairing QR code" />
              <div className="pair-steps">
                <ol>
                  <li>Open Syph on your iPhone.</li>
                  <li>Tap <b>Scan QR code</b> (or point the Camera app here).</li>
                  <li>Once paired, your phone remembers this computer and reconnects automatically.</li>
                </ol>
                <span className="hint">
                  {left > 0 ? `Code works for ${Math.floor(left / 60)}:${String(left % 60).padStart(2, "0")} more, once.` : "This code has expired."}{" "}
                  Primary: <code>{pairing.url}</code>
                </span>
                <div className="row-actions" style={{ justifyContent: "flex-start", marginTop: 12, flexWrap: "wrap" }}>
                  <button className="btn ghost sm" onClick={start} disabled={busy}><RefreshCw size={14} /> New code</button>
                  <button className="btn ghost sm" onClick={copyLink}>{copied ? <><Check size={14} /> Copied</> : <><Copy size={14} /> Copy link</>}</button>
                  <button className="btn ghost sm" onClick={cancel}><X size={14} /> Cancel</button>
                </div>
              </div>
            </div>
          ) : (
            <div style={{ marginTop: 14 }}>
              <button className="btn primary" onClick={start} disabled={busy}>
                <QrCode size={16} /> {busy ? "Starting…" : status?.devices.length ? "Pair another phone" : "Show QR code"}
              </button>
            </div>
          )}

          {error && <div className="key-check bad">{error}</div>}

          <div className="list" style={{ marginTop: 16 }}>
            <div className="row" style={{ gridTemplateColumns: "1fr auto" }}>
              <div style={{ minWidth: 0 }}>
                <div className="name">Share keys with iPhone</div>
                <div className="sub wrap">
                  Off by default. When on, paired phones copy your OpenRouter, MiniMax and Gemini keys into their Keychain so they can chat on their own while this computer is away. Leave it off to add keys on the phone yourself.
                </div>
              </div>
              <Toggle on={!!status?.shareKeysForOffline} onChange={toggleShareKeys} label="Share keys with iPhone" />
            </div>
          </div>

          {!!status?.devices.length && (
            <div className="list" style={{ marginTop: 14 }}>
              {status.devices.map((d) => (
                <div key={d.id} className="row" style={{ gridTemplateColumns: "20px 1fr auto" }}>
                  <Smartphone size={16} color="var(--muted)" />
                  <div style={{ minWidth: 0 }}>
                    <div className="name">{d.name}</div>
                    <div className="sub">Paired {relTime(d.createdAt)}{d.lastSeen ? ` · last synced ${relTime(d.lastSeen)}` : ""}</div>
                  </div>
                  <button className="btn ghost sm danger" onClick={() => remove(d.id)}><Trash2 size={14} /> Remove</button>
                </div>
              ))}
            </div>
          )}
          {status?.listening && (
            <span className="hint" style={{ display: "block", marginTop: 10 }}>
              Listening on port {status.port} with automatic Bonjour &amp; LAN discovery. Removing a phone cuts it off at once.
            </span>
          )}
        </div>
      </div>
    </div>
  );
}

/** Dedicated full-page Connect Phone view opened directly from the sidebar. */
export function PhoneView() {
  return (
    <div className="page">
      <div className="page-inner" style={{ maxWidth: 780 }}>
        <div className="page-head">
          <div>
            <h2>Connect phone</h2>
            <p>Pair your iPhone once for automatic reconnection and seamless standalone sync.</p>
          </div>
        </div>
        <PhonePairing autoStart />
      </div>
    </div>
  );
}
