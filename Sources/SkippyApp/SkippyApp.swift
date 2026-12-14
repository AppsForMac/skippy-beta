import AppKit
import SwiftUI

extension Notification.Name {
  static let fileShelfFocusSearch = Notification.Name("skippy-focus-search")
  static let fileShelfFocusCourierSearch = Notification.Name("skippy-focus-courier-search")
  static let fileShelfShowCourierFilters = Notification.Name("skippy-show-courier-filters")
  static let fileShelfFocusClipboardSearch = Notification.Name("skippy-focus-clipboard-search")
}

@main @MainActor struct SkippyApp: App {
  @NSApplicationDelegateAdaptor(SkippyAppDelegate.self) private var delegate
  @StateObject private var store = SkippyRuntime.store

  init() { SkippyShortcuts.updateAppShortcutParameters() }

  var body: some Scene {
    MenuBarExtra("Skippy", systemImage: "square.grid.2x2.fill", isInserted: .constant(false)) { EmptyView() }
    .commands {
      CommandGroup(replacing: .appSettings) {
        Button("Settings…") { AppController.shared.openPreferences() }.keyboardShortcut(",")
      }
      CommandGroup(replacing: .newItem) {
        Button("Add files…") { store.addFilesPanel() }.keyboardShortcut("o").disabled(store.busy)
        Button("Paste into collection") { store.paste() }
          .keyboardShortcut("v", modifiers: [.command, .shift]).disabled(store.busy)
      }
      CommandMenu("Go") {
        Button("Focus search") {
          NotificationCenter.default.post(name: .fileShelfFocusSearch, object: nil)
        }.keyboardShortcut("f")
      }
      CommandMenu("Tools") {
        Button("Pack \(store.packaging.format.label)") { store.seal() }
          .keyboardShortcut("p", modifiers: [.command, .shift])
          .disabled(store.busy || store.items.isEmpty)
        Button("Prepare images…") {
          if AppController.shared.isWorkbenchVisible { store.showPrepare = true }
          else { DropPopupController.shared.presentMediaEditor() }
        }.keyboardShortcut("e")
          .disabled(store.imageItems.isEmpty || store.busy)
        Button("Prepare videos…") {
          if AppController.shared.isWorkbenchVisible { store.showVideoPrepare = true }
          else { DropPopupController.shared.presentMediaEditor() }
        }
          .disabled(store.videoItems.isEmpty || store.busy)
        Button("Transform PDF or image…") {
          if AppController.shared.isWorkbenchVisible { store.showTransform = true }
          else { DropPopupController.shared.presentMediaEditor() }
        }.keyboardShortcut("t", modifiers: [.command, .shift])
          .disabled(store.availableTransforms.isEmpty || store.busy)
        Button("Copy image text with OCR") { store.extractTextFromImages() }
          .keyboardShortcut("o", modifiers: [.command, .shift])
          .disabled(store.imageItems.isEmpty || store.busy || store.extractingText)
        Button("Copy contents list") { store.copyManifest() }
          .keyboardShortcut("c", modifiers: [.command, .shift])
        Button("Copy local file link") { store.copyArchiveLink() }
          .disabled(!store.ready || store.busy)
        Button("Open Skippy") { AppController.shared.toggleDropPopup() }
        Divider()
        Button("Share via WhatsApp") { store.shareViaWhatsApp() }.disabled(store.busy)
        Divider()
        Button("Select all pieces") {
          if let editor = NSApp.keyWindow?.firstResponder as? NSTextView { editor.selectAll(nil) }
          else { store.selectAll() }
        }.keyboardShortcut("a")

        Button("Pin/unpin selected pieces") { store.togglePinSelected() }
          .keyboardShortcut("p", modifiers: [.command, .option])
          .disabled(store.selectedItems.isEmpty || store.busy)
        Button("Remove selected pieces") { store.remove(store.selectedItems) }
          .keyboardShortcut(.delete, modifiers: [.command])
          .disabled(store.selectedItems.isEmpty || store.busy)
      }
    }
  }
}
