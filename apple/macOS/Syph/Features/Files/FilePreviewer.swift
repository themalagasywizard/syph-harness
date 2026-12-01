import SwiftUI
import AppKit
import Observation

/// Shows any file with Quick Look (PDFs, Office files, images, code, video…), the Mac's own previewer,
/// in place of the Windows app's built-in viewers. The engine runs on this Mac, so paths are local.
@MainActor @Observable
final class FilePreviewer {
    static let shared = FilePreviewer()
    var url: URL?

    func preview(_ path: String) {
        let u = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: u.path) else {
            NSSound.beep()
            return
        }
        url = u
    }
}

/// The files a chat created or changed, for the header's "N files" menu.
struct ChatFilesMenu: View {
    var files: [FileRef]
    var body: some View {
        Menu {
            ForEach(files) { f in
                Button { FilePreviewer.shared.preview(f.path) } label: {
                    Label(f.name, systemImage: "doc")
                }
            }
            Divider()
            Button("Show all in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting(files.map { URL(fileURLWithPath: $0.path) })
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "doc.on.doc").font(.system(size: 12))
                Text("\(files.count) file\(files.count == 1 ? "" : "s")").font(.sans(13))
            }
            .foregroundStyle(Palette.muted)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Files this chat created or changed")
    }
}
