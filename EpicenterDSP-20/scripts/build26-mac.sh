#!/bin/bash
# Build 26 · primera verificación en el Mac (Intel + Overtime o Apple Silicon).
#
# Ejecuta cada paso aunque falle el anterior, guarda un registro por paso y termina con
# un resumen (summary.txt) para enviar de vuelta. No firma nada salvo con --install-lab,
# no publica nada y no toca certificados ni perfiles.
#
#   bash scripts/build26-mac.sh                 # comprobaciones + pruebas + builds sin firmar
#   bash scripts/build26-mac.sh --install-lab   # lo anterior y luego instala Lab en el iPhone
#   bash scripts/build26-mac.sh --only-build    # solo builds sin firmar (Debug y Lab)
#
# Variables opcionales: EPICENTER_TEAM (Team ID para instalar), EPICENTER_TOOLCHAIN,
# EPICENTER_SIMULATOR (UDID del simulador), EPICENTER_ORIGINAL (ruta a la app comercial
# para comparar el núcleo DSP bit a bit).
set -uo pipefail
cd "$(dirname "$0")/.."
root=$(pwd)
mode=${1:-}
case "$mode" in ""|--install-lab|--only-build) ;; *) echo "Uso: $0 [--install-lab|--only-build]" >&2; exit 2 ;; esac
logs="$root/.dev-build/build26-mac-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$logs"
summary="$logs/summary.txt"
failed=0

step() {  # step <nombre> <comando...>
    local name=$1; shift
    echo; echo "══ $name"
    local started=$SECONDS
    "$@" > "$logs/$name.log" 2>&1
    local status=$?
    local line
    if [[ $status -eq 0 ]]; then line="OK     $name ($((SECONDS - started)) s)"
    else
        line="FALLO  $name (código $status, $((SECONDS - started)) s) → $name.log"
        failed=1
        echo "--- últimas líneas de error de $name:"
        grep -E "error:|Error|FAIL|failed|\*\* .* FAILED" "$logs/$name.log" | head -n 25 || tail -n 25 "$logs/$name.log"
    fi
    echo "$line" | tee -a "$summary"
}

preflight() {
    echo "rama=$(git rev-parse --abbrev-ref HEAD) commit=$(git rev-parse --short HEAD)"
    git status --short | head -n 20
    uname -m; sw_vers
    xcode-select -p
    xcodebuild -version
    xcrun swift --version
    command -v xcodegen && xcodegen --version
    command -v python3 && python3 --version
    xcrun simctl list runtimes | grep -i ios || true
    [[ $(git rev-parse --abbrev-ref HEAD) == claude/build-26-global-first ]] || { echo "No estás en claude/build-26-global-first"; return 1; }
    command -v xcodegen >/dev/null || { echo "Falta XcodeGen: brew install xcodegen"; return 1; }
}

portable_checks() {
    if [[ -n "${EPICENTER_ORIGINAL:-}" ]]; then python3 scripts/verify_fusion.py --original "$EPICENTER_ORIGINAL"
    else python3 scripts/verify_fusion.py; fi
}

simulator() {
    if [[ -n "${EPICENTER_SIMULATOR:-}" ]]; then echo "$EPICENTER_SIMULATOR"; return; fi
    xcrun simctl list devices available -j | python3 -c 'import json,sys
devices = json.load(sys.stdin)["devices"]
for runtime, items in sorted(devices.items(), reverse=True):
    if ".iOS-" in runtime:
        for d in items:
            if d["name"].startswith("iPhone"):
                print(d["udid"]); sys.exit()
sys.exit("No hay simulador de iPhone disponible")'
}

simulator_tests() (  # subshell: the cd must not leak into the next steps
    device=$(simulator) || exit 1
    echo "Simulador: $device"
    cd ios-native || exit 1
    xcodegen generate --spec project.yml || exit 1
    xcodebuild -project EpicenterDSP-20.xcodeproj -scheme EpicenterDSP-20 \
        -destination "platform=iOS Simulator,id=$device" -parallel-testing-enabled NO \
        -resultBundlePath "$logs/Build26.xcresult" CODE_SIGNING_ALLOWED=NO test
)

device_build() { bash scripts/global-device.sh "$1"; }

echo "Registros: $logs"
step 0-preflight preflight
if [[ "$mode" != --only-build ]]; then
    step 1-portable-checks portable_checks
    step 2-simulator-tests simulator_tests
fi
step 3-device-build-debug device_build --build
step 4-device-build-lab device_build --build-lab
if [[ "$mode" == --install-lab ]]; then
    if [[ $failed -ne 0 ]]; then
        echo "NO INSTALADO   hay pasos fallidos; corrígelos antes de instalar" | tee -a "$summary"
    else
        step 5-install-lab device_build --install-lab
    fi
fi

if [[ -d "$logs/Build26.xcresult" ]]; then
    xcrun xcresulttool get test-results summary --path "$logs/Build26.xcresult" > "$logs/test-summary.json" 2>/dev/null \
        && echo "Resumen de pruebas: test-summary.json" >> "$summary"
fi
echo
echo "══ Resumen ($summary)"
cat "$summary"
echo
echo "Envía summary.txt y los .log con FALLO de: $logs"
exit $failed
