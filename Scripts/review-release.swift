import AppKit
import Carbon

guard ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true",
      ProcessInfo.processInfo.environment["RUNNER_ENVIRONMENT"] == "github-hosted",
      let pid = Int32(CommandLine.arguments[1]),
      let app = NSRunningApplication(processIdentifier: pid), app.bundleIdentifier == "app.tryskippy.open-beta"
else { fatalError("This check requires a fresh hosted Mac and the beta bundle.") }
struct Window {
  let name: String
  let frame: CGRect
  let id: Int
}
func visible() -> [Window] {
  guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
          as? [[String:Any]] else { return [] }
  return list.compactMap { item in
    guard item["kCGWindowOwnerPID"] as? Int32 == pid, let id = item["kCGWindowNumber"] as? Int,
      let bounds = item["kCGWindowBounds"] as? [String:Any], let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary)
      else { return nil }
    return Window(name: item["kCGWindowName"] as? String ?? "", frame: frame, id: id)
  }
}
func shot(_ w: Window, _ filename: String) throws {
  let cmd = Process()
  cmd.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
  cmd.arguments = ["-x","-o","-l", String(w.id), filename + ".png"]
  try cmd.run()
  cmd.waitUntilExit()
  precondition(cmd.terminationStatus == 0)
  print("Captured", filename, w.name, w.frame)
}
func key(_ code: Int) {
  for down in [true,false] {
    let e = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: down)!
    e.flags = [.maskControl,.maskAlternate,.maskCommand]
    e.post(tap: .cghidEventTap)
    usleep(90000)
  }
  usleep(950000)
}
func pin(_ w: Window) {
  let pos = CGPoint(x: w.frame.maxX - 54, y: w.frame.minY + 22)
  for kind in [CGEventType.mouseMoved,.leftMouseDown,.leftMouseUp] {
    CGEvent(mouseEventSource:nil,mouseType:kind,mouseCursorPosition:pos,mouseButton:.left)?.post(tap:.cghidEventTap)
    usleep(95000)
  }
  usleep(800000)
}
print("Preflight", CGPreflightScreenCaptureAccess(), CGPreflightPostEventAccess())
guard CGPreflightScreenCaptureAccess() else { print("::warning::Runner cannot capture windows"); exit(0) }
let start = visible()
print("Startup", start.map { $0.name })
guard let settings = start.first(where: { $0.name == "Skippy Settings" }) else {
  print("::error::Privacy window not found on first launch"); exit(1)
}
try shot(settings,"privacy")
guard CGPreflightPostEventAccess() else { print("::warning::Runner cannot post keys"); exit(0) }
func attr(_ node: AXUIElement, _ key: String) -> AnyObject? {
  var result: CFTypeRef?
  guard AXUIElementCopyAttributeValue(node, key as CFString, &result) == .success else { return nil }
  return result
}
func axTitle(_ node: AXUIElement) -> String {
  for key in ["AXTitle","AXDescription","AXHelp"] {
    if let label = attr(node,key) as? String, !label.isEmpty { return label }
  }
  return ""
}
func controls(_ root: AXUIElement, depth: Int = 0) -> [(String,AXUIElement)] {
  guard depth < 18 else { return [] }
  var result = [(String,AXUIElement)]()
  if let role = attr(root,"AXRole") as? String, role == "AXButton" {
    result.append((axTitle(root),root))
  }
  for child in attr(root,"AXChildren") as? [AXUIElement] ?? [] {
    result += controls(child, depth: depth + 1)
  }
  return result
}
func inspect(_ title: String) -> [(String,AXUIElement)] {
  guard AXIsProcessTrusted() else { return [] }
  let windows = attr(AXUIElementCreateApplication(pid),"AXWindows") as? [AXUIElement] ?? []
  guard let w = windows.first(where: { axTitle($0) == title }) else {
    print("AX not exposed",title); return []
  }
  let names = controls(w)
  print("BUTTONS",title, names.map { $0.0 })
  return names
}
print("AX trust", AXIsProcessTrusted())
for page in ["General","Placement","Pins","Shortcuts","Files","Advanced","About","Privacy"] {
  let matched = inspect(settings.name).filter { $0.0 == page }
  if matched.count == 1, AXUIElementPerformAction(matched[0].1, "AXPress" as CFString) == .success {
    usleep(650000)
    try shot(settings,"settings-"+page)
  }
}
let cases = [(kVK_ANSI_T,"Temporal"),(kVK_ANSI_I,"Pick colour"),(kVK_ANSI_K,"Calculator"),
             (kVK_ANSI_C,"Clipboard"),(kVK_ANSI_F,"File Shelf"),(kVK_ANSI_Q,"QR tools"),
             (kVK_ANSI_V,"Convert files"), (kVK_ANSI_Z,"Compress files"), (kVK_ANSI_X,"Extract archive"),
             (kVK_ANSI_D,"Downloads"), (kVK_ANSI_R,"Recent actions"), (kVK_ANSI_E,"Extract text"),
             (kVK_ANSI_4,"Screenshots"), (kVK_ANSI_B,"Draw on screen"), (kVK_ANSI_N,"Notes"),
             (kVK_ANSI_W,"Stay awake"), (kVK_ANSI_L,"Calendar"), (kVK_ANSI_A,"Quick Launch"),
             (kVK_ANSI_S,"Search"), (kVK_ANSI_M,"Music"), (kVK_ANSI_Y,"Mac")]
var missed = 0
for (code,name) in cases {
  key(code)
  guard let w = visible().first(where: { $0.name == "Skippy · " + name }) else {
    print("::warning::Shortcut did not show", name, visible().map { $0.name }); missed += 1; continue
  }
  _ = inspect(w.name)
  try shot(w,"open-" + String(code))
  if code == kVK_ANSI_K && app.isActive {
    for digit in [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_KeypadMultiply, kVK_ANSI_3, kVK_Return] {
      for down in [true, false] {
        let e = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(digit), keyDown: down)!
        e.flags = []
        e.postToPid(pid)
        usleep(80000)
      }
    }
    usleep(400000)
    try shot(w,"calculator-result")
  }
  if code == kVK_ANSI_T || code == kVK_ANSI_I {
    pin(w)
    if let other = visible().first(where: { $0.name == w.name && $0.id != w.id }) {
      try shot(other, "pinned-" + String(code))
    } else { print("::warning::Pin transition not confirmed",name) }
  }
}
print("Verified hotkeys",cases.count - missed)
if missed > 0 { exit(1) }
