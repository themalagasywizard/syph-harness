import SwiftUI
import AppKit
import CoreImage.CIFilterBuiltins

/// Connect phone: a full page that starts pairing at once (ui/src/components/PhonePairing.tsx).
struct PhoneView: View {
    var body: some View {
        Page(maxWidth: 820) {
            PageHeader(title: "Connect phone", subtitle: "Pair your iPhone once for automatic reconnection and standalone sync. The phone also carries chats between this Mac and your PC.")
            PhonePairing(autoStart: true)
            SessionLinksCard()
        }
    }
}

struct PhoneDevice: Decodable, Identifiable, Hashable { var id: String; var name: String; var createdAt: String?; var lastSeen: String? }
struct PhoneEndpoint: Decodable, Hashable { var ip: String; var url: String; var kind: String; var iface: String? }
struct PhoneStatus: Decodable {
    struct Pairing: Decodable { var expiresAt: String }
    var listening: Bool?
    var port: Int?
    var computer: String?
    var endpoints: [PhoneEndpoint]?
    var shareKeysForOffline: Bool?
    var pairing: Pairing?
    var devices: [PhoneDevice]
}
struct PhonePairingCode: Decodable { var link: String; var url: String; var endpoints: [PhoneEndpoint]?; var expiresAt: String }

/// Show a QR code the Syph iPhone app scans to pair, list paired phones, and manage key sharing.
struct PhonePairing: View {
    @Environment(MacModel.self) private var app
    var autoStart = false
    @State private var status: PhoneStatus?
    @State private var pairing: PhonePairingCode?
    @State private var busy = false
    @State private var copied = false
    @State private var error: String?
    @State private var autoStarted = false

