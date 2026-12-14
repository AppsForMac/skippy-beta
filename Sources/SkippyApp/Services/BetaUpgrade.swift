import Foundation
import SkippyCore

/// One read-only identifier from build 25. Never use it for new data or UI.
enum BetaUpgrade {
  static let previousNamespace = "parcel"

  static func copyLibrary(to current: URL) throws {
    let fm = FileManager.default
    guard !fm.fileExists(atPath: current.path) else { return }
    let old = current.deletingLastPathComponent().appendingPathComponent(previousNamespace + "s.json")
    guard fm.fileExists(atPath: old.path) else { return }
    let info = try old.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
    guard info.isRegularFile == true, info.isSymbolicLink != true else {
      throw SkippyError.storageError("The previous File Shelf is not a regular file.")
    }
    _ = try CollectionStore.read(from: old)
    // Keep the original intact and never replace a newer library.
    try fm.copyItem(at: old, to: current)
  }

  static func copyPreferences(_ defaults: UserDefaults) {
    let marker = "skippy.importedBuild25"
    guard !defaults.bool(forKey: marker) else { return }
    let old = previousNamespace
    for (key, value) in defaults.dictionaryRepresentation() {
      let destination: String
      if key.hasPrefix(old + ".") || key.hasPrefix(old + "-") {
        destination = "skippy" + key.dropFirst(old.count)
      } else if key == old + "s.widgets.v2" || key == old + "s.macros.v1" {
        destination = "skippy" + key.dropFirst(old.count + 1)
      } else if key == "skippy.shortcut.arrow." + old {
        destination = "skippy.shortcut.arrow.fileShelf"
      } else { continue }
      guard defaults.object(forKey: destination) == nil else { continue }
      defaults.set(value, forKey: destination)
    }
    // Rewrite only typed fields. Never substitute text inside notes, paths or bookmarks.
    for key in ["skippy.watchedFolders", "skippy.widgets.v2", "skippy.quickPins", "skippy.toolPositions"] {
      guard let data = defaults.data(forKey: key), let json = try? JSONSerialization.jsonObject(with: data) else { continue }
      let result: Any
      if key == "skippy.toolPositions", var positions = json as? [String: Any] {
        if let saved = positions.removeValue(forKey: old), positions["fileShelf"] == nil { positions["fileShelf"] = saved }
        result = positions
      } else if var rows = json as? [[String: Any]] {
        for i in rows.indices {
          if key == "skippy.watchedFolders", let id = rows[i].removeValue(forKey: old + "ID") {
            if rows[i]["collectionID"] == nil { rows[i]["collectionID"] = id }
          } else if key == "skippy.quickPins", rows[i]["id"] as? String == old {
            rows[i]["id"] = "fileShelf"
          } else if key == "skippy.widgets.v2", rows[i]["kind"] as? String == old {
            rows[i]["kind"] = "fileShelf"
          }
        }
        result = rows
      } else { continue }
      if let updated = try? JSONSerialization.data(withJSONObject: result) { defaults.set(updated, forKey: key) }
    }
    defaults.set(true, forKey: marker)
  }
}
