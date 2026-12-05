#!/bin/bash
# EpicenterDSP 20.0 · build 26 — instalador para el Mac (doble clic desde Finder).
#
# Úsalo desde el repo clonado en el Escritorio, por ejemplo:
#   ~/Desktop/EpicenterIphone/INSTALAR_BUILD26.command
# Comprueba Xcode/Overtime, instala lo que falte (XcodeGen, con tu permiso), actualiza la
# rama, verifica (pruebas + compilación) e instala en el iPhone. No publica nada, no
# cambia certificados ni perfiles y no toca otras carpetas.
set -uo pipefail
cd "$(dirname "$0")" || exit 1
repo=$(pwd)
branch=claude/build-26-global-first
config_dir="$HOME/.epicenterdsp"

bold() { printf '\n\033[1m%s\033[0m\n' "$*"; }
warn() { printf '\033[33m%s\033[0m\n' "$*"; }
finish() { echo; read -r -p "Pulsa Enter para cerrar esta ventana… " _; }
trap finish EXIT
fail() { printf '\n\033[31m✗ %s\033[0m\n' "$*"; exit 1; }

bold "EpicenterDSP 20.0 · build 26"
echo "Repositorio: $repo"
[[ -d EpicenterDSP-20 ]] || fail "Este archivo debe estar en la raíz del repo EpicenterIphone (junto a la carpeta EpicenterDSP-20)."

# ── 1. Herramientas de Apple ─────────────────────────────────────────────────────────
bold "1/5 · Xcode y Swift"
if ! xcode-select -p >/dev/null 2>&1; then
    xcode-select --install 2>/dev/null
    fail "Faltan las herramientas de Xcode. Termina la instalación que se abrió y vuelve a abrir este archivo."
fi
echo "Xcode seleccionado: $(xcode-select -p)"
xcodebuild -version || fail "Abre Xcode (Overtime) una vez y acepta la licencia: sudo xcodebuild -license accept"
xcrun swift --version 2>&1 | head -n 2
command -v python3 >/dev/null || fail "Falta python3 (viene con las herramientas de Xcode)."
command -v git >/dev/null || fail "Falta git (viene con las herramientas de Xcode)."

# ── 2. XcodeGen (vía Homebrew) ───────────────────────────────────────────────────────
bold "2/5 · XcodeGen"
load_brew() { for b in /opt/homebrew/bin/brew /usr/local/bin/brew; do [[ -x $b ]] && eval "$("$b" shellenv)" && return 0; done; return 1; }
command -v brew >/dev/null || load_brew || true
if ! command -v xcodegen >/dev/null; then
    if ! command -v brew >/dev/null; then
        warn "XcodeGen no está instalado y tampoco Homebrew, que se usa para instalarlo."
        read -r -p "¿Instalar Homebrew ahora desde brew.sh? Te pedirá la contraseña del Mac. [s/N] " answer
        [[ $answer =~ ^[sS]$ ]] || fail "Instala XcodeGen (https://github.com/yonaskolb/XcodeGen) y vuelve a abrir este archivo."
        /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)" || fail "No se pudo instalar Homebrew."
        load_brew || fail "Homebrew se instaló pero no se encuentra; cierra y vuelve a abrir este archivo."
    fi
    brew install xcodegen || fail "No se pudo instalar XcodeGen."
fi
echo "XcodeGen $(xcodegen --version 2>/dev/null)"

# ── 3. Código de la build 26 ─────────────────────────────────────────────────────────
bold "3/5 · Código"
current=$(git rev-parse --abbrev-ref HEAD 2>/dev/null) || fail "Esta carpeta no es un repositorio git."
if [[ $current != "$branch" ]]; then
    fail "Estás en la rama '$current'. Cámbiate con: git checkout $branch  (o clona con -b $branch)."
fi
if [[ -n $(git status --porcelain --untracked-files=no) ]]; then
    warn "Hay cambios locales sin guardar; no actualizo desde GitHub y uso la copia tal como está."
elif git fetch --quiet origin "$branch" 2>/dev/null; then
    git merge --ff-only --quiet "origin/$branch" 2>/dev/null \
        && echo "Actualizado a $(git rev-parse --short HEAD)" \
        || warn "Tu copia tiene commits que GitHub no tiene; sigo con la copia local."
