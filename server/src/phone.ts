// Phone access: pair the Syph iPhone app by scanning a QR code, then let it reconnect seamlessly
// over Wi-Fi (including automatic LAN discovery when DHCP changes your IP) or Tailscale.
//
// - The normal server stays on 127.0.0.1. Phones get a second listener on 0.0.0.0, started only
//   while pairing or once a phone is paired, on its own port (default 7338).
// - Every request on that listener needs a device token (Authorization: Bearer …), except pairing.
// - A pairing code is random, single use, and expires after 10 minutes. The QR holds the primary
//   address, all alternate addresses (LAN + Tailscale + mDNS .local), the stable serverId, and code.
// - Device tokens are stored hashed in secrets/devices.json, out of reach of Syph's file tools.
import { createHash, randomBytes, timingSafeEqual } from "node:crypto";
import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { createServer, type IncomingMessage, type RequestListener, type Server } from "node:http";
import { hostname, networkInterfaces } from "node:os";
import { dirname } from "node:path";
import QRCode from "qrcode";
import type { Home } from "@syph/core";
import { LanDiscovery } from "./discovery.ts";

export interface Device {
  id: string;
  name: string;
  tokenHash: string;
  createdAt: string;
  lastSeen?: string;
}

export interface NetworkEndpoint {
  ip: string;
  url: string;
  kind: "lan" | "tailscale" | "mdns";
  iface: string;
}

const CODE_TTL_MS = 10 * 60_000;
const MAX_BAD_CODES = 10;

const sha = (s: string) => createHash("sha256").update(s).digest("hex");

export class PhoneAccess {
  private lan: Server | null = null;
  private lanPort = 0;
  private discovery: LanDiscovery | null = null;
  private code: { value: string; expires: number } | null = null;
  private badCodes = 0;
  private readonly file: string;
  private readonly idFile: string;
  private cachedServerId: string | null = null;

  constructor(private home: Home, private handler: RequestListener, private preferredPort: number) {
    this.file = home.path("secrets", "devices.json");
    this.idFile = home.path("secrets", "server-id");
  }

  /** Stable identifier for this Syph computer so paired phones recognize it across IP changes. */
  serverId(): string {
    if (this.cachedServerId) return this.cachedServerId;
    try {
      if (existsSync(this.idFile)) {
        const saved = readFileSync(this.idFile, "utf8").trim();
        if (saved.length >= 8) {
          this.cachedServerId = saved;
          return saved;
        }
      }
    } catch {
      /* generate fresh below */
    }
    const fresh = randomBytes(8).toString("hex");
    try {
      mkdirSync(dirname(this.idFile), { recursive: true });
      writeFileSync(this.idFile, fresh, { mode: 0o600 });
    } catch {
      /* ignore write error in read-only test envs */
    }
    this.cachedServerId = fresh;
    return fresh;
  }

  computerName(): string {
    // The Mac app passes the name from System Settings ("Ryan's MacBook Pro"); elsewhere, the host name.
    const named = process.env.SYPH_COMPUTER_NAME?.trim();
    return named ? named.slice(0, 80) : hostname().replace(/\.local$/i, "");
  }

  port(): number {
    return this.lanPort;
  }

  /** Start the phone listener at launch if a phone is already paired. */
  async init() {
    if (this.devices().length) await this.ensureListening().catch((e) => console.error(`Phone access: ${e.message}`));
  }

  devices(): Device[] {
    try {
      return existsSync(this.file) ? (JSON.parse(readFileSync(this.file, "utf8")) as Device[]) : [];
    } catch {
      return [];
    }
  }

  private save(list: Device[]) {
    mkdirSync(dirname(this.file), { recursive: true });
    writeFileSync(this.file, JSON.stringify(list, null, 2), { mode: 0o600 });
  }

  /** What Settings shows: paired phones without their token hashes. */
  publicDevices() {
    return this.devices().map(({ tokenHash: _t, ...d }) => d);
  }

  endpoints(port = this.lanPort || this.preferredPort): NetworkEndpoint[] {
    return networkEndpoints(port, this.computerName());
  }

  urls(port = this.lanPort || this.preferredPort): string[] {
    return this.endpoints(port).map((e) => e.url);
  }

  pingInfo() {
    const port = this.lanPort || this.preferredPort;
    return {
      ok: true,
      serverId: this.serverId(),
      computer: this.computerName(),
      port,
      urls: this.urls(port),
      time: new Date().toISOString(),
    };
  }

