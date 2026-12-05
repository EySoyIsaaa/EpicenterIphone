# Build 26: resultados de pruebas

Solo hay resultados reales de lo que pudo ejecutarse en Windows 11 (g++ 16.1 WinLibs, C++17, `-O2 -Wall -Wextra -Wpedantic -Werror`).

**No hay Swift ni Xcode en esta máquina.** Nada del código Swift u Objective-C de build 26 se ha compilado todavía. La primera compilación debe hacerse en el Mac (ver `HANDOFF_TO_CODEX_REVIEW.md`).

## Ejecutadas en Windows: `python scripts/verify_fusion.py --original "<IOS APP EPICENTER>"` → código de salida 0

| Comprobación | Resultado |
|---|---|
| Núcleo DSP: render de referencia, build 26 vs app comercial 12.0 | SHA-256 idéntico `7120870571f8b050ec2a0dc96fd9fab08c7dbd7b0b2d0dea4ed128080a28dd64` (4 934 400 bytes). Regresiones del núcleo: OK. |
| Puente completo (`BridgeEquivalenceChecks.cpp`): `.mm` comercial vs `RealtimeEpicenter` de build 26 | 352 casos en régimen estable, **0 fallos**. Barrido: 44,1/48/96/192 kHz × mono/estéreo × niveles 0,05/0,3/0,95 × bloques de 64/333/1024/4096. |
| Diferencias intencionales | Classic 0 %: idéntico a la comercial (seco). Headphones 0 %: build 26 seco exacto; la comercial añadía un sub (RMS de diferencia 0,1769 a 44,1 kHz y 0,1768 a 48 kHz). |
| Transiciones (rampa de 20 ms) | 1→0 y 100→0 llegan a seco exacto en 960 muestras a 48 kHz. Salto máximo al conmutar: 0,0131 (régimen 0,0117–0,0150). Headphones 0→100: 0,0220. |
| Puente de build 25 con la misma prueba | 66 fallos, todos de Headphones con volumen < 100. Es la regresión corregida. |
| Experimento PCM (`FusionPCMChecks.cpp`) | OK a 44,1/48/96/192 kHz. Bypass bit-exacto (`bypassDifferenceRMS` 0) y salida igual al núcleo directo. |
| Lectura del anillo PCM (`LinkRecoveryChecks.cpp`) | **0 fallos.** Flujo continuo bit-idéntico con y sin bordes suaves. Mismo calendario (underruns, re-cebados y muestras entregadas idénticos). |
| ↳ paquetes de 441 / callbacks de 256 (bloque parcial) | Salto máximo 0,483 → **0,083** con bordes suaves (salto propio de la señal: 0,065). Primera muestra tras re-cebar: 0,191 → 0,0008. |
| ↳ paquetes de 480 / callbacks de 240 (bloque completo antes del hueco) | El corte sigue siendo duro (0,494 en ambos modos), porque sin look-ahead no se puede anticipar. Primera muestra tras re-cebar: 0,385 → 0,0016. |
| Letras (`FusionLyricsChecks.cpp`) | OK. |

Los informes están en `.dev-build/checks/` (`bridge-equivalence.json`, `pcm-experiment.json`, `link-recovery.json`, `measurements.json`).

## Escritas pero no ejecutadas (requieren Xcode y simulador o dispositivo)

| Prueba | Qué verifica |
|---|---|
| `AudioOwnershipTests` (10 pruebas) | Admisión antes de cualquier llamada de sesión; salida virtual; orden de operaciones de Local; receta G al armar con desactivación antes de que Global reclame; receta 25 al llegar el peer y sin desactivar; liberación aunque falle la desactivación; matriz D–G; invalidación de épocas tras un reinicio; `claimGlobal` exige reserva; exclusividad del laboratorio. Usan una sesión falsa, sin singletons. |
| `DSPParameterStoreTests` (5 pruebas) | Valores por defecto; migración desde 12.0 y desde el prototipo Global; persistencia; límite de ±12 dB del preamp; apagar Epicenter conserva EQ, preamp y efectos. |
| `AutoEQIntegrationTests.testAutoEQDecisionIsDeterministicWithInjectedAnalysis` | Decisión de AutoEQ con análisis y caché inyectados. Se conserva la prueba real de extremo a extremo. |
| `LazyLocalUITests` | Lanzar la app y recorrer las seis pestañas no crea el motor Local. |
| `OnboardingUITests` | Espera a que los controles sean pulsables tras relanzar, sin subir timeouts. |
| Existentes | `CommercialUpgradeTests` (gate, aislamiento, migración de biblioteca), `GlobalReceiverTests`, `FusionPCMIntegrationTests`, `AudioGraph20Tests`, `Navigation24Tests`, `FusionPlayerUITests`, `ColdLaunchRoutingTests`. |

## Comandos en el Mac

```
cd EpicenterDSP-20/ios-native
xcodegen generate --spec project.yml
xcodebuild -project EpicenterDSP-20.xcodeproj -scheme EpicenterDSP-20 \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro' -parallel-testing-enabled NO \
  CODE_SIGNING_ALLOWED=NO test
python3 ../scripts/verify_fusion.py --original "<ruta a la app comercial>"
bash ../scripts/global-device.sh --build        # Global, sin firmar
bash ../scripts/global-device.sh --build-lab
```

En esta máquina no se ha ejecutado ninguno de estos comandos con Xcode.
