// Zero-dependency LAN discovery for paired phones: an mDNS / DNS-SD responder advertising `_syph._tcp.local`
// on 224.0.0.251:5353, so the iPhone app (NWBrowser) finds this computer again after its Wi-Fi address changes.
//
// It exposes no secrets, only the server's stable id, computer name and phone port.
// Every real API request still requires the paired device's bearer token.
import { createSocket, type Socket } from "node:dgram";
import { hostname } from "node:os";

export interface DiscoveryInfo {
  serverId: string;
  computer: string;
  port: number;
  lanIps: () => string[];
  urls: () => string[];
}

const MDNS_ADDR = "224.0.0.251";
const MDNS_PORT = 5353;
const SERVICE_TYPE = "_syph._tcp.local";
const SERVICES_META = "_services._dns-sd._udp.local";

export class LanDiscovery {
  private mdns: Socket | null = null;
  private announceTimer: ReturnType<typeof setInterval> | null = null;
  /** The socket is bound to 5353: sending before that would bind it to a random port instead. */
  private ready = false;
  private joined = new Set<string>();
  private joinedDefault = false;
  private readonly instanceName: string;
  private readonly hostFqdn: string;

  constructor(private info: DiscoveryInfo) {
    const cleanHost = (info.computer || hostname()).replace(/\.local$/i, "").replace(/[^a-zA-Z0-9-]/g, "-") || "syph";
    this.hostFqdn = `${cleanHost}.local`;
    this.instanceName = `${cleanHost}-${info.serverId.slice(0, 6)}.${SERVICE_TYPE}`;
  }

  start() {
    this.startMdns();
  }

  close() {
    if (this.announceTimer) {
      clearInterval(this.announceTimer);
      this.announceTimer = null;
    }
    try {
      this.mdns?.close();
    } catch {
      /* ignore */
    }
    this.mdns = null;
    this.ready = false;
    this.joined.clear();
    this.joinedDefault = false;
  }

  // ----- Pure-Node mDNS / DNS-SD responder (_syph._tcp.local) -----

  private startMdns() {
    if (this.mdns) return;
    try {
      const sock = createSocket({ type: "udp4", reuseAddr: true });
      sock.on("error", (e) => {
        // Non-fatal: phones still reach this computer at its saved addresses. Try again at the next announcement.
        console.warn(`Bonjour discovery: ${e.message}`);
        try {
          sock.close();
        } catch {
          /* already closed */
        }
        if (this.mdns === sock) {
          this.mdns = null;
          this.ready = false;
          this.joined.clear();
          this.joinedDefault = false;
        }
      });
      sock.on("message", (msg, rinfo) => {
        const questions = parseDnsQuestions(msg);
        if (!questions.length) return;
        const want = questions.some((q) => {
          const n = q.name.toLowerCase();
          return (
            n === SERVICE_TYPE ||
            n === SERVICES_META ||
            n === this.instanceName.toLowerCase() ||
            n === this.hostFqdn.toLowerCase()
          );
        });
        if (!want) return;
        const pkt = this.buildResponsePacket();
        if (!pkt) return;
        // Reply multicast on each LAN interface (RFC 6762), and unicast to whoever asked.
        this.joinInterfaces();
        this.multicast(pkt);
        sock.send(pkt, rinfo.port, rinfo.address, () => {});
      });
      sock.bind(MDNS_PORT, () => {
        this.ready = true;
        try {
          sock.setMulticastTTL(255);
          sock.setMulticastLoopback(true);
        } catch {
          /* best-effort on each OS */
        }
        this.announce();
      });
      this.mdns = sock;
      // Announce every 45s so waking phones see fresh addresses fast (and retry if the socket failed).
      if (!this.announceTimer) {
        this.announceTimer = setInterval(() => (this.mdns ? this.announce() : this.startMdns()), 45_000);
        this.announceTimer.unref?.();
      }
    } catch {
      /* ignore */
    }
  }

  announce() {
    if (!this.mdns || !this.ready) return;
    this.joinInterfaces();
    const pkt = this.buildResponsePacket();
    if (pkt) this.multicast(pkt);
  }

  /** Listen for queries on every LAN interface, not just the default one (often a VPN such as Tailscale). */
  private joinInterfaces() {
    const sock = this.mdns;
    if (!sock) return;
    for (const ip of this.info.lanIps()) {
      if (this.joined.has(ip)) continue;
      try {
        sock.addMembership(MDNS_ADDR, ip);
        this.joined.add(ip);
      } catch {
        /* interface went away, or already joined */
      }
    }
    if (!this.joined.size && !this.joinedDefault) {
      try {
        sock.addMembership(MDNS_ADDR);
        this.joinedDefault = true;
      } catch {
        /* ignore */
      }
    }
  }

  /** Send a packet to the mDNS group out of each LAN interface in turn (one at a time, since the interface is a socket option). */
  private multicast(pkt: Buffer) {
    const sock = this.mdns;
    if (!sock) return;
    const ips = this.info.lanIps();
    const next = (i: number) => {
      if (i >= ips.length || this.mdns !== sock) return;
      try {
        sock.setMulticastInterface(ips[i]);
        sock.send(pkt, MDNS_PORT, MDNS_ADDR, () => next(i + 1));
      } catch {
        next(i + 1);
      }
    };
    next(0);
  }

