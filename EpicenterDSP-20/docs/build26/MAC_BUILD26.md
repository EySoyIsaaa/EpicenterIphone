# Build 26: compilar y probar en el Mac

Guía pensada para el Mac Intel con Overtime (SDK iOS 27.2, Swift 6.4.2) y el iPhone 15 Pro Max. No toca tu copia actual ni la app comercial: crea una carpeta nueva a partir del bundle.

## 1. Copiar el bundle al Mac

Copia `C:\Users\Isaias\Desktop\EpicenterDSP-Build26\build26.bundle` al Mac por USB, AirDrop o red local. No pasa por GitHub. En los comandos siguientes se supone que queda en `~/Downloads/build26.bundle`.

## 2. Crear la copia de trabajo (Terminal del Mac)

```bash
cd ~/Desktop
git clone -b claude/build-26-global-first ~/Downloads/build26.bundle EpicenterDSP-Build26
cd EpicenterDSP-Build26
git remote set-url --push origin PUSH_DISABLED_UNTIL_OWNER_AUTHORIZES
git log --oneline -3
```

El último commit debe ser el de esta guía. El push queda deshabilitado, igual que en Windows.

## 3. Preparar las herramientas (solo la primera vez)

```bash
xcode-select -p                 # debe apuntar al Xcode que usas con Overtime
xcrun swift --version           # Swift 6.4.2 con tu SDK 27.2
brew install xcodegen           # si `xcodegen --version` falla
```

## 4. Ejecutar la verificación completa

```bash
cd ~/Desktop/EpicenterDSP-Build26/EpicenterDSP-20
EPICENTER_ORIGINAL="/ruta/a/IOS APP EPICENTER" bash scripts/build26-mac.sh
```

`EPICENTER_ORIGINAL` es opcional; si no tienes la app comercial en el Mac, omítelo. El script ejecuta todos los pasos aunque alguno falle, para ver todos los errores de una vez:

| Paso | Qué hace |
|---|---|
| 0-preflight | Rama, versiones de Xcode, Swift, XcodeGen y simuladores |
| 1-portable-checks | Pruebas C++ (las mismas que pasaron en Windows) |
| 2-simulator-tests | XCTest + XCUITest de la app en un simulador de iPhone |
| 3-device-build-debug | Compila Global para iPhone, sin firmar (Debug) |
| 4-device-build-lab | Igual, en configuración Lab (optimizada + diagnóstico) |

Al final muestra un resumen y la carpeta de registros: `EpicenterDSP-20/.dev-build/build26-mac-<fecha>/`.

**Lo más probable es que la primera vez falle la compilación Swift**: este código no se ha compilado nunca. Es normal. Envíame `summary.txt` y los `.log` marcados como FALLO, y lo corrijo.

Variables útiles:

- `EPICENTER_SIMULATOR=<UDID>` elige el simulador (lista con `xcrun simctl list devices available`).
- `EPICENTER_TOOLCHAIN=<id>` fuerza la toolchain de Overtime si el script no la detecta.
- Para repetir solo las compilaciones: `bash scripts/build26-mac.sh --only-build`.

## 5. Instalar en el iPhone (cuando todo esté en OK)

Conecta y desbloquea el iPhone:

```bash
EPICENTER_TEAM=<tu Team ID> bash scripts/build26-mac.sh --install-lab
```

- Solo instala si todos los pasos anteriores pasaron.
- Firma automática con tu equipo, sin cambiar certificados ni perfiles.
- Verifica bundle `com.epicenterdsp.player`, build 26 y el protocolo MediaDevice de la extensión. Luego instala y abre la app.
- Sustituye a la versión instalada con el mismo bundle (build 25 o la que haya), conservando los datos.

Otras variantes de instalación, directamente con el script existente:

```bash
EPICENTER_TEAM=<Team ID> bash scripts/global-device.sh --install          # Debug
EPICENTER_TEAM=<Team ID> bash scripts/global-device.sh --install-release  # Release (receta G fija, sin diagnóstico)
```

## 6. Después de instalar

Sigue `BUILD26_PHYSICAL_TESTS.md`, empezando por las pruebas 1 (Apple Music en frío) y 4 (después de usar la biblioteca). En cada prueba, copia el diagnóstico desde Tiempo real › Diagnóstico de audio › **Copiar diagnóstico**.

Para registrar YouTube Music, con el iPhone conectado:

1. Abre Console.app y selecciona el iPhone.
2. Pulsa **Iniciar transmisión** y filtra por `subsystem:com.epicenterdsp.player.fusiondev.global`.
3. Reproduce en YouTube Music y elige EpicenterDSP Global.

El procedimiento detallado está en `BUILD26_EXPERIMENTS.md`.
