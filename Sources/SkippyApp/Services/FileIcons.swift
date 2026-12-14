import AppKit
import Combine
import UniformTypeIdentifiers

/// Icon Services can wait indefinitely for its system process. Never block an
/// input event, a view update or a Swift concurrency worker on that request.
@MainActor final class FileIcons: ObservableObject {
  static let shared = FileIcons()
  private let queue = DispatchQueue(label: "app.tryskippy.open-beta.icons", qos: .utility)
  private var pending = Set<URL>()
  private let cache = NSCache<NSURL, NSImage>()
  let changes = PassthroughSubject<URL, Never>()

  init() { cache.countLimit = 256 }

  static func symbol(for url: URL) -> String {
    if url.hasDirectoryPath && url.pathExtension.lowercased() != "app" { return "folder.fill" }
    switch url.pathExtension.lowercased() {
    case "app": return "app.fill"
    case "csv", "xlsx", "xls", "numbers", "tsv": return "tablecells"
    case "pdf": return "doc.richtext"
    case "zip", "7z", "gz", "rar": return "doc.zipper"
    default: break
    }
    let type = UTType(filenameExtension: url.pathExtension) ?? .data
    if type.conforms(to: .image) { return "photo" }
    if type.conforms(to: .movie) { return "film" }
    if type.conforms(to: .audio) { return "waveform" }
    if type.conforms(to: .text) { return "doc.text" }
    return "doc"
  }

  static func placeholder(_ url: URL) -> NSImage {
    NSImage(systemSymbolName: symbol(for: url), accessibilityDescription: nil) ?? NSImage()
  }

  func image(for url: URL) -> NSImage {
    if let found = cache.object(forKey: url as NSURL) { return found }
    if pending.count < 64, pending.insert(url).inserted {
      queue.async {
        let type = UTType(filenameExtension: url.pathExtension)
        let image: NSImage
        if let type, !type.conforms(to: .image), !type.conforms(to: .movie), !type.conforms(to: .audio),
          !type.conforms(to: .directory), let application = NSWorkspace.shared.urlForApplication(toOpen: url) {
          image = NSWorkspace.shared.icon(forFile: application.path)
        } else if FileManager.default.fileExists(atPath: url.path) {
          image = NSWorkspace.shared.icon(forFile: url.path)
        } else {
          image = NSWorkspace.shared.icon(for: type ?? .data)
        }
        DispatchQueue.main.async { [weak self] in
          guard let self else { return }
          self.pending.remove(url)
          self.cache.setObject(image, forKey: url as NSURL)
          self.objectWillChange.send()
          self.changes.send(url)
        }
      }
    }
    return Self.placeholder(url)
  }
}