  private buildResponsePacket(): Buffer | null {
    const ips = this.info.lanIps();
    if (!ips.length) return null;

    const answers: Buffer[] = [];
    // PTR: _services._dns-sd._udp.local -> _syph._tcp.local
    answers.push(dnsRecord(SERVICES_META, 12, 0x0001, 120, encodeName(SERVICE_TYPE)));
    // PTR: _syph._tcp.local -> <instance>._syph._tcp.local
    answers.push(dnsRecord(SERVICE_TYPE, 12, 0x0001, 120, encodeName(this.instanceName)));
    // SRV: <instance> -> <host>.local:port
    const srvTarget = encodeName(this.hostFqdn);
    const srvData = Buffer.alloc(6 + srvTarget.length);
    srvData.writeUInt16BE(0, 0); // priority
    srvData.writeUInt16BE(0, 2); // weight
    srvData.writeUInt16BE(this.info.port, 4);
    srvTarget.copy(srvData, 6);
    answers.push(dnsRecord(this.instanceName, 33, 0x8001, 120, srvData));
    // TXT: id, name, port
    const txtPairs = [
      `id=${this.info.serverId}`,
      `name=${this.info.computer.slice(0, 48)}`,
      `port=${this.info.port}`,
    ];
    answers.push(dnsRecord(this.instanceName, 16, 0x8001, 120, encodeTxt(txtPairs)));
    // A records for each current LAN IPv4
    for (const ip of ips) {
      const parts = ip.split(".").map(Number);
      if (parts.length === 4 && parts.every((n) => Number.isInteger(n) && n >= 0 && n <= 255)) {
        answers.push(dnsRecord(this.hostFqdn, 1, 0x8001, 120, Buffer.from(parts)));
      }
    }

    const header = Buffer.alloc(12);
    header.writeUInt16BE(0, 0); // ID = 0 for mDNS
    header.writeUInt16BE(0x8400, 2); // Standard query response, authoritative
    header.writeUInt16BE(0, 4); // QDCOUNT
    header.writeUInt16BE(answers.length, 6); // ANCOUNT
    header.writeUInt16BE(0, 8); // NSCOUNT
    header.writeUInt16BE(0, 10); // ARCOUNT
    return Buffer.concat([header, ...answers]);
  }
}

function encodeName(name: string): Buffer {
  const labels = name.replace(/\.$/, "").split(".").filter(Boolean);
  const parts: Buffer[] = [];
  for (const label of labels) {
    const b = Buffer.from(label, "utf8");
    parts.push(Buffer.from([Math.min(63, b.length)]), b.subarray(0, 63));
  }
  parts.push(Buffer.from([0]));
  return Buffer.concat(parts);
}

function encodeTxt(entries: string[]): Buffer {
  const parts: Buffer[] = [];
  for (const entry of entries) {
    const b = Buffer.from(entry, "utf8");
    parts.push(Buffer.from([Math.min(255, b.length)]), b.subarray(0, 255));
  }
  return Buffer.concat(parts);
}

function dnsRecord(name: string, type: number, klass: number, ttl: number, rdata: Buffer): Buffer {
  const encoded = encodeName(name);
  const meta = Buffer.alloc(10);
  meta.writeUInt16BE(type, 0);
  meta.writeUInt16BE(klass, 2);
  meta.writeUInt32BE(ttl, 4);
  meta.writeUInt16BE(rdata.length, 8);
  return Buffer.concat([encoded, meta, rdata]);
}

function parseDnsQuestions(buf: Buffer): Array<{ name: string; qtype: number }> {
  if (buf.length < 12) return [];
  const flags = buf.readUInt16BE(2);
  if ((flags & 0x8000) !== 0) return []; // ignore responses
  const qdcount = buf.readUInt16BE(4);
  const out: Array<{ name: string; qtype: number }> = [];
  let offset = 12;
  for (let i = 0; i < qdcount && offset < buf.length; i++) {
    const parsed = readDnsName(buf, offset);
    if (!parsed || parsed.next + 4 > buf.length) break;
    const qtype = buf.readUInt16BE(parsed.next);
    out.push({ name: parsed.name, qtype });
    offset = parsed.next + 4;
  }
  return out;
}

function readDnsName(buf: Buffer, start: number): { name: string; next: number } | null {
  const labels: string[] = [];
  let offset = start;
  let next = -1;
  let jumps = 0;
  while (offset < buf.length && jumps < 16) {
    const len = buf[offset];
    if (len === 0) {
      if (next === -1) next = offset + 1;
      return { name: labels.join("."), next };
    }
    if ((len & 0xc0) === 0xc0) {
      if (offset + 1 >= buf.length) return null;
      const ptr = ((len & 0x3f) << 8) | buf[offset + 1];
      if (next === -1) next = offset + 2;
      offset = ptr;
      jumps++;
      continue;
    }
    offset++;
    if (offset + len > buf.length) return null;
    labels.push(buf.subarray(offset, offset + len).toString("utf8"));
    offset += len;
  }
  return null;
}
