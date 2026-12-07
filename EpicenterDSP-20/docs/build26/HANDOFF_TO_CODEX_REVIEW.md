# Handoff a Codex: revisión de build 26 (Global First)

## Identificación

| | |
|---|---|
| Base | `codex/build-25` @ `d8d667b77e332df72decdc46db3500ba9b6d3980` |
| Rama | `claude/build-26-global-first` |
| Último commit de código | `13968e6`. Los documentos van en el commit siguiente (`git log -1`). |
| Copia de trabajo | Carpeta `EpicenterDSP-Build26` en el Escritorio del PC con Windows. Clon independiente con `--no-hardlinks`; push habilitado solo cuando el propietario lo autorizó. |
| App comercial 12.0.0 | Intacta: HEAD `65d237c`, 26 entradas de estado, md5 del estado `ede32b97…` antes y después. |
| Versión | 20.0, build 26, `com.epicenterdsp.player` / `.route`, protocolo MediaDevice sin cambios, familia 1,2. |

## Archivos (rutas relativas a `EpicenterDSP-20/`, salvo el workflow, en la raíz del repo)

**Nuevos**

- `plugins/epicenter-native-ios/ios/NativeAudio/AudioSessionAuthority.swift` (sustituye a `AudioSessionOperations.swift`)
- `…/AudioRouteCoordinator.swift`
- `…/HandoffRecipe.swift` (también `TransportTuning`)
- `…/DSPParameterStore.swift`
- `ios-native/Global/Shared/GlobalLinkRecovery.h`
- `ios-native/Tests/BridgeEquivalenceChecks.cpp`
- `ios-native/Tests/LinkRecoveryChecks.cpp`
- `ios-native/IntegrationTests/AudioOwnershipTests.swift`
- `ios-native/UITests/LazyLocalUITests.swift`
- `docs/build26/*`

**Modificados**

- `RealtimeEpicenter.hpp` (Headphones y rampa de 20 ms)
- `NativePlaybackController.swift` (admisión en `loadTrack`, `yieldForGlobal`/`resumeMediaServices`, reset de servicios, AutoEQ inyectable)
- `NativeAudioSessionManager.swift`
- `NativeAudioEngine.swift` (`stopIO`)
- `RemoteCommandManager.swift`
- `NowPlayingManager.swift`
- `RoutingExperiment.swift`
- `EpicenterGlobalRoute.swift`
- `CarPlaySceneDelegate.swift`
- `AudioService.swift` (fachada perezosa)
- `LocalPlayback.swift`
- `RootView.swift` (alerta y sonda DEBUG)
- `LiveScreen.swift`
- `FusionPCMExperimentView.swift`
- `EpicenterApp.swift`, `SettingsScreen.swift`, `FusionLab.swift`, `FusionPCMExperiment.{h,mm}` (guardas `DEBUG || EPICENTER_LAB`)
- `GlobalPlayback.swift`
- `GlobalAudio.mm`
- `LocalLink.{h,m}`
- `GlobalExtension.swift`
- `project.yml`
- `project-global.yml`
- `scripts/global-device.sh`
- `scripts/verify_fusion.py`
- `.github/workflows/global-ios.yml`
- `FusionPCMChecks.cpp`
- `FusionLyricsIntegrationTests.swift`
- `AutoEQIntegrationTests.swift`
- `OnboardingUITests.swift`

Total: 43 archivos de código, +2445/−371, más la documentación.

## Justificación (resumen; detalle en `BUILD26_ARCHITECTURE.md`)

- **Activación prematura de Local:** se cierra con la admisión atómica (`admitLocal`) antes de cualquier llamada de sesión en `loadTrack`, más la reserva de Global, que separa intención y dueño.
- **Callbacks atrasados:** quedan sin efecto gracias a las épocas de la autoridad.
- **Local perezoso:** ninguna pestaña ni ajuste construye el motor Local.
- **DSP compartido:** una sola configuración manual, aplicada por dos motores independientes.
- **Receta de traspaso:** parametrizada. G es la candidata, no una conclusión: no hay pruebas físicas.

## Riesgos principales para la revisión