    var body: some View {
        Panel(padding: 20) {
            HStack(alignment: .top, spacing: 14) {
                IconTile(system: "iphone", color: Palette.muted, size: 38)
                VStack(alignment: .leading, spacing: 12) {
                    Text("Syph on your iPhone").font(.sans(16, weight: .semibold))
                    Text("Pair once with a QR code. After that, your iPhone reconnects automatically over Wi-Fi (even if your IP changes) or Tailscale, works standalone when offline, and syncs everything once connected.")
                        .font(.sans(13.5)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    endpointChips
                    if let pairing { pairingBox(pairing) } else {
                        Button { start() } label: {
                            Label(busy ? "Starting…" : (status?.devices.isEmpty == false ? "Pair another phone" : "Show QR code"), systemImage: "qrcode")
                        }
                        .buttonStyle(.syphPrimary).disabled(busy)
                    }
                    if let error { InlineError(text: error) { self.error = nil } }
                    Toggle(isOn: Binding(get: { status?.shareKeysForOffline == true }, set: { shareKeys($0) })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Share keys with iPhone").font(.sans(13.5, weight: .medium))
                            Text("Off by default. When on, paired phones copy your OpenRouter, MiniMax and Gemini keys into their Keychain so they can chat on their own while this Mac is away. Leave it off to add keys on the phone yourself.")
                                .font(.sans(12)).foregroundStyle(Palette.faint).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .toggleStyle(.switch)
                    ForEach(status?.devices ?? []) { d in
                        HStack(spacing: 10) {
                            Image(systemName: "iphone").foregroundStyle(Palette.muted)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(d.name).font(.sans(13.5, weight: .medium))
                                Text("Paired \(Fmt.rel(d.createdAt))" + (d.lastSeen.map { " · last synced \(Fmt.rel($0))" } ?? "")).font(.sans(12)).foregroundStyle(Palette.faint)
                            }
                            Spacer()
                            Button { remove(d) } label: { Label("Remove", systemImage: "trash") }.buttonStyle(.syph(.danger, small: true))
                        }
                        .padding(10).background(Palette.surface2, in: RoundedRectangle(cornerRadius: 10))
                    }
                    if status?.listening == true, let port = status?.port {
                        Text("Listening on port \(port) with automatic Bonjour & LAN discovery. Removing a phone cuts it off at once.").font(.sans(12)).foregroundStyle(Palette.faint)
                    }
                }
            }
        }
        .task { await load() }
        .task(id: pairing?.link) {
            // While a QR is showing: notice when the phone has paired, or the code expired.
            guard pairing != nil else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1.5))
                guard let s = try? await app.backend?.json("GET", "/phone", as: PhoneStatus.self) else { continue }
                status = s
                if s.pairing == nil {
                    pairing = nil
                    if (s.devices.count) > 0 { Haptic.success() }
                    return
                }
            }
        }
    }

    @ViewBuilder private var endpointChips: some View {
        let eps = (pairing?.endpoints ?? status?.endpoints ?? []).filter { $0.kind != "mdns" }
        if !eps.isEmpty {
            FlowLayout(spacing: 6) {
                ForEach(eps, id: \.url) { ep in
                    HStack(spacing: 5) {
                        Image(systemName: ep.kind == "tailscale" ? "globe" : "wifi").font(.system(size: 10))
                        Text(ep.kind == "tailscale" ? "Tailscale · works anywhere" : (ep.iface?.isEmpty == false ? ep.iface! : "Wi-Fi"))
                        Text(ep.ip + (status?.port.map { ":\($0)" } ?? "")).font(.mono(11))
                    }
                    .font(.sans(12)).foregroundStyle(Palette.muted)
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .background(Palette.surface2, in: Capsule())
                }
            }
        }
    }

    private func pairingBox(_ p: PhonePairingCode) -> some View {
        HStack(alignment: .top, spacing: 20) {
            QRCodeImage(text: p.link).frame(width: 190, height: 190)
                .padding(10).background(.white, in: RoundedRectangle(cornerRadius: 14))
                .accessibilityLabel("Pairing QR code")
            VStack(alignment: .leading, spacing: 8) {
                Text("1. Open Syph on your iPhone.")
                Text("2. Tap Scan QR code (or point the Camera app here).")
                Text("3. Once paired, your phone remembers this Mac and reconnects automatically.")
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    let left = max(0, Int((Fmt.date(p.expiresAt) ?? .now).timeIntervalSince(ctx.date)))
                    Text(left > 0 ? "Code works for \(left / 60):\(String(format: "%02d", left % 60)) more, once." : "This code has expired.")
                        .font(.sans(12)).foregroundStyle(Palette.faint)
                }
                Text("Primary: \(p.url)").font(.mono(11.5)).foregroundStyle(Palette.faint).textSelection(.enabled)
                HStack(spacing: 6) {
                    Button { start() } label: { Label("New code", systemImage: "arrow.clockwise") }.buttonStyle(.syph(.ghost, small: true)).disabled(busy)
                    Button { copy(p.link) } label: { Label(copied ? "Copied" : "Copy link", systemImage: copied ? "checkmark" : "doc.on.doc") }.buttonStyle(.syph(.ghost, small: true))
                    Button { cancel() } label: { Label("Cancel", systemImage: "xmark") }.buttonStyle(.syph(.ghost, small: true))
                }
                .padding(.top, 4)
            }
            .font(.sans(13.5))
        }
    }

    private func load() async {
        do {
            status = try await app.backend?.json("GET", "/phone", as: PhoneStatus.self)
            if autoStart && !autoStarted && status != nil {
                autoStarted = true
                start()
            }
        } catch { self.error = error.localizedDescription }
    }

    private func start() {
        busy = true
        error = nil
        Task {
            do {
                pairing = try await app.backend?.json("POST", "/phone/pair", [:], as: PhonePairingCode.self)
                status = try? await app.backend?.json("GET", "/phone", as: PhoneStatus.self)
            } catch { self.error = error.localizedDescription }
            busy = false
        }
    }

    private func cancel() {
        pairing = nil
        Task { status = try? await app.backend?.json("DELETE", "/phone/pair", as: PhoneStatus.self) }
    }

    private func remove(_ d: PhoneDevice) {
        Task {
            do { status = try await app.backend?.json("DELETE", "/phone/devices/\(d.id)", as: PhoneStatus.self) } catch { self.error = error.localizedDescription }
        }
    }

    private func shareKeys(_ on: Bool) {
        Task {
            do { status = try await app.backend?.json("PUT", "/phone/options", ["shareKeysForOffline": .bool(on)], as: PhoneStatus.self) } catch { self.error = error.localizedDescription }
        }
    }

    private func copy(_ s: String) {
        Clipboard.copy(s)
        copied = true
        Task { try? await Task.sleep(for: .seconds(1.8)); copied = false }
    }
}

/// Explains how a chat moves between this Mac and the PC with the phone.
struct SessionLinksCard: View {
    var body: some View {
        Panel(padding: 20) {
            HStack(alignment: .top, spacing: 14) {
                IconTile(system: "arrow.left.arrow.right", color: Palette.muted, size: 38)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Carry a chat between your Mac and PC").font(.sans(16, weight: .semibold))
                    Text("Pair the same iPhone with both computers. On the phone, open a chat from one computer and tap Continue on, then pick the other one. The chat, its project and instructions move over; the copy it left reads \"Continued on…\" and stays read-only until you take it back.")
                        .font(.sans(13.5)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    Text("Only one computer works on a chat at a time, so two agents never touch the same work. Repos the project uses are listed so you can clone them on the new computer.")
                        .font(.sans(12.5)).foregroundStyle(Palette.faint).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// A QR code drawn with Core Image, crisp at any size.
struct QRCodeImage: View {
    var text: String
    var body: some View {
        if let image = Self.make(text) {
            Image(nsImage: image).interpolation(.none).resizable().scaledToFit()
        } else {
            Image(systemName: "qrcode").resizable().scaledToFit().foregroundStyle(.black)
        }
    }

    static func make(_ text: String) -> NSImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        f.correctionLevel = "M"
        guard let out = f.outputImage else { return nil }
        let rep = NSCIImageRep(ciImage: out)
        let img = NSImage(size: rep.size)
        img.addRepresentation(rep)
        return img
    }
}