else
    warn "Sin conexión con GitHub; sigo con la copia local ($(git rev-parse --short HEAD))."
fi
git log --oneline -1

# ── 4. Equipo de firma (Team ID) ─────────────────────────────────────────────────────
bold "4/5 · Equipo de firma"
team=${EPICENTER_TEAM:-}
[[ -z $team && -f "$config_dir/team" ]] && team=$(<"$config_dir/team")
if [[ -z $team ]]; then
    detected=$(defaults read com.apple.dt.Xcode IDEProvisioningTeamByIdentifier 2>/dev/null \
        | grep -oE 'teamID = "?[A-Z0-9]{10}' | grep -oE '[A-Z0-9]{10}$' | sort -u)
    [[ -z $detected ]] && detected=$(defaults read com.apple.dt.Xcode IDEProvisioningTeams 2>/dev/null \
        | grep -oE 'teamID = "?[A-Z0-9]{10}' | grep -oE '[A-Z0-9]{10}$' | sort -u)
    [[ $(printf '%s\n' "$detected" | grep -c .) -eq 1 ]] && suggestion=$detected || suggestion=""
    echo "El Team ID son 10 letras/números: Xcode › Settings › Accounts › tu equipo, o developer.apple.com › Membership."
    [[ -n $suggestion ]] && echo "Detectado en Xcode: $suggestion (pulsa Enter para usarlo)"
    read -r -p "Team ID: " team
    team=${team:-$suggestion}
fi
team=$(printf '%s' "$team" | tr '[:lower:]' '[:upper:]' | tr -d '[:space:]')
[[ $team =~ ^[A-Z0-9]{10}$ ]] || fail "Team ID no válido: '$team'."
mkdir -p "$config_dir" && printf '%s\n' "$team" > "$config_dir/team"
echo "Team ID: $team (guardado en $config_dir/team para la próxima vez)"
export EPICENTER_TEAM=$team

# Comparación bit a bit del núcleo DSP con la app comercial, si está en el Escritorio.
for original in "$HOME/Desktop/IOS APP EPICENTER" "$HOME/Desktop/EpicenterIphone-comercial"; do
    [[ -d "$original/plugins/epicenter-native-ios/ios/DSP" && "$original" != "$repo" ]] && export EPICENTER_ORIGINAL="$original" && break
done

# ── 5. Verificar e instalar ──────────────────────────────────────────────────────────
bold "5/5 · ¿Qué hacemos?"
cat <<'MENU'
  1) Verificar todo y, si pasa, instalar Lab en el iPhone   (recomendado)
  2) Solo verificar: pruebas + compilación, sin instalar
  3) Instalar Debug directamente (sin pruebas)
  4) Instalar Release directamente (sin pruebas; receta G fija, sin diagnóstico)
MENU
read -r -p "Opción [1]: " option
option=${option:-1}
cd EpicenterDSP-20 || fail "Falta EpicenterDSP-20."
case $option in
    1|2)
        [[ $option == 1 ]] && echo "Conecta el iPhone por cable y desbloquéalo antes de que termine la verificación."
        if [[ $option == 1 ]]; then bash scripts/build26-mac.sh --install-lab; else bash scripts/build26-mac.sh; fi
        status=$?
        latest=$(ls -dt .dev-build/build26-mac-* 2>/dev/null | head -n 1)
        if [[ $status -ne 0 ]]; then
            [[ -n $latest ]] && open "$latest"
            fail "Algo falló. Se abrió la carpeta de registros: envía summary.txt y los .log con FALLO."
        fi
        ;;
    3) echo "Conecta y desbloquea el iPhone."; bash scripts/global-device.sh --install || fail "La instalación Debug falló (registro en EpicenterDSP-20/.dev-build)." ;;
    4) echo "Conecta y desbloquea el iPhone."; bash scripts/global-device.sh --install-release || fail "La instalación Release falló (registro en EpicenterDSP-20/.dev-build)." ;;
    *) fail "Opción no válida: $option" ;;
esac
bold "✓ Listo"
if [[ $option != 2 ]]; then
    echo "Siguiente: EpicenterDSP-20/docs/build26/BUILD26_PHYSICAL_TESTS.md (pruebas 1 y 4 primero)."
fi
exit 0