1. **El código Swift y Objective-C nunca se ha compilado.** Revisar en especial:
   - aislamiento: `AudioRouteCoordinator` es una clase normal, no `@MainActor`, y se usa desde `GlobalPlayback` (`@MainActor`) y desde `AudioService`;
   - `store.$manual.assign(to: &$dsp)` sobre un `@Published private(set)`;
   - `#if DEBUG` dentro de la cadena de modificadores de `RootView`;
   - `if constexpr` en `GlobalAudio.mm` (requiere C++17, ya configurado);
   - `clock_gettime_nsec_np` en `LocalLink.m`.
2. **Llamadas síncronas desde el hilo principal.** `yieldForGlobal` ejecuta `queue.sync` sobre la cola de Local desde el hilo principal, igual que build 25. Hay riesgo de deadlock si la cola de Local hiciera `main.sync`; no encontré ningún caso.
3. **Reinicio de servicios multimedia en Local:** reconstruye el motor y recarga la pista. Revisar las carreras con los eventos atrasados del motor anterior.
4. **Rechazo de Play con Global activo:** se informa con una alerta. Comprobar que no haya alertas duplicadas, porque coexisten la ruta de `apply(event:)` y la de `admitsLocalTransport`.
5. **CarPlay:** pasa a usar `AudioService.shared` (hilo principal).

## Pruebas (resultados reales en `BUILD26_TEST_RESULTS.md`)

- **Windows:** `verify_fusion.py` termina con código 0.
  - Núcleo con SHA idéntico al de la app comercial.
  - Puente: 352/352 casos.
  - Diferencias intencionales documentadas (Headphones al 0 % ahora seco).
  - Transiciones de 20 ms.
  - Anillo PCM: 0 fallos.
- **Pendiente en el Mac:** todo el XCTest y XCUITest.

## Comparación DSP

| Caso | Commercial 12.0 | Build 25 | Build 26 |
|---|---|---|---|
| Classic, cualquier ajuste | referencia | igual | **igual (bit-exacto en régimen)** |
| Headphones, Volumen 100 | referencia | igual | **igual** |
| Headphones, Volumen < 100 | referencia | **diferente** (atenuaba la salida) | **igual** |
| Classic 0 % | seco | seco | seco |
| Headphones 0 % | sub +6 dB | — | **seco** (cambio intencional) |
| Rampa on/off | — | 5 ms | 20 ms |

## Compilar, firmar e instalar (Mac Intel con Overtime, SDK iOS 27.2, Swift 6.4.2)

0. **Forma habitual del propietario:** clonar la rama en el Escritorio del Mac y hacer doble clic en `INSTALAR_BUILD26.command` (retirado el 7 dic 2026; ver `MAC_BUILD26.md`). Los pasos siguientes son el equivalente manual.
1. **Transferir el código.** El mecanismo lo autoriza el propietario: GitHub, rama `claude/build-26-global-first`, una vez autorizado el push. Opción local sin GitHub: el bundle `build26.bundle` de la carpeta de trabajo en Windows (excluido de git; contiene la rama completa). En el clon del Mac:
   ```
   git fetch /ruta/build26.bundle claude/build-26-global-first:claude/build-26-global-first
   git checkout claude/build-26-global-first
   ```
2. Abrir Overtime y comprobar el compilador:
   ```
   xcrun swift --version   # 6.4.2
   ```
3. Compilar sin firmar como primera verificación:
   ```
   cd EpicenterDSP-20
   bash scripts/global-device.sh --build        # Debug
   bash scripts/global-device.sh --build-lab    # Lab (optimizada + diagnóstico)
   ```
   En x86_64 con Xcode < 27, el script elige `project-global-intel.yml` y la toolchain del SDK. Se puede forzar con `EPICENTER_TOOLCHAIN=<id>`.
4. Instalar en el iPhone conectado y desbloqueado:
   ```
   EPICENTER_TEAM=<TeamID> bash scripts/global-device.sh --install-lab
   ```
   o `--install` (Debug) o `--install-release`. El script:
   - verifica la firma;
   - verifica el bundle ID, `CFBundleVersion = 26` y el protocolo MediaDevice de la extensión;
   - instala y abre la app.

   Firma automática con el equipo del propietario; no se tocan certificados ni perfiles.
5. **Control positivo de build 25:** desde un checkout de `d8d667b`, `bash scripts/global-device.sh --install`. Sustituye a build 26 en el teléfono.
6. Pruebas en el simulador: ver los comandos en `BUILD26_TEST_RESULTS.md`.

No se ha publicado en TestFlight ni en App Store, ni se ha hecho push a GitHub.
