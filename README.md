# EpicenterDSP para iPhone

Reproductor de música **100 % nativo para iOS** (SwiftUI + AVAudioEngine) con el motor
**Epicenter DSP**: Epicenter Classic y Headphones, ecualizador de 31 bandas, Preamp, efectos,
letras sincronizadas y **Tiempo real**, que aplica el DSP al audio de otras apps (Apple Music,
Spotify, YouTube…) a través de una extensión MediaDevice de iOS 27.

**Versión actual:** 20.0 (build 28) · iOS 15.6 o posterior · Tiempo real requiere iOS 27.

> Repositorio privado y software propietario. Consulta [LICENSE](LICENSE) y
> [SECURITY.md](SECURITY.md).

## Estructura

```text
EpicenterIphone/
├── EpicenterDSP-20/              App de iOS (la que se compila y se sube a Xcode Cloud)
│   ├── ios-native/               Proyecto de Xcode (especificaciones XcodeGen) y código SwiftUI
│   │   ├── Sources/              Pantallas, componentes y servicios de la app
│   │   ├── Global/               Tiempo real: extensión MediaDevice, host y enlace local autenticado
│   │   ├── Support/              Info.plist, iconos y manifiesto de privacidad
│   │   ├── Tests/                Pruebas portables (C++ y Swift)
│   │   ├── IntegrationTests/     Pruebas de integración en simulador
│   │   ├── UITests/              Pruebas de interfaz
│   │   ├── RoutingLabTests/      Arranque aislado del host Global
│   │   ├── ci_scripts/           Script de Xcode Cloud (ci_post_clone.sh)
│   │   └── project*.yml          Variantes del proyecto (local, Global, Intel, Xcode Cloud, labs)
│   ├── plugins/epicenter-native-ios/ios/
│   │   ├── DSP/                  Núcleo Epicenter DSP en C++ y puente Objective-C++
│   │   ├── NativeAudio/          Motor de reproducción, biblioteca SQLite, cola, Auto-EQ
│   │   └── CarPlay/              Integración con CarPlay
│   ├── fusion/                   Letras (LRC/TTML, pugixml) y experimento PCM de Tiempo real
│   ├── scripts/                  Compilación en dispositivo y verificación de regresiones
│   ├── docs/                     Arquitectura, builds 24–26, pruebas físicas e integridad
│   └── ABRIR_APP_NATIVA.command  Genera y abre el proyecto en Xcode
├── tools/epicenter-lab/          Laboratorio offline para probar cambios del DSP con canciones
├── docs/historico/               Hoja de ruta y changelog de la app anterior (Capacitor)
├── .github/                      CI, Dependabot y propietarios del código
├── SECURITY.md                   Política de seguridad y cómo reportar vulnerabilidades
└── LICENSE                       Licencia propietaria
```

## Compilar y ejecutar

Requisitos: Mac con Xcode (SDK de iPhoneOS 27 para Tiempo real) y XcodeGen.

```bash
brew install xcodegen
```

App completa con Tiempo real (la que se publica):

```bash
bash EpicenterDSP-20/ABRIR_APP_NATIVA.command --global
```

Edición local sin extensión, para el simulador:

```bash
bash EpicenterDSP-20/ABRIR_APP_NATIVA.command
```

Compilar o instalar en un iPhone desde la terminal:

```bash
bash EpicenterDSP-20/scripts/global-device.sh --build
```

```bash
EPICENTER_TEAM=TU_TEAM_ID bash EpicenterDSP-20/scripts/global-device.sh --install
```

Los proyectos `.xcodeproj` se generan a partir de los `project*.yml` y no se versionan.
Guía detallada: [EpicenterDSP-20/docs/DEVELOPMENT_SETUP.md](EpicenterDSP-20/docs/DEVELOPMENT_SETUP.md) ·
[firma y pruebas](EpicenterDSP-20/docs/EPICENTERDSP_20.md).

## Xcode Cloud

El flujo ejecuta `EpicenterDSP-20/ios-native/ci_scripts/ci_post_clone.sh`, que genera
`EpicenterDSP-20-Global-Intel.xcodeproj` desde `project-xcode-cloud.yml`. El Team ID llega
por la variable de entorno `EPICENTER_TEAM` del flujo; nunca se guarda en git. No muevas ni
renombres la carpeta `EpicenterDSP-20` sin actualizar antes el flujo en App Store Connect.

## Pruebas

Pruebas portables del DSP, las letras, el puente comercial y el enlace Global (cualquier
máquina con `clang++` y Python 3):

```bash
python3 EpicenterDSP-20/scripts/verify_fusion.py
```

En GitHub Actions:

- **Checks** (cada push y PR): escaneo de secretos con gitleaks; validación de scripts,
  plists y especificaciones; pruebas portables en C++ y Swift; compilación del laboratorio DSP.
- **EpicenterDSP Global iOS** (PR que tocan `EpicenterDSP-20/`): compilación para iPhone y
  pruebas de audio, migración, letras, navegación y enlace Global en el simulador.

## Seguridad

- El enlace de audio de Tiempo real exige un handshake mutuo HMAC-SHA256 con una clave
  por instalación guardada en el Keychain compartido por la app y la extensión.
- Las builds Release no registran títulos, rutas ni URLs de la biblioteca.
- La app y la extensión incluyen manifiestos de privacidad: sin rastreo ni recogida de datos.

Detalles y cómo reportar un problema: [SECURITY.md](SECURITY.md).

## Versiones anteriores

La app híbrida React/Capacitor (v7), el servidor web opcional y la versión Android se
retiraron del repositorio el 7 de diciembre de 2026. Siguen disponibles en el historial de
git y en la etiqueta [`legacy-capacitor`](../../tree/legacy-capacitor).
