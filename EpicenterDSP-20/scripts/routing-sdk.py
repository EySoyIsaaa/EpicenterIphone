"""List public routing symbols from the selected SDK without copying Apple headers."""
import hashlib
import pathlib
import re
import sys

sdk = pathlib.Path(sys.argv[1])
print(sdk.name)
for name in ("MediaDevice", "AVSystemRouting", "AVFAudio"):
    framework = sdk / "System/Library/Frameworks" / (name + ".framework")
    files = sorted((framework / "Modules").rglob("arm64*-apple-ios.swiftinterface"))
    if name == "AVFAudio":
        files += sorted((framework / "Headers").glob("AVAudioSession*.h"))
    if not files:
        raise SystemExit("Missing public declarations for " + name)
    for path in files:
        data = path.read_bytes()
        print(name, path.name, hashlib.sha256(data).hexdigest()[:16])
        source = data.decode()
        api = re.findall(r"\b(?:func|var|class|protocol|struct|enum)\s+(\w+)|[-+]\s*\([^)]*\)\s*(\w+)|\b(AVAudioSession(?:CategoryOption|RouteSharingPolicy)\w+)\b", source)
        symbols = {next(v for v in match if v) for match in api}
        print(" ".join(sorted(s for s in symbols if re.search("route|output|device|session|speaker|a2dp|mixwith|deliver|activat|preferred", s, re.I))))
