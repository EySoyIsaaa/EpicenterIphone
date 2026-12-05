#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../ios-native"
mode=${1:---install}
case "$mode" in --open|--install|--build|--install-lab|--build-lab|--install-release|--build-release|--reference-control|--build-control|--install-reference|--build-reference|--park-reference) ;; *) echo "Uso: $0 [--open|--build|--install|--build-lab|--install-lab|--build-release|--install-release|--reference-control|--build-control|--install-reference|--build-reference|--park-reference] [ID del iPhone]" >&2; exit 2 ;; esac
# Debug (default): diagnostics, unoptimized. Lab: optimized + diagnostics and handoff
# selector (EPICENTER_LAB). Release: what the owner would ship (no lab UI).
configuration=Debug
case "$mode" in
    --install-lab|--build-lab) configuration=Lab; mode=${mode%-lab} ;;
    --install-release|--build-release) configuration=Release; mode=${mode%-release} ;;
esac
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
module=$(find "$sdk_path/System/Library/Frameworks/MediaDevice.framework/Modules" -name 'arm64*-apple-ios.swiftinterface' | head -n 1)
if [[ -n "$module" ]]; then
    python3 - "$swiftc" "$module" <<'PY'
import pathlib, re, subprocess, sys
def version(text):
    match = re.search(r"Swift version (\d+)\.(\d+)", text, re.I)
    return tuple(map(int, match.groups())) if match else None
compiler = version(subprocess.check_output([sys.argv[1], "--version"], text=True))
with pathlib.Path(sys.argv[2]).open() as stream:
    sdk = version("".join(stream.readline() for _ in range(8)))
if compiler and sdk and compiler < sdk:
    sys.exit(f"Swift {compiler[0]}.{compiler[1]} es anterior al módulo MediaDevice de Swift {sdk[0]}.{sdk[1]}. Abre Overtime o selecciona EPICENTER_TOOLCHAIN antes de compilar.")
PY
fi
probe=$(mktemp -d "${TMPDIR:-/tmp}/epicenter-swift.XXXXXX")
trap 'rm -f "$probe/probe.swift" "$probe/result"; rmdir "$probe"' EXIT
printf '%s\n' 'import MediaDevice' 'import AVFAudio' > "$probe/probe.swift"
if ! "$swiftc" -sdk "$sdk_path" -target arm64-apple-ios27.0 -typecheck "$probe/probe.swift" > "$probe/result" 2>&1; then
    head -n 8 "$probe/result" >&2
    echo "El compilador $swiftc no puede importar MediaDevice con $sdk. En Intel abre Overtime, comprueba xcrun swift --version (6.4.2 con tu SDK 27.2) o define EPICENTER_TOOLCHAIN con el identificador instalado." >&2
    exit 1
fi
root="$(cd .. && pwd)/.dev-build"
scheme=EpicenterDSP-20
product="EpicenterDSP.app"
bundle=com.epicenterdsp.player
build=27
case "$mode" in
    --install-reference|--build-reference)
        mkdir -p "$root"
        checkout=$(mktemp -d "$root/prototype.XXXXXX")
        git -C "$checkout" init -q
        git -C "$checkout" fetch --depth 1 https://github.com/EySoyIsaaa/epicenterdsp-global-ios.git 4d546b0f341054f4c33b401a6f1861989385e894
        git -C "$checkout" checkout --detach FETCH_HEAD
        [[ $(git -C "$checkout" rev-parse HEAD) == 4d546b0f341054f4c33b401a6f1861989385e894 ]]
        cd "$checkout/ios-native"
        spec=project-global.yml
        project=EpicenterDSP-Fusion-Global
        scheme=EpicenterDSP-Global
        product="EpicenterDSP Global.app"
        bundle=com.epicenterdsp.player.fusiondev.globalhost
        build=22
        configuration=Debug
        ;;
    --reference-control|--build-control|--park-reference)
        spec=project-reference-control.yml
        project=EpicenterDSP-Reference-Control
        if [[ "$mode" == --park-reference ]]; then bundle=com.epicenterdsp.player.fusiondev.globalhost; fi
        export EPICENTER_CONTROL_BUNDLE="$bundle"
        ;;
esac
xcodegen generate --spec "$spec"
if [[ "$mode" == --open ]]; then
    open -a "${DEVELOPER_DIR%/Contents/Developer}" "$project.xcodeproj"
    exit
fi

mkdir -p "$root"
run=$(mktemp -d "$root/build$build-$configuration.XXXXXX")
echo "Registros y productos: $run"
args=(-project "$project.xcodeproj" -scheme "$scheme" -configuration "$configuration" -sdk "$sdk"
      -destination 'generic/platform=iOS' -derivedDataPath "$run/DerivedData")
if [[ "$scheme" == EpicenterDSP-Global && $(uname -m) == x86_64 ]]; then
    args+=("SWIFT_EXEC=$swiftc" SWIFT_ENABLE_EXPLICIT_MODULES=NO)
fi
if [[ -n "${EPICENTER_TEAM:-}" ]]; then args+=("DEVELOPMENT_TEAM=$EPICENTER_TEAM"); fi
xcodebuild "${args[@]}" -showBuildSettings > "$run/settings.txt"
if [[ "$mode" == --build || "$mode" == --build-control || "$mode" == --build-reference ]]; then
    xcodebuild "${args[@]}" CODE_SIGNING_ALLOWED=NO build 2>&1 | tee "$run/build.log"
    exit
fi
xcodebuild "${args[@]}" CODE_SIGNING_ALLOWED=YES -allowProvisioningUpdates build 2>&1 | tee "$run/build.log"
app="$run/DerivedData/Build/Products/$configuration-iphoneos/$product"
if [[ "$mode" == --reference-control || "$mode" == --park-reference ]]; then
    codesign --verify --strict "$app"
    [[ $(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app/Info.plist") == "$bundle" &&
       $(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$app/Info.plist") == "$build" &&
       -z $(find "$app" -name '*.appex' -print -quit) ]] || { echo "Paquete de aislamiento incorrecto" >&2; exit 1; }
else
extension=$(find "$app" -type d -name '*.appex' -print | head -1)
[[ -n "$extension" ]] || { echo "Falta la extensión en el paquete." >&2; exit 1; }
for target in "$app" "$extension"; do
    codesign --verify --strict "$target"
    codesign -d --entitlements :- "$target" > "$run/$(basename "$target").entitlements.plist"
done
python3 - "$run" "$app" "$extension" "$bundle" "$build" <<'PY'
import pathlib, plistlib, sys
logs, app, ext = map(pathlib.Path, sys.argv[1:4])
host, build = sys.argv[4:6]
prefix = None
for path, bundle, protocols in [(app, host, []),
    (ext, host + ".route", ["media-device-protocol.com.epicenterdsp.fusiondev.global"])]:
    info = plistlib.loads((path/"Info.plist").read_bytes())
    signed = plistlib.loads((logs/(path.name+".entitlements.plist")).read_bytes())
    app_id = signed["application-identifier"]
    team_prefix, _, identifier = app_id.partition(".")
    if (identifier != bundle or info["CFBundleIdentifier"] != bundle or info["CFBundleVersion"] != build
            or signed.get("com.apple.developer.media-device-extension") != protocols
            or prefix is not None and prefix != team_prefix):
        sys.exit("Firma, protocolo o versión inesperados en " + str(path))
    prefix = team_prefix
PY
fi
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
if [[ "$mode" == --reference-control || "$mode" == --park-reference ]]; then exit 0; fi
xcrun devicectl device process launch --device "$device" "$bundle"
