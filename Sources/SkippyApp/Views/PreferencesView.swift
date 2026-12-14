import AppKit
import SkippyCore
import ServiceManagement
import SwiftUI

struct PreferencesView: View {
  @EnvironmentObject private var store: ShelfStore
  @ObservedObject private var clipboardHistory = ClipboardHistoryStore.shared
  @ObservedObject private var tools = NotchToolStore.shared
  @ObservedObject private var quiver = SkippyQuiver.shared
  @State private var tab = 0
  @State private var sectionQuery = ""
  @State private var displayedPin: String?
  @ObservedObject private var quickPins = QuickPinStore.shared
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  private let sections: [(id: Int, title: String, icon: String, keywords: String)] = [
    (0, "General", "gearshape", "appearance icon launch scaling motion hover"),
    (6, "Placement", "macwindow", "edge dock notch floating menu bar"),
    (7, "Pins", "pin", "quick pins tools widgets apps"),
    (1, "Shortcuts", "keyboard", "keyboard global commands"),
    (8, "Files", "folder", "collections shelf zip rar conversion archive downloads"),
    (9, "Privacy", "lock.shield", "clipboard finder permissions screen recording accessibility"),
    (2, "Advanced", "slider.horizontal.3", "automation presets spotlight"),
    (4, "About", "info.circle", "version tutorial")
  ]
  @State private var captureAccessMessage: String?
  @State private var message: String?
  @StateObject private var skins = SkinStore.shared
  @ObservedObject private var courier = DropPopupController.shared
  @ObservedObject private var watches = WatchedFolders.shared
  @ObservedObject private var presets = TransformPresetStore.shared
  @ObservedObject private var history = RecentActionStore.shared
  @ObservedObject private var spotlight = SpotlightIndexer.shared
  @ObservedObject private var shortcuts = GlobalShortcutManager.shared
  @ObservedObject private var courierShortcuts = CourierShortcutStore.shared
  init(initialTab: Int = 0) {
    _tab = State(initialValue: initialTab)
  }
  private var saveLocationLabel: String {
    if let path = store.preferences.exportFolder {
      return (path as NSString).abbreviatingWithTildeInPath
    }
    return "~/Downloads"
  }
  private func chooseSaveLocation() {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.canCreateDirectories = true
    panel.prompt = "Choose"
    if let path = store.preferences.exportFolder {
      panel.directoryURL = URL(fileURLWithPath: path)
    }
    if panel.runModal() == .OK, let url = panel.url {
      store.preferences.exportFolder = url.path
      store.savePreferences()
    }
  }
  var body: some View {
    HStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: 7) {
          ScoutPreview().frame(width: 23, height: 21)
          Text("Skippy").font(.system(size: 18, weight: .semibold))
        }.padding(.horizontal, 5)
        TextField("Search Settings", text: $sectionQuery)
          .textFieldStyle(.roundedBorder)
          .accessibilityLabel("Search Settings")
        let query = sectionQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = sections.filter { query.isEmpty || ($0.title + " " + $0.keywords).localizedCaseInsensitiveContains(query) }
        ForEach(matches, id: \.id) { section in
          Button {
            tab = section.id
            sectionQuery = ""
          } label: {
            Label(section.title, systemImage: section.icon)
              .frame(maxWidth: .infinity, alignment: .leading)
              .padding(.horizontal, 8).padding(.vertical, 7)
              .background(tab == section.id ? Ink.paleGreen : .clear, in: RoundedRectangle(cornerRadius: 7))
          }.buttonStyle(.plain).accessibilityAddTraits(tab == section.id ? .isSelected : [])
        }
        if matches.isEmpty { Text("No matching sections").font(.caption).foregroundStyle(.secondary) }
        Spacer()
      }.padding(13).frame(width: 172).background(Ink.cream)
      Divider()
      VStack(alignment: .leading, spacing: 0) {
        Text(sections.first(where: { $0.id == tab })?.title ?? "Welcome")
          .font(.title2.weight(.semibold)).padding(19)
          .accessibilityAddTraits(.isHeader)
        Divider()
        ScrollView {
          Group {
            switch tab {
            case 0: general
            case 1: keyboardShortcuts
            case 2: automation
            case 5: WelcomeView().frame(maxWidth: .infinity)
            case 6: placement
            case 7: pinSettings
            case 8: files
            case 9: privacy
            default: about
            }
          }.frame(maxWidth: .infinity, alignment: .leading).padding(19)
        }
        .id(tab)
        .transition(.opacity.combined(with: .offset(x: 5)))
        if let message { Text(message).font(.caption).foregroundStyle(Ink.secondary).padding(12) }
      }
    }
    .frame(minWidth: 640, minHeight: 470)
    .background(Ink.paper).foregroundStyle(Ink.text)
    .tint(Ink.green)
    .preferredColorScheme(skins.skin == .night ? .dark : .light)
    .animation(reduceMotion ? nil : .smooth(duration: 0.23), value: tab)
  }
  private var keyboardShortcuts: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("System-wide").font(.headline)
      Text("These shortcuts work while another app is active. Select a shortcut to change it and press Escape to cancel.")
        .font(.system(size: 11)).foregroundStyle(Ink.secondary).lineSpacing(3)
      VStack(alignment: .leading, spacing: 10) {
        HStack {
          VStack(alignment: .leading, spacing: 3) {
            Text("Send selection to Skippy").font(.system(size: 13, weight: .semibold))
            Text("Imports highlighted files or text when access is enabled.")
              .font(.system(size: 10)).foregroundStyle(Ink.secondary)
          }
          Spacer()
          ShortcutRecorder(shortcut: shortcuts.shortcut, onRecord: shortcuts.update)
            .frame(width: 108, height: 26)
        }
        Text(shortcuts.message).font(.system(size: 10)).foregroundStyle(Ink.moss)
      }.padding(14).background(Ink.canvas.opacity(0.72), in: RoundedRectangle(cornerRadius: 14))
      VStack(alignment: .leading, spacing: 8) {
        ForEach(WorkspaceShortcut.all) { target in
          HStack {
            VStack(alignment: .leading, spacing: 2) {
              Text(target.title)
              if shortcuts.unavailable.contains(target) {
                Text("Unavailable. Choose another key combination.").font(.caption).foregroundStyle(.secondary)
              }
            }
            Spacer()
            ShortcutRecorder(shortcut: shortcuts.binding(for: target), title: target.title + " shortcut") {
              shortcuts.update(target, $0)
            }.frame(width: 114, height: 25)
            Button("Reset") { _ = shortcuts.update(target, target.defaultValue) }
              .accessibilityLabel("Reset " + target.title + " shortcut")
              .disabled(shortcuts.binding(for: target) == target.defaultValue && !shortcuts.unavailable.contains(target))
          }
          Divider()
        }
      }
      VStack(alignment: .leading, spacing: 8) {
        HStack {
          Text("While Skippy has focus").font(.system(size: 13, weight: .semibold))
          Spacer()
          Button("Reset all") { courierShortcuts.resetAll() }.font(.system(size: 10))
        }
        ForEach(CourierCommand.allCases.filter { $0 != .cycleTheme }) { command in
          HStack {
            Text(command.title).font(.system(size: 11))
            Spacer()
            CourierShortcutRecorder(command: command, binding: courierShortcuts.binding(for: command),
              onRecord: courierShortcuts.update).frame(width: 92, height: 24)
          }
          if command != CourierCommand.allCases.last { Divider().opacity(0.45) }
        }
      }.padding(14).background(Ink.canvas.opacity(0.72), in: RoundedRectangle(cornerRadius: 14))
      HStack {
        Button("Replay beginner tutorial") { AppController.shared.showTutorial() }.buttonStyle(QuietButtonStyle())
        Spacer()
      }
    }.font(.system(size: 12))
  }
  private var automation: some View {
    VStack(alignment: .leading, spacing: 18) {
      Text("Fast paths, kept local.").font(.custom(Ink.serif, size: 24)).foregroundStyle(Ink.green)
      Text("Presets appear in Prepare copies. Edit names and settings here; every conversion remains non-destructive.")
        .font(.system(size: 11)).foregroundStyle(Ink.secondary)
      Text("Image presets").font(.system(size: 13, weight: .semibold))
      ForEach(presets.imagePresets) { preset in
        imagePresetEditor(preset)
      }
      Button("Add current image settings") { presets.addImage(name: "Custom image", recipe: store.recipe) }
        .buttonStyle(QuietButtonStyle())
      Divider()
      Text("Video presets").font(.system(size: 13, weight: .semibold))
      ForEach(presets.videoPresets) { preset in
        videoPresetEditor(preset)
      }
      Button("Add current video settings") { presets.addVideo(name: "Custom video", recipe: store.videoRecipe) }
        .buttonStyle(QuietButtonStyle())
      Divider()
      Text("Recent actions").font(.system(size: 13, weight: .semibold))
      if history.actions.isEmpty {
        Text("Your five most recent actions will appear beside Quick Actions and reorder compatible Shift-drag conversions.")
          .font(.system(size: 11)).foregroundStyle(Ink.secondary)
      } else {
        ForEach(history.actions.prefix(5)) { action in
          Label("\(action.title) · \(action.useCount)×", systemImage: action.symbol)
            .font(.system(size: 11)).foregroundStyle(Ink.secondary)
        }
      }
      Divider()
      Text("Shortcuts and Spotlight").font(.system(size: 13, weight: .semibold))
      Toggle("Index File Shelf collections and filenames in Spotlight", isOn: $spotlight.enabled)
      Text("Skippy publishes actions for opening the notch, adding files, packing, and searching. File names are indexed only in your Mac's private Spotlight index.")
        .font(.system(size: 11)).foregroundStyle(Ink.secondary)
    }.font(.system(size: 12))
  }

  private func imagePresetEditor(_ preset: ImageTransformPreset) -> some View {
    VStack(alignment: .leading, spacing: 7) {
      HStack {
        TextField("Preset name", text: Binding(
          get: { preset.name }, set: { var next = preset; next.name = $0; presets.update(next) }))
          .textFieldStyle(.plain).foregroundStyle(Ink.text).padding(.horizontal, 8).padding(.vertical, 6)
          .background(Ink.paper, in: RoundedRectangle(cornerRadius: 7))
          .overlay(RoundedRectangle(cornerRadius: 7).stroke(Ink.line))
        Button(role: .destructive) { presets.removeImage(preset.id) } label: { Image(systemName: "trash") }
          .buttonStyle(.borderless).help("Delete preset")
      }
      HStack {
        Picker("Format", selection: Binding(
          get: { preset.recipe.format }, set: { var next = preset; next.recipe.format = $0; presets.update(next) })) {
          ForEach(ImageFormat.allCases, id: \.self) { Text($0.label).tag($0) }
        }
        Picker("Maximum edge", selection: Binding(
          get: { preset.recipe.maximumDimension }, set: { var next = preset; next.recipe.maximumDimension = $0; presets.update(next) })) {
          Text("Original").tag(0); Text("1200").tag(1200); Text("1600").tag(1600)
          Text("2400").tag(2400); Text("3200").tag(3200); Text("4000").tag(4000)
        }
      }
      HStack {
        Text("Quality \(Int(preset.recipe.quality * 100))%").frame(width: 82, alignment: .leading)
        Slider(value: Binding(
          get: { preset.recipe.quality }, set: { var next = preset; next.recipe.quality = $0; presets.update(next) }),
          in: 0.1...1).disabled(preset.recipe.format == .png)
      }
    }.padding(10).background(Ink.canvas, in: RoundedRectangle(cornerRadius: 10))
  }

  private func videoPresetEditor(_ preset: VideoTransformPreset) -> some View {
    VStack(alignment: .leading, spacing: 7) {
      HStack {
        TextField("Preset name", text: Binding(
          get: { preset.name }, set: { var next = preset; next.name = $0; presets.update(next) }))
          .textFieldStyle(.plain).foregroundStyle(Ink.text).padding(.horizontal, 8).padding(.vertical, 6)
          .background(Ink.paper, in: RoundedRectangle(cornerRadius: 7))
          .overlay(RoundedRectangle(cornerRadius: 7).stroke(Ink.line))
        Button(role: .destructive) { presets.removeVideo(preset.id) } label: { Image(systemName: "trash") }
          .buttonStyle(.borderless).help("Delete preset")
      }
      HStack {
        Picker("Maximum edge", selection: Binding(
          get: { preset.maximumDimension }, set: { var next = preset; next.maximumDimension = $0; presets.update(next) })) {
          ForEach([480, 720, 1280, 1920, 3840], id: \.self) { Text("\($0) px").tag($0) }
        }
        Picker("Quality", selection: Binding(
          get: { preset.quality }, set: { var next = preset; next.quality = $0; presets.update(next) })) {
          ForEach(VideoQuality.allCases) { Text($0.rawValue.capitalized).tag($0) }
        }
      }
    }.padding(10).background(Ink.canvas, in: RoundedRectangle(cornerRadius: 10))
  }
  @AppStorage("skippy.hoverArrowPreviews") private var hoverArrowPreviews = true

  private var general: some View {
    VStack(alignment: .leading, spacing: 16) {
      Picker("Appearance", selection: Binding(get: { skins.skin == .night ? SkippySkin.night : .slate },
                                              set: { skins.skin = $0 })) {
        Text("Blue-grey light").tag(SkippySkin.slate)
        Text("Blue-grey dark").tag(SkippySkin.night)
      }.pickerStyle(.segmented)
      Toggle("Preview tools on hover", isOn: $hoverArrowPreviews)
      VStack(alignment: .leading, spacing: 6) {
        HStack {
          Text("Skippy size")
          Spacer()
          Text("\(Int((quiver.scale * 100).rounded()))%").monospacedDigit().foregroundStyle(.secondary)
        }
        HStack(spacing: 10) {
          Button { quiver.nudgeSize(-0.1) } label: { Image(systemName: "minus.magnifyingglass") }
            .buttonStyle(.borderless).help("Smaller").accessibilityLabel("Make Skippy smaller")
            .disabled(quiver.scale <= SkippyQuiver.scaleRange.lowerBound)
          Slider(value: Binding(get: { Double(quiver.scale) }, set: { quiver.scale = CGFloat($0) }),
                 in: Double(SkippyQuiver.scaleRange.lowerBound)...Double(SkippyQuiver.scaleRange.upperBound), step: 0.05)
            .accessibilityLabel("Skippy size")
            .accessibilityValue("\(Int((quiver.scale * 100).rounded())) percent")
          Button { quiver.nudgeSize(0.1) } label: { Image(systemName: "plus.magnifyingglass") }
            .buttonStyle(.borderless).help("Bigger").accessibilityLabel("Make Skippy bigger")
            .disabled(quiver.scale >= SkippyQuiver.scaleRange.upperBound)
        }
        HStack(spacing: 6) {
          ForEach(SkippySize.allCases, id: \.self) { preset in
            let current = abs(quiver.scale - preset.scale) < 0.01
            Button(preset.rawValue) { quiver.size = preset }
              .buttonStyle(.bordered).controlSize(.small)
              .tint(current ? Ink.green : nil)
              .accessibilityAddTraits(current ? .isSelected : [])
          }
          Spacer()
        }
        Text("Changes Scout, its tools and attached bars. The menu bar keeps the system size.")
          .font(.caption).foregroundStyle(.secondary)
      }
      VStack(alignment: .leading, spacing: 4) {
        Stepper(value: $quiver.visibleToolCount, in: SkippyQuiver.toolCountRange) {
          HStack {
            Text("Tools shown around Scout")
            Spacer()
            Text("\(quiver.visibleToolCount)").monospacedDigit().foregroundStyle(.secondary)
          }
        }
        .accessibilityValue("\(quiver.visibleToolCount) tools")
        Text("Pinned tools take these places first, and every pinned tool shows when the screen has room. The rest wait in the Tool Drawer behind More.")
          .font(.caption).foregroundStyle(.secondary)
      }
      Toggle("Open Skippy at login", isOn: Binding(get: { store.preferences.launchAtLogin }, set: { value in
        do {
          if value { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
          store.preferences.launchAtLogin = value
          store.savePreferences()
        } catch { message = error.localizedDescription }
      }))
      Picker("Close inactive panels after", selection: Binding(get: { courier.idleTimeout }, set: { courier.idleTimeout = $0 })) {
        Text("5 seconds").tag(TimeInterval(5))
        Text("10 seconds").tag(TimeInterval(10))
        Text("30 seconds").tag(TimeInterval(30))
        Text("1 minute").tag(TimeInterval(60))
        Text("Never").tag(TimeInterval(0))
      }
      Text("Animations follow the macOS Reduce Motion setting.").font(.caption).foregroundStyle(.secondary)
    }
  }

  private var placement: some View {
    VStack(alignment: .leading, spacing: 13) {
      Picker("Attach Skippy to", selection: $quiver.surface) {
        ForEach(QuiverSurface.allCases) { Text($0.rawValue).tag($0) }
      }
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 95))], spacing: 8) {
        ForEach(QuiverSurface.allCases) { surface in
          Button { quiver.surface = surface } label: {
            VStack(spacing: 8) {
              Image(systemName: placementIcon(surface)).font(.title2)
              Text(surface.rawValue).font(.caption)
            }.frame(maxWidth: .infinity).padding(9)
              .background(quiver.surface == surface ? Ink.paleGreen : Ink.canvas, in: RoundedRectangle(cornerRadius: 9))
          }.buttonStyle(.plain).accessibilityAddTraits(quiver.surface == surface ? .isSelected : [])
        }
      }
      Text("Drag Scout toward an edge to attach it. More opens the same searchable drawer from every placement.")
        .font(.caption).foregroundStyle(.secondary)
      if quiver.surface == .dock && !AXIsProcessTrusted() {
        Button("Allow Dock hover and pull-out…") {
          let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
          _ = AXIsProcessTrustedWithOptions(options)
        }
      }
    }
  }

  private func placementIcon(_ surface: QuiverSurface) -> String {
    switch surface {
    case .floating: "cursorarrow.square"
    case .left: "sidebar.left"
    case .right: "sidebar.right"
    case .top: "rectangle.topthird.inset.filled"
    case .bottom: "rectangle.bottomthird.inset.filled"
    case .notch: "web.camera"
    case .menu: "menubar.rectangle"
    case .dock: "dock.rectangle"
    }
  }

  private var pinSettings: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text("Quick Pins").font(.headline)
        Spacer()
        Button("Add Mac app…") {
          if let app = tools.choosePinnedApp() { displayedPin = app.id }
        }.fixedSize()
        Menu("Add Pin…") {
          ForEach(NotchModule.allCases.filter { $0 != .dashboard && !quickPins.contains($0.id) }) { module in
            Button(module.title) { quickPins.toggle(module.id); displayedPin = module.id }
          }

        }.fixedSize()
      }
      let selected = quickPins.pins.first(where: { $0.id == displayedPin }) ?? quickPins.pins.first
      Text("Pins sit around Scout in Floating mode and extend the launcher when attached.")
        .font(.caption).foregroundStyle(.secondary)
      if quickPins.pins.isEmpty {
        Text("Add a tool to place it around Scout.").font(.caption).foregroundStyle(.secondary)
      } else {
        VStack(spacing: 0) {
          ForEach(quickPins.pins) { pin in
            let app = tools.pinnedApps.first(where: { $0.id == pin.id })
            let command = tools.macros.first { $0.shortcutID == pin.id }
            let title = pin.module?.title ?? app?.name ?? command?.name ?? pin.id
            HStack(spacing: 7) {
              Button { displayedPin = pin.id } label: {
                HStack {
                  Group {
                    if let app { Image(nsImage: tools.icon(for: app)).resizable().scaledToFit().padding(2) }
                    else if let module = pin.module { ToolTile(module: module, size: 22) }
                    else { Image(systemName: "app").foregroundStyle(Ink.green) }
                  }.frame(width: 24, height: 24)
                  Text(title).lineLimit(1)
                  Spacer()
                }.contentShape(Rectangle())
              }.buttonStyle(.plain).accessibilityAddTraits(selected?.id == pin.id ? .isSelected : [])
              Picker("Visibility for \(title)", selection: Binding(
                get: { pin.alwaysVisible }, set: { quickPins.setVisibility(pin.id, always: $0) })) {
                Text("Use default").tag(nil as Bool?)
                Text("On hover").tag(false as Bool?)
                Text("Always visible").tag(true as Bool?)
              }.labelsHidden().fixedSize()
              Button { quickPins.move(pin.id, by: -1) } label: { Image(systemName: "arrow.up") }
                .accessibilityLabel("Move " + title + " up").disabled(pin == quickPins.pins.first)
              Button { quickPins.move(pin.id, by: 1) } label: { Image(systemName: "arrow.down") }
                .accessibilityLabel("Move " + title + " down").disabled(pin == quickPins.pins.last)
              Button { quickPins.toggle(pin.id) } label: { Image(systemName: "xmark") }
                .accessibilityLabel("Unpin " + title)
            }.buttonStyle(.borderless).padding(.horizontal, 7).frame(height: 34)
              .background(selected?.id == pin.id ? Ink.paleGreen : .clear)
            if pin != quickPins.pins.last { Divider() }
          }
        }.background(Ink.canvas, in: RoundedRectangle(cornerRadius: 8))
          .clipShape(RoundedRectangle(cornerRadius: 8))
          .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Ink.line.opacity(0.65)))
      }
      Divider()
      Text("Display").font(.headline)
      Picker("Default visibility", selection: $quickPins.alwaysVisible) {
        Text("On hover").tag(false)
        Text("Always visible").tag(true)
      }.pickerStyle(.segmented)
      if let pin = selected, quiver.surface == .floating {
        HStack(alignment: .center, spacing: 10) {
          VStack(alignment: .leading, spacing: 9) {
            Picker("Position", selection: Binding(get: { pin.position }, set: { quickPins.position(pin.id, at: $0) })) {
              ForEach(QuickPinPosition.allCases) { slot in Text(slot.title).tag(slot) }
            }
          }
          pinPreview(selected: pin.id)
        }
      } else if !quickPins.pins.isEmpty {
        Text(quiver.surface.isSideBar
          ? "Pins stack below Scout, with always-visible pins first."
          : "Always-visible pins stay closest to Scout.")
          .font(.caption).foregroundStyle(.secondary)
      }

    }
  }

  private func pinPreview(selected: String) -> some View {
    let size: CGFloat = 130
    let layout = QuickPinLayout(center: .zero, bounds: CGRect(x: -240, y: -240, width: 480, height: 480),
      launcher: CGRect(x: -30, y: -30, width: 60, height: 60), diameter: 42)
    var occupied: [CGPoint] = []
    let placements = quickPins.pins.compactMap { pin -> (pin: QuickPin, offset: CGPoint)? in
      guard let point = layout.place(pin.position.offset, avoiding: occupied) else { return nil }
      occupied.append(point)
      return (pin, CGPoint(x: point.x * size / 480, y: -point.y * size / 480))
    }
    return ZStack {
      RoundedRectangle(cornerRadius: 13).fill(Ink.cream)
      ScoutPreview().frame(width: 17, height: 15)
      ForEach(placements, id: \.pin.id) { placement in
        Group {
          if let module = placement.pin.module { ToolTile(module: module, size: 13) }
          else {
            Image(systemName: "app").font(.system(size: 7, weight: .medium)).frame(width: 12, height: 12)
              .background(.white, in: Circle())
          }
        }
        .overlay(Circle().strokeBorder(placement.pin.id == selected ? Ink.green : .clear, lineWidth: 1.2).padding(-1.5))
        .offset(x: placement.offset.x, y: placement.offset.y)
      }
    }.frame(width: size, height: size).accessibilityHidden(true)
      .animation(reduceMotion ? nil : .smooth(duration: 0.23), value: quickPins.pins)
  }

  private var files: some View {
    VStack(alignment: .leading, spacing: 17) {
      VStack(alignment: .leading, spacing: 9) {
        Label("File Shelf", systemImage: "shippingbox").font(.system(size: 13, weight: .semibold))
        Toggle("Clean .DS_Store and __MACOSX from ZIPs", isOn: $store.preferences.cleanMetadata).disabled(store.busy)
        Toggle("Include a readable contents list", isOn: $store.preferences.includeManifest).disabled(store.busy)
        Toggle("Add the date to archive filenames", isOn: $store.preferences.appendDate).disabled(store.busy)
        Toggle("Play a sound after packing an archive", isOn: $store.preferences.playSounds)
        Toggle("Self-cleaning shelf: clear unpinned items older than a day", isOn: $store.preferences.autoClearStale).disabled(store.busy)
        Toggle("Show occasional shortcut and gesture tips", isOn: Binding(
          get: { UserDefaults.standard.object(forKey: "skippy.showTips") as? Bool ?? true },
          set: { UserDefaults.standard.set($0, forKey: "skippy.showTips") }))
      }.padding(14).background(Ink.canvas.opacity(0.72), in: RoundedRectangle(cornerRadius: 14))
      VStack(alignment: .leading, spacing: 10) {
        Label("Packing defaults", systemImage: "archivebox").font(.system(size: 13, weight: .semibold))
        Text("Dragging a collection name creates an archive with these settings.")
          .font(.system(size: 10)).foregroundStyle(Ink.secondary)
        HStack(spacing: 6) {
          ForEach(PackFormat.availableCases.filter(\.isUsable), id: \.self) { format in
            preferencePill(format.label, selected: store.packaging.format == format) {
              store.packaging.format = format
            }
          }
        }
        HStack(spacing: 6) {
          ForEach(PackStrength.allCases, id: \.self) { strength in
            preferencePill(strength.label, selected: store.packaging.strength == strength) {
              store.packaging.strength = strength
            }
          }
        }
        Text(store.packaging.strength.hint).font(.system(size: 10)).foregroundStyle(Ink.secondary)
        Toggle("Compress archive contents", isOn: $store.packaging.compressArchive)
        Toggle("Save archives to Desktop", isOn: $store.packaging.saveToDesktop)
      }.padding(14).background(Ink.canvas.opacity(0.72), in: RoundedRectangle(cornerRadius: 14))
        .disabled(store.busy).onChange(of: store.packaging) { _, _ in store.savePackaging() }
      Text("Drag files from the File Shelf into another app.")
        .font(.system(size: 11)).foregroundStyle(Ink.secondary)
      Divider()
      Text("Finder and sharing").font(.system(size: 13, weight: .semibold))
      Toggle("Shift-drag conversion ribbon", isOn: Binding(
        get: { courier.shiftConvertEnabled }, set: { courier.shiftConvertEnabled = $0 }))
      Picker("Conversion HUD", selection: Binding(
        get: { courier.shiftConvertAppearance }, set: { courier.shiftConvertAppearance = $0 })) {
        ForEach(QuickConvertAppearance.allCases) { Text($0.label).tag($0) }
      }.pickerStyle(.segmented).disabled(!courier.shiftConvertEnabled)
      Text("Start dragging image, PDF, video, document, or spreadsheet files, then hold Shift. Drop onto a relevant output in the compact ribbon. The current format is hidden; every result is saved in Skippy.")
        .font(.system(size: 11)).foregroundStyle(Ink.secondary)
      Text("Right-click selected files or folders in Finder → Services → Send to Skippy. macOS controls which apps expose Services. If hidden, enable it in System Settings → Keyboard → Keyboard Shortcuts → Services.")
        .font(.system(size: 11)).foregroundStyle(Ink.secondary)
      Divider()
      Text("Watched folders").font(.system(size: 13, weight: .semibold))
      Text("New top-level files are referenced in the chosen File Shelf collection after a quiet period. No files are moved, deleted or uploaded. Existing files are not imported; partial downloads are ignored.")
        .font(.system(size: 11)).foregroundStyle(Ink.secondary)
      Text("New files go to \(store.current?.name ?? "your File Shelf").")
        .font(.system(size: 11, weight: .medium))
      Button("Watch a folder…") {
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false
        panel.prompt = "Watch new files"
        if panel.runModal() == .OK, let folder = panel.url, let collectionID = store.current?.id {
          watches.add(folder: folder, collectionID: collectionID)
        }
      }.disabled(store.current == nil || store.busy)
      HStack {
        Button("Watch Downloads") {
          if let collectionID = store.current?.id,
            let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first {
            watches.add(folder: folder, collectionID: collectionID, rule: .downloads)
          }
        }
        Button("Watch screenshots") {
          if let collectionID = store.current?.id,
            let folder = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first {
            watches.add(folder: folder, collectionID: collectionID, rule: .screenshots)
          }
        }
      }.disabled(store.current == nil || store.busy)
      ForEach(watches.folders) { folder in
        HStack {
          Toggle("\((folder.path as NSString).lastPathComponent) · \(folder.rule.label)",
            isOn: Binding(get: { folder.enabled }, set: { watches.setEnabled(folder.id, enabled: $0) }))
          Spacer()
          Button("Remove") { watches.remove(folder.id) }.help("Stop watching; keep files already on the File Shelf")
        }
      }
      if let message = watches.message { Text(message).font(.system(size: 10)).foregroundStyle(Ink.secondary) }
      Toggle(
        "Open File Shelf when dragging an item over Scout",
        isOn: Binding(
          get: { DropPopupController.shared.isEnabled },
          set: { DropPopupController.shared.isEnabled = $0 })
      )
      Divider().overlay(Ink.line)
      HStack {
        Text("Default save location")
        Spacer()
        Text(saveLocationLabel).font(.system(size: 11)).foregroundStyle(Ink.secondary).lineLimit(
          1
        ).truncationMode(.middle).frame(maxWidth: 220, alignment: .trailing)
        Button("Choose…") { chooseSaveLocation() }.buttonStyle(QuietButtonStyle())
      }
      Text("Skippy saves archives here. The default is Downloads.")
        .font(.system(size: 11)).foregroundStyle(Ink.secondary).lineSpacing(4)
      Text(
        "Motion follows your macOS Reduce Motion setting. Sounds start off. All file preparation stays on your Mac."
      ).font(.system(size: 11)).foregroundStyle(Ink.secondary).lineSpacing(4)
      Button("Clean unused app copies") { store.cleanUnusedCopies() }
        .buttonStyle(QuietButtonStyle()).disabled(store.busy || store.needsLibraryRecovery)
      Text(
        "Only unreferenced app copies older than a day are removed. Skippy keeps exported archives and original files."
      )
      .font(.system(size: 10)).foregroundStyle(Ink.secondary)
      Button("Open File Shelf storage") { NSWorkspace.shared.open(StoragePaths.root) }
        .buttonStyle(QuietButtonStyle())
    }.font(.system(size: 12)).toggleStyle(.checkbox)
      .onChange(of: store.preferences) { _, _ in store.savePreferences() }
  }
  private var privacy: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("Choose which tools can access your Mac. You can change these settings later.")
        .font(.callout).foregroundStyle(.secondary)
      Toggle("Keep local clipboard history", isOn: $clipboardHistory.captureEnabled)
      LabeledContent("Screen capture", value: CGPreflightScreenCaptureAccess() ? "Allowed" : "Needs permission")
      if !CGPreflightScreenCaptureAccess() {
        if ScreenCaptureWorkspace.canRequestDirectCapture {
          Button("Allow Screen Capture…") {
            captureAccessMessage = ScreenCaptureWorkspace.requestDirectCapture()
              ? "Direct capture is enabled."
              : "Allow Skippy under Screen & System Audio Recording, then reopen the app."
          }
        }
      }
      Button("Open Screen Recording Settings…", action: ScreenCaptureWorkspace.openRecordingSettings)
      HStack {
        Button("Enable Finder selection…") {
          captureAccessMessage = FinderSelection.hasAccess(request: true)
            ? "Finder selection is enabled." : "Allow Finder access in System Settings → Privacy & Security → Automation."
        }
        Button("Enable selection in other apps…") {
          let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
          captureAccessMessage = AXIsProcessTrustedWithOptions(options)
            ? "Selection capture is enabled." : "Allow Skippy in System Settings → Privacy & Security → Accessibility."
        }
      }.font(.caption)
      Button("Enable Calendar…", action: NotchToolStore.shared.connectCalendar)
      Button("Enable Downloads…") { Task { await NotchToolStore.shared.refreshDownloads() } }
      if let captureAccessMessage { Text(captureAccessMessage).font(.caption).foregroundStyle(.secondary) }
    }
  }

  private func preferencePill(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(title).font(.system(size: 10, weight: selected ? .semibold : .medium))
        .foregroundStyle(selected ? Color.white : Ink.text)
        .frame(maxWidth: .infinity).padding(.vertical, 7)
        .background(selected ? Ink.green : Ink.paper, in: Capsule())
        .overlay(Capsule().stroke(selected ? Ink.green : Ink.line))
    }.buttonStyle(.plain)
  }
  private var about: some View {
    VStack(alignment: .leading, spacing: 17) {
      HStack(spacing: 18) {
        Image(nsImage: NSApp.applicationIconImage)
          .resizable().scaledToFit().frame(width: 76, height: 76).accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 5) {
          Text("Skippy").font(.system(size: 27, weight: .semibold))
          let channel = Bundle.main.object(forInfoDictionaryKey: "SkippyReleaseChannel") as? String
          let number = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Development"
          let version = [number, channel].compactMap { $0 }.joined(separator: " ")
          if let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String {
            Text("Version \(version) (\(build))").foregroundStyle(.secondary)
          } else {
            Text(version).foregroundStyle(.secondary)
          }
        }
      }
      Text("Keep everyday Mac tools and your File Shelf within reach with Scout.")
        .font(.system(size: 12)).foregroundStyle(Ink.secondary)
      Text("ZIPFoundation © Thomas Zoechling · MIT licence").font(.system(size: 10))
        .foregroundStyle(Ink.secondary)
      Button("Third-party acknowledgements") {
        if let u = ResourceLocator.url("Acknowledgements", extension: "txt") {
          NSWorkspace.shared.open(u)
        }
      }.buttonStyle(QuietButtonStyle())
      Link("Source and updates on GitHub", destination: URL(string: "https://github.com/AppsForMac/skippy-beta")!)
      Text("Free and open source · MPL-2.0").font(.caption).foregroundStyle(Ink.secondary)
    }
  }
}
