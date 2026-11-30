#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../ios-native"
mode=${1:---install}
case "$mode" in --open|--install|--build) ;; *) echo "Uso: $0 [--open|--build|--install [ID del iPhone]]" >&2; exit 2 ;; esac
export DEVELOPER_DIR="${DEVELOPER_DIR:-$(xcode-select -p)}"
[[ -d "$DEVELOPER_DIR/Contents/Developer" ]] && DEVELOPER_DIR="$DEVELOPER_DIR/Contents/Developer"
xcodebuild -version
sdk=$(xcodebuild -showsdks | awk '/-sdk iphoneos[0-9]/{v=$NF; sub(/^iphoneos/,"",v); n=split(v,a,"."); score=a[1]*10000+a[2]*100+a[3]; if (a[1]>=27 && score>best) {best=score; sdk=$NF}} END {print sdk}')
[[ -n "$sdk" ]] || { echo "Instala o activa el SDK iPhoneOS 27 en el Xcode seleccionado." >&2; exit 1; }
sdk_path=$(xcrun --sdk "$sdk" --show-sdk-path)
[[ -d "$sdk_path/System/Library/Frameworks/MediaDevice.framework/Modules" ]] || { echo "Faltan los módulos de MediaDevice en $sdk_path" >&2; exit 1; }
spec=project-global.yml
project=EpicenterDSP-20-Global
toolchain=${EPICENTER_TOOLCHAIN:-${TOOLCHAINS:-}}
if [[ $(uname -m) == x86_64 && $(xcodebuild -version | awk '/^Xcode /{print int($2)}') -lt 27 ]]; then
    spec=project-global-intel.yml
    project+=-Intel
    if [[ -z "$toolchain" ]]; then
        toolchain=$(/usr/libexec/PlistBuddy -c 'Print :Toolchains:0' "$sdk_path/SDKSettings.plist" 2>/dev/null || true)
    fi
fi
if [[ -n "$toolchain" ]]; then export TOOLCHAINS="$toolchain"; fi
swiftc=$(xcrun --sdk "$sdk" --find swiftc)
echo "Toolchain: ${TOOLCHAINS:-Xcode default}"
export EPICENTER_DEVICE_SDK="$sdk" EPICENTER_SWIFTC="$swiftc"
"$swiftc" --version
echo "SDK $sdk_path · Swift $swiftc"
probe=$(mktemp -d "${TMPDIR:-/tmp}/epicenter-swift.XXXXXX")
trap 'rm -f "$probe/probe.swift" "$probe/result"; rmdir "$probe"' EXIT
printf '%s\n' 'import MediaDevice' 'import AVFAudio' > "$probe/probe.swift"
if ! "$swiftc" -sdk "$sdk_path" -target arm64-apple-ios27.0 -typecheck "$probe/probe.swift" > "$probe/result" 2>&1; then
    head -n 8 "$probe/result" >&2
    echo "El compilador $swiftc no puede importar MediaDevice con $sdk. En Intel abre Overtime, comprueba xcrun swift --version (6.4.2 con tu SDK 27.2) o define EPICENTER_TOOLCHAIN con el identificador instalado." >&2
    exit 1
fi
xcodegen generate --spec "$spec"
if [[ "$mode" == --open ]]; then
    open -a "${DEVELOPER_DIR%/Contents/Developer}" "$project.xcodeproj"
    exit
fi

root="$(cd .. && pwd)/.dev-build"
mkdir -p "$root"
run=$(mktemp -d "$root/build25.XXXXXX")
echo "Registros y productos: $run"
args=(-project "$project.xcodeproj" -scheme EpicenterDSP-20 -configuration Debug -sdk "$sdk"
      -destination 'generic/platform=iOS' -derivedDataPath "$run/DerivedData")
if [[ -n "${EPICENTER_TEAM:-}" ]]; then args+=("DEVELOPMENT_TEAM=$EPICENTER_TEAM"); fi
xcodebuild "${args[@]}" -showBuildSettings > "$run/settings.txt"
if [[ "$mode" == --build ]]; then
    xcodebuild "${args[@]}" CODE_SIGNING_ALLOWED=NO build 2>&1 | tee "$run/build.log"
    exit
fi
xcodebuild "${args[@]}" CODE_SIGNING_ALLOWED=YES -allowProvisioningUpdates build 2>&1 | tee "$run/build.log"
app="$run/DerivedData/Build/Products/Debug-iphoneos/EpicenterDSP.app"
extension=$(find "$app" -type d -name '*.appex' -print | head -1)
[[ -n "$extension" ]] || { echo "Falta la extensión en el paquete." >&2; exit 1; }
for target in "$app" "$extension"; do
    codesign --verify --strict "$target"
    codesign -d --entitlements :- "$target" > "$run/$(basename "$target").entitlements.plist"
done
python3 - "$run" "$app" "$extension" <<'PY'
import pathlib, plistlib, sys
logs, app, ext = map(pathlib.Path, sys.argv[1:])
prefix = None
for path, bundle, protocols in [(app, "com.epicenterdsp.player", []),
    (ext, "com.epicenterdsp.player.route", ["media-device-protocol.com.epicenterdsp.fusiondev.global"])]:
    info = plistlib.loads((path/"Info.plist").read_bytes())
    signed = plistlib.loads((logs/(path.name+".entitlements.plist")).read_bytes())
    app_id = signed["application-identifier"]
    team_prefix, _, identifier = app_id.partition(".")
    if (identifier != bundle or info["CFBundleIdentifier"] != bundle or info["CFBundleVersion"] != "25"
            or signed.get("com.apple.developer.media-device-extension") != protocols
            or prefix is not None and prefix != team_prefix):
        sys.exit("Firma, protocolo o versión inesperados en " + str(path))
    prefix = team_prefix
PY
device=${2:-}
if [[ -z "$device" ]]; then
    xcrun devicectl list devices --json-output "$run/devices.json"
    device=$(python3 - "$run/devices.json" <<'PY'
import json, sys
with open(sys.argv[1]) as source:
    phones = [d for d in json.load(source)["result"]["devices"]
              if d.get("hardwareProperties", {}).get("deviceType") == "iPhone"]
connected = [d for d in phones if d.get("connectionProperties", {}).get("tunnelState") == "connected"]
choices = connected or phones
if len(choices) != 1:
    sys.exit("Conecta un iPhone o pasa su identificador después de --install.")
print(choices[0]["identifier"])
PY
)
fi
echo "Desbloquea el iPhone para instalar y abrir EpicenterDSP."
xcrun devicectl device install app --device "$device" "$app"
xcrun devicectl device process launch --device "$device" com.epicenterdsp.player
