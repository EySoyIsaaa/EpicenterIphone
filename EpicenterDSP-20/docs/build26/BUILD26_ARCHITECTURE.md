# Build 26: arquitectura Global First

## Piezas

```
             UI SwiftUI (6 pestañas, Liquid Glass)  ·  CarPlay
                              │
                   AudioService (fachada)
            ┌─────────────────┼──────────────────────────┐
            │                 │                          │
   DSPParameterStore   AudioRouteCoordinator      Local bajo demanda
   (config manual       (fase: idle, local,        NativePlaybackController
    única, persistida)   globalArmed, globalActive,  └ NativeAudioEngine
            │            globalBlocked, interrupted,   └ NativeAudioSessionManager
            │            failed)                            │
            │                 │                             │
            │        AudioSessionAuthority  ◀───────────────┘
            │        (dueño none/local/global/lab + época,
            │         reserva de Global, historial)
            │                 ▲
            └──▶ GlobalPlayback (host)  ──▶ AVAudioEngine Global ── GlobalAudio (render)
                              ▲                                   └ MDPLinkReceiver (anillo PCM)
                              │ localhost 127.0.0.1:47219
                   Extensión MediaDevice (MDPDriver + MDPLinkSender)
```

## Reglas

1. **Una sola autoridad de sesión.** Todas las mutaciones de `AVAudioSession` (categoría, activación, preferencias, override) pasan por `AudioSessionAuthority.perform(_:owner:epoch:)`. Si el llamador no es el dueño actual, o su época ya caducó, no se toca la sesión y la llamada lanza un error. Así se invalidan los callbacks atrasados.
2. **Intención y dueño son cosas distintas.** `reserveGlobal()` marca la intención del usuario: Tiempo real está armado. Desde ese momento Local no puede admitirse aunque todavía sea el dueño confirmado. `claimGlobal()` solo tiene éxito con la reserva activa y sin otro dueño.
3. **La admisión de Local es atómica y va primero.** `admitLocal()` rechaza en cuatro casos: Global reservado, sesión en manos de Global o del laboratorio, o salida actual igual al dispositivo virtual de EpicenterDSP. `loadTrack` la comprueba antes de cualquier `setCategory`/`setActive` y vuelve a verificar la ruta después de activar. Un rechazo no marca la pista como fallida ni salta a la siguiente; la UI muestra una alerta con un botón a Tiempo real.
4. **Local se crea bajo demanda.** Abrir la app, la biblioteca, cualquiera de las seis pestañas, los presets o los parámetros nunca construye `NativePlaybackController`. Solo lo crea `AudioService.localControllerForTransport()` tras una intención de transporte admitida. CarPlay pasa por la misma fachada. `NativePlaybackController.shared` queda como intención de transporte para pruebas y la fixture del simulador.
5. **Una sola configuración DSP.** `DSPParameterStore.manual` contiene:
   - Classic y Headphones, intensidad, barrido, ancho, balance y volumen;
   - EQ de 31 bandas y su activación;
   - preamp de ±12 dB;
   - reverb y hall.

   Se persiste en `epicenter.dsp` y se mantiene sincronizada la clave `epicenterMode` de la 12.0. Migra desde la 12.0 (`epicenterMode`) y desde el prototipo Global (`fusion.global.controls`).
   - Local aplica instantáneas completas en su cola serie.
   - Global se suscribe directamente al almacén, en el hilo principal, y escribe a su render mediante seqlock (`RealtimeEpicenter`).
   - AutoEQ y AutoEpicenter son ajustes por pista solo de Local; Global usa siempre la configuración manual.
6. **Motores independientes.** Local y Global tienen cada uno su `AVAudioEngine`, buffers, estado y ciclo de vida. Comparten el mismo grafo de efectos (`EpicenterEffectsGraph`: preamp → EQ → reverb/hall → limitador de picos). Por eso el preamp, el EQ y la protección de picos son coherentes en ambos.
7. **Apagar Epicenter** solo apaga el bloque Epicenter: no toca EQ, preamp ni efectos. Hay una prueba que lo cubre.

## Traspaso Local → Global (`HandoffRecipe`)

Cada paso es una variable independiente:

| Paso | Qué hace |
|---|---|
| S `stopIO` | Detiene el E/S de Local (`AVAudioEngine.stop`) y conserva pista y posición. En build 25 solo se pausaba. |
| M `withdrawMedia` | Retira Now Playing, los comandos remotos y el “me gusta”. |
| D `deactivate` | `setActive(false, .notifyOthersOnDeactivation)`. |
| `atArm` | El traspaso ocurre al activar el interruptor, no al llegar el peer. |
| `speakerOverride` | Fuerza el altavoz si la ruta resultante es el dispositivo virtual. |

- La receta se captura al armar.
- En Release se usa siempre la candidata G (S+M+D al armar). En Debug y Lab se elige en Tiempo real › Diagnóstico.
- Si la desactivación falla, Local libera igualmente la propiedad: Global nunca queda bloqueado por un Local que no pudo desactivarse.
- Al desarmar vuelven los servicios multimedia de Local, pero **el audio nunca se reanuda solo**.

## Seguridad de ruta (gate)

- `EpicenterGlobalRoute.outputBlockReason` sigue siendo obligatorio. Bloquea:
  - salida vacía;
  - el dispositivo virtual propio, detectado por nombre o UID;
  - AirPlay sin sumidero físico confirmado;
  - cualquier tipo de puerto desconocido.
- Con el gate cerrado, Global descarta el PCM entrante, el render deja la salida a cero y el mezclador queda en volumen 0.
- La UI explica qué hacer y no suena nada. Al abrirse el gate hay un fade de 5 ms.
- Local rechaza la admisión si la salida es el dispositivo virtual. Así se evitan la realimentación y el doble procesamiento.

## Ciclo de vida y recuperación

- **Interrupción:** el coordinador pasa a `interrupted`. Global detiene el grafo y pide reactivar si iOS no indica `shouldResume`.
- **`mediaServicesWereReset`:**
  - la autoridad invalida todas las épocas, pero la reserva de Global (intención del usuario) se conserva;
  - Global vuelve a reclamar la sesión en el siguiente tick con peer;
  - Local reconstruye su `NativeAudioEngine`, restaura los ajustes y recarga la pista en la misma posición, en pausa.
- **Peer perdido:** Global libera la sesión y vuelve a `globalArmed`. Local sigue bloqueado hasta que el usuario desarme.

## Transporte PCM

- Formato fijo: 48 kHz, estéreo Float32, por TCP en localhost.
- Anillo de 8192 muestras; cebado a 2048 muestras (≈ 21,3 ms); IO preferido de 5 ms.
- **No se aumentaron buffers ni latencia.**
- La lectura del anillo se movió a C portable (`GlobalLinkRecovery.h`) para poder probarla en Windows. Con `soft = 0` reproduce exactamente build 25.
- La instrumentación (contadores atómicos y tiempos de callback solo en DEBUG/Lab) está descrita en `BUILD26_EXPERIMENTS.md`.

## Configuraciones de compilación

| Config | Optimización | Diagnóstico, selector de receta y laboratorio PCM | Uso |
|---|---|---|---|
| Debug | -Onone | sí (`DEBUG`) | desarrollo |
| **Lab** | igual que Release | sí (`EPICENTER_LAB`) | mediciones de microcortes con timing real |
| Release | -O | no | lo que se publicaría (no se publica desde esta rama) |
