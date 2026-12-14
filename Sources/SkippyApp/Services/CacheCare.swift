import Foundation
import SkippyCore

enum CacheCare {
  static func removeUnused(boxes: [ShelfBox], olderThan date: Date) throws -> Int {
    var references = boxes.flatMap { box -> [URL] in
      box.items.flatMap {
        [$0.sourceURL] + ($0.preparedPath.map { [URL(fileURLWithPath: $0)] } ?? [])
      }
        + (box.lastArchivePath.map { [URL(fileURLWithPath: $0)] } ?? [])
    }
    // History is loaded separately. Its images are not necessarily on the File Shelf.
    let clipboard = StoragePaths.received.appendingPathComponent("Clipboard", isDirectory: true)
    let fm = FileManager.default
    if fm.fileExists(atPath: StoragePaths.history.path) {
      // No cleanup if the saved history can't be read. Preserve file references as well as images.
      let data = try Data(contentsOf: StoragePaths.history)
      let entries = try JSONDecoder().decode([ClipboardEntry].self, from: data)
      references += entries.flatMap { $0.paths.map { URL(fileURLWithPath: $0) } }
    }
    var removed = 0
    for directory in [StoragePaths.prepared, StoragePaths.received, StoragePaths.exports] {
      for child in try fm.contentsOfDirectory(
        at: directory, includingPropertiesForKeys: [.contentModificationDateKey])
      {
        if child.standardizedFileURL.path == clipboard.standardizedFileURL.path {
          // Prune only expired app-generated images. Never remove the folder as a unit.
          guard StoragePaths.owns(child, under: directory),
            (try? child.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false,
            fm.fileExists(atPath: StoragePaths.history.path) else { continue }
          let files = try fm.contentsOfDirectory(at: child, includingPropertiesForKeys: [
            .contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey])
          let kept = Set(references.map { $0.standardizedFileURL.resolvingSymlinksInPath().path })
          for file in files where file.pathExtension == "png" {
            guard UUID(uuidString: file.deletingPathExtension().lastPathComponent) != nil,
              !kept.contains(file.standardizedFileURL.resolvingSymlinksInPath().path) else { continue }
            let info = try file.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey])
            guard info.isRegularFile == true, info.isSymbolicLink == false,
              let modified = info.contentModificationDate, modified < date else { continue }
            if StoragePaths.deleteOwned(file) { removed += 1 }
          }
          continue
        }
        if references.contains(where: {
          FileTree.isInside($0, directory: child) || FileTree.isInside(child, directory: $0)
        }) {
          continue
        }
        let values = try child.resourceValues(forKeys: [.contentModificationDateKey])
        guard let modified = values.contentModificationDate, modified < date else { continue }
        if StoragePaths.deleteOwned(child) { removed += 1 }
      }
    }
    return removed
  }
}
