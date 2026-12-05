# EpicenterDSP 20.0 (build 26): registro de cambios

- **Base:** `codex/build-25` @ `d8d667b77e332df72decdc46db3500ba9b6d3980`.
- **Rama:** `claude/build-26-global-first`. No se ha publicado: el push está deshabilitado en esta copia.
- **Identidad sin cambios:** `com.epicenterdsp.player`, extensión `com.epicenterdsp.player.route`, protocolo `media-device-protocol.com.epicenterdsp.fusiondev.global` y familia de dispositivos `1,2`.

## Commits (en orden)

| Commit | Qué cambia |
|---|---|
| `c3f8e77` | **DSP.** Headphones recupera la semántica comercial de Volumen (se elimina la atenuación de build 25). Las transiciones on/off pasan de 5 a 20 ms. Se añade la prueba del puente completo comercial vs build 26. |
| `7c70044` | **Arquitectura.** Autoridad única de sesión con épocas y coordinador con máquina de estados explícita. `loadTrack` comprueba la admisión antes de cualquier `setCategory`/`setActive`. Local se crea bajo demanda y Global usa `DSPParameterStore`. Se maneja el reinicio de servicios multimedia en Local y el laboratorio PCM pasa a ser exclusivo. |
| `a34fd8e` | **Build.** Build 26 y nueva configuración `Lab` (optimizada, con diagnóstico). `global-device.sh` admite `--build-lab`/`--install-lab` y `--build-release`/`--install-release`. CI actualizado. |
| `30e5aee` | **Transporte.** Instrumentación del enlace PCM y del render. Recuperación suave de underruns, conmutable para comparar con build 25. Prueba portable incluida. |
| `5692462` | **Extensión y Tiempo real.** Registro categórico de callbacks MediaDevice (para investigar YouTube Music). Instrucciones claras cuando no hay salida física segura. |
| `aab6143` | **Pruebas.** Propiedad de sesión con sesión falsa, migración DSP, Local perezoso en UI, Onboarding con esperas “hittable” y AutoEQ determinista inyectable. |
| `13968e6` | **CarPlay.** Pasa por la fachada y el almacén DSP único: ya no crea Local solo para leer el estado. |

## Por qué se cambió el orden de los commits

El encargo sugería empezar por la instrumentación. Empecé por el DSP por tres motivos:

- Es la única parte verificable en Windows: compilador C++ disponible y núcleo bit-exacto comparable con la app comercial.
- Es independiente del resto.
- Corrige una regresión audible (Headphones con Volumen < 100) que afecta a todas las pruebas físicas posteriores.

La instrumentación del transporte va después de la autoridad de sesión porque sus diagnósticos muestran el dueño de la sesión y la fase del coordinador.

## Cambios audibles intencionales

1. **Headphones con Volumen < 100:** vuelve a sonar exactamente como la 12.0 comercial. Build 25 atenuaba la salida completa.
2. **Classic y Headphones al 0 %:** ambos pasan a bypass exacto. La 12.0 comercial dejaba en Headphones al 0 % un sub de +6 dB (RMS de diferencia ≈ 0,177 en la señal de prueba). Lo pidió el propietario.
3. **Rampa on/off:** pasa de 5 ms a 20 ms (960 muestras a 48 kHz) para evitar clics.
4. **Underruns del enlace Global:** fade-out de 1 ms sobre el bloque parcial y fade-in de 5 ms al re-cebar. Fuera de un underrun no cambia nada: el flujo continuo es bit-idéntico.

El núcleo `EpicenterDSPCore.cpp` y `EpicenterHeadphonesCore.hpp` no se tocaron. El SHA-256 del render de referencia coincide con la app comercial.
