import Foundation
import SkippyCore

enum CacheCare {
  static func removeUnused(boxes: [ShelfBox], olderThan date: Date) throws -> Int {
    let references = boxes.flatMap { box -> [URL] in
      box.items.flatMap {
        [$0.sourceURL] + ($0.preparedPath.map { [URL(fileURLWithPath: $0)] } ?? [])
      }
        + (box.lastArchivePath.map { [URL(fileURLWithPath: $0)] } ?? [])
    }
    // History is loaded separately. Its images are not necessarily on the File Shelf.
    let clipboard = StoragePaths.received.appendingPathComponent("Clipboard", isDirectory: true)
    var removed = 0
    for directory in [StoragePaths.prepared, StoragePaths.received, StoragePaths.exports] {
      for child in try FileManager.default.contentsOfDirectory(
        at: directory, includingPropertiesForKeys: [.contentModificationDateKey])
      {
        if child.standardizedFileURL.path == clipboard.standardizedFileURL.path { continue }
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