  status() {
    const endpoints = this.endpoints();
    return {
      listening: !!this.lan,
      port: this.lanPort || null,
      serverId: this.serverId(),
      computer: this.computerName(),
      addresses: lanAddresses(),
      endpoints,
      tailscale: endpoints.find((e) => e.kind === "tailscale")?.ip ?? null,
      pairing: this.code && this.code.expires > Date.now() ? { expiresAt: new Date(this.code.expires).toISOString() } : null,
      devices: this.publicDevices(),
    };
  }

  /** Make a fresh pairing code and the QR the phone scans. */
  async startPairing() {
    await this.ensureListening();
    this.discovery?.announce();
    const endpoints = this.endpoints(this.lanPort);
    const ipEndpoints = endpoints.filter((e) => e.kind !== "mdns");
    if (!ipEndpoints.length) {
      throw Object.assign(new Error("This computer isn't on a network. Connect to Wi-Fi or Tailscale, then try again."), { status: 409 });
    }
    this.code = { value: randomBytes(16).toString("base64url"), expires: Date.now() + CODE_TTL_MS };
    this.badCodes = 0;
    const primaryUrl = ipEndpoints[0].url;
    const allUrls = endpoints.map((e) => e.url);
    const params = new URLSearchParams({
      url: primaryUrl,
      code: this.code.value,
      name: this.computerName(),
      id: this.serverId(),
    });
    if (allUrls.length > 1) params.set("urls", allUrls.join(","));
    const link = `syph://pair?${params.toString()}`;
    const svg = await QRCode.toString(link, { type: "svg", margin: 1, errorCorrectionLevel: "M", color: { dark: "#0d0d0c", light: "#ffffff" } });
    return {
      link,
      url: primaryUrl,
      urls: allUrls,
      endpoints,
      svg,
      expiresAt: new Date(this.code.expires).toISOString(),
      addresses: ipEndpoints.map((e) => e.ip),
      port: this.lanPort,
      serverId: this.serverId(),
    };
  }

  cancelPairing() {
    this.code = null;
    this.stopIfUnused();
  }

  /** Called by the phone with the code from the QR. Returns its long-lived token + all reachable URLs, once. */
  pair(code: unknown, name: unknown) {
    const c = this.code;
    if (!c || c.expires < Date.now()) throw Object.assign(new Error("This pairing code has expired. Show a new QR code in Syph on your computer."), { status: 410 });
    if (typeof code !== "string" || !safeEqual(code, c.value)) {
      if (++this.badCodes >= MAX_BAD_CODES) this.code = null;
      throw Object.assign(new Error("That pairing code isn't right. Scan the QR code again."), { status: 403 });
    }
    this.code = null;
    const token = randomBytes(32).toString("base64url");
    const device: Device = {
      id: randomBytes(6).toString("hex"),
      name: (typeof name === "string" && name.trim().slice(0, 60)) || "iPhone",
      tokenHash: sha(token),
      createdAt: new Date().toISOString(),
      lastSeen: new Date().toISOString(),
    };
    this.save([...this.devices(), device]);
    return {
      token,
      deviceId: device.id,
      serverId: this.serverId(),
      computer: this.computerName(),
      port: this.lanPort || this.preferredPort,
      urls: this.urls(),
    };
  }

  removeDevice(id: string) {
    this.save(this.devices().filter((d) => d.id !== id));
    this.stopIfUnused();
  }

  /** The device behind a request's bearer token, or null. */
  authenticate(req: IncomingMessage): Device | null {
    const m = /^Bearer\s+(\S+)$/i.exec(req.headers.authorization ?? "");
    if (!m) return null;
    const hash = sha(m[1]);
    const list = this.devices();
    const d = list.find((x) => safeEqual(x.tokenHash, hash));
    if (d && (!d.lastSeen || Date.now() - Date.parse(d.lastSeen) > 60_000)) {
      d.lastSeen = new Date().toISOString();
      this.save(list);
    }
    return d ?? null;
  }

  private async ensureListening() {
    if (this.lan) return;
    const server = createServer((req, res) => {
      (req as IncomingMessage & { viaLan?: boolean }).viaLan = true;
      this.handler(req, res);
    });
    this.lanPort = await listenOn(server, this.preferredPort).catch(() => listenOn(server, 0));
    this.lan = server;
    if (!this.discovery) {
      this.discovery = new LanDiscovery({
        serverId: this.serverId(),
        computer: this.computerName(),
        port: this.lanPort,
        lanIps: () => this.endpoints(this.lanPort).filter((e) => e.kind === "lan").map((e) => e.ip),
        urls: () => this.urls(this.lanPort),
      });
      this.discovery.start();
    }
    console.log(`Phone access on port ${this.lanPort} (${lanAddresses().join(", ") || "no network"})`);
  }

