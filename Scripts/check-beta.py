"""Audit tracked files, beta identity and, optionally, the installed bundle."""
from pathlib import Path
import plistlib, re, subprocess, sys

migration = Path("Sources/SkippyApp/Services/BetaUpgrade.swift")
line = re.search(rb'static let previousNamespace = "([a-z]+)"', migration.read_bytes())
if not line:
    sys.exit("Missing upgrade schema")
old = line.group(1)
for name in subprocess.check_output(["git", "ls-files", "-z"]).split(b"\0"):
    if not name:
        continue
    path = Path(name.decode())
    data = path.read_bytes()
    if path == migration:
        data = data.replace(line.group(), b"", 1)
    if old in name.lower() or old in data.lower():
        sys.exit(f"Old product name in {path}")
    if path.suffix.lower() in {".p8", ".p12", ".mobileprovision", ".pem", ".key"}:
        sys.exit(f"Unexpected private file in {path}")
    if path.suffix == ".swift" and re.search(rb"(LicenseManager|ActivationClient|CheckoutSession|StoreKit)", data):
        sys.exit(f"Commercial dependency in {path}")
config = plistlib.loads(Path("Config/Info.plist").read_bytes())
assert config["CFBundleIdentifier"] == "app.tryskippy.open-beta"
assert config["CFBundleURLTypes"][0]["CFBundleURLSchemes"] == ["skippy-beta"]
assert config["SkippyReleaseChannel"] == "Open Beta"
if len(sys.argv) == 2:
    contents = Path(sys.argv[1]) / "Contents"
    assert plistlib.loads((contents / "Info.plist").read_bytes()) == config
    executable = (contents / "MacOS/Skippy").read_bytes()
    for forbidden in (b"LicenseManager", b"ActivationClient", b"CheckoutSession"):
        assert forbidden not in executable, "Unexpected commercial dependency"
    resources = contents / "Resources"
    for file in ["PrivacyInfo.xcprivacy", "AppIcon.icns", "MPL-2.0.txt", "Acknowledgements.txt", "paper-seal.wav"]:
        assert (resources / file).stat().st_size > 0, file
    assert list(resources.rglob("skippy-mascot.png"))
    metadata = b"".join(p.read_bytes() for p in (resources / "Metadata.appintents").rglob("*") if p.is_file())
    for intent in (b"AddFilesToShelfIntent", b"OpenSkippyIntent", b"PackCollectionIntent", b"SearchCollectionsIntent"):
        assert intent in metadata, intent
    for p in contents.rglob("*"):
        if p.is_file() and p.name != "Skippy":
            assert old not in p.read_bytes().lower() and old not in bytes(p.name.lower(), "utf8"), p.name
print("Open beta checks passed.")
