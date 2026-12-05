#!/bin/bash
# Xcode Cloud · se ejecuta después de clonar, antes de compilar.
# Genera EpicenterDSP-20-Global-Intel.xcodeproj (con su esquema compartido EpicenterDSP-20)
# desde project-xcode-cloud.yml, con el SDK y la toolchain oficiales del Xcode del flujo.
# No toca el código ni el DSP, y no se ejecuta fuera de Xcode Cloud para no sobrescribir
# el proyecto local de Overtime.
set -euo pipefail

if [[ -z ${CI_BUILD_ID:-} ]]; then
    echo "ci_post_clone.sh es solo para Xcode Cloud. En el Mac usa scripts/global-device.sh." >&2
    exit 1
fi
cd "$(dirname "$0")/.."

# Prefer the explicitly configured workflow value; use Apple's value only if valid.
team=${EPICENTER_TEAM:-}
if [[ ! $team =~ ^[A-Z0-9]{10}$ ]]; then
    team=${CI_TEAM_ID:-}
fi
if [[ ! $team =~ ^[A-Z0-9]{10}$ ]]; then
    echo "error: falta el Team ID. Añade la variable de entorno EPICENTER_TEAM al flujo de Xcode Cloud." >&2
    exit 1
fi
export EPICENTER_CLOUD_TEAM=$team

xcodebuild -version
export HOMEBREW_NO_INSTALL_CLEANUP=1 HOMEBREW_NO_ENV_HINTS=1
command -v xcodegen >/dev/null || brew install xcodegen
echo "XcodeGen $(xcodegen --version)"

project=EpicenterDSP-20-Global-Intel.xcodeproj
xcodegen generate --spec project-xcode-cloud.yml
test -f "$project/xcshareddata/xcschemes/EpicenterDSP-20.xcscheme"
if grep -nE 'SWIFT_EXEC|/Users/|Overtime' "$project/project.pbxproj"; then
    echo "error: el proyecto de Xcode Cloud contiene una toolchain o rutas locales." >&2
    exit 1
fi
echo "Proyecto listo: $(pwd)/$project · build $(awk -F'"' '/CURRENT_PROJECT_VERSION/{print $2; exit}' project.yml)"