  private stopIfUnused() {
    if (!this.lan || this.devices().length || (this.code && this.code.expires > Date.now())) return;
    this.discovery?.close();
    this.discovery = null;
    this.lan.close();
    this.lan = null;
    this.lanPort = 0;
  }

  close() {
    this.discovery?.close();
    this.discovery = null;
    this.lan?.close();
  }
}

function listenOn(server: Server, port: number) {
  return new Promise<number>((resolve, reject) => {
    const onError = (e: Error) => reject(e);
    server.once("error", onError);
    server.listen(port, "0.0.0.0", () => {
      server.off("error", onError);
      resolve((server.address() as { port: number }).port);
    });
  });
}

function safeEqual(a: string, b: string) {
  const x = Buffer.from(a);
  const y = Buffer.from(b);
  return x.length === y.length && timingSafeEqual(x, y);
}

const RFC1918 = /^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.)/;
const TAILSCALE_CGNAT = /^100\.(6[4-9]|[7-9]\d|1[01]\d|12[0-7])\./;
const VIRTUAL_IFACE = /(vethernet|wsl|docker|hyper-v|vmware|virtualbox|vbox|loopback|bridge)/i;
const PRIMARY_IFACE = /^((en|eth|wl)\d*|wi-?fi|ethernet)/i;

/**
 * All reachable endpoints for phones, ordered from fastest/most likely to fallback:
 * 1. Primary LAN Wi-Fi / Ethernet IPv4 (handles Windows "WiFi 2", "Wi-Fi", macOS "en0", Linux "wlan0")
 * 2. Tailscale IPv4 (100.64.0.0/10 — static across DHCP renewals and works off-LAN!)
 * 3. Other private IPv4 interfaces (excluding virtual/WSL/Docker unless nothing else exists)
 * 4. mDNS `<computer>.local` hostname fallback
 */
export function networkEndpoints(port: number, computer = hostname().replace(/\.local$/i, "")): NetworkEndpoint[] {
  const primaryLan: NetworkEndpoint[] = [];
  const tailscale: NetworkEndpoint[] = [];
  const otherLan: NetworkEndpoint[] = [];
  const virtualLan: NetworkEndpoint[] = [];
  const seen = new Set<string>();

  for (const [iface, list] of Object.entries(networkInterfaces())) {
    for (const a of list ?? []) {
      if (a.family !== "IPv4" || a.internal || seen.has(a.address)) continue;
      if (TAILSCALE_CGNAT.test(a.address)) {
        seen.add(a.address);
        tailscale.push({ ip: a.address, url: `http://${a.address}:${port}`, kind: "tailscale", iface });
      } else if (RFC1918.test(a.address)) {
        seen.add(a.address);
        const ep: NetworkEndpoint = { ip: a.address, url: `http://${a.address}:${port}`, kind: "lan", iface };
        if (VIRTUAL_IFACE.test(iface)) virtualLan.push(ep);
        else if (PRIMARY_IFACE.test(iface)) primaryLan.push(ep);
        else otherLan.push(ep);
      }
    }
  }

  const byIp = (a: NetworkEndpoint, b: NetworkEndpoint) => a.ip.localeCompare(b.ip);
  const out = [
    ...primaryLan.sort(byIp),
    ...tailscale.sort(byIp),
    ...otherLan.sort(byIp),
    ...(primaryLan.length || otherLan.length ? [] : virtualLan.sort(byIp)),
  ];

  const cleanHost = computer.replace(/[^a-zA-Z0-9-]/g, "");
  if (cleanHost && out.some((e) => e.kind === "lan")) {
    out.push({
      ip: `${cleanHost}.local`,
      url: `http://${cleanHost}.local:${port}`,
      kind: "mdns",
      iface: "Bonjour",
    });
  }
  return out;
}

/** This computer's reachable IPv4 addresses (LAN Wi-Fi/Ethernet first, then Tailscale). */
export function lanAddresses(): string[] {
  return networkEndpoints(7338)
    .filter((e) => e.kind !== "mdns")
    .map((e) => e.ip);
}
