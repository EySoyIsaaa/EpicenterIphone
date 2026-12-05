# Build 26: matriz de experimentos

Ninguna receta está demostrada físicamente. G es solo la **candidata provisional** de producción hasta que el propietario ejecute esta matriz en el iPhone 15 Pro Max (iOS 27.2.1). Los experimentos están separados de la lógica comercial:

- solo se seleccionan en Debug o Lab (Tiempo real › Diagnóstico de audio);
- Release usa siempre G.

## Configuración de sesión (constante en todas las variantes)

| Motor | Categoría | Modo | Opciones | routeSharingPolicy | Preferencias |
|---|---|---|---|---|---|
| Local | `.playback` | `.default` | `[]` (no mezclable) | `.default` | ninguna |
| Global | `.playAndRecord` | `.default` | `.defaultToSpeaker, .mixWithOthers, .allowBluetoothA2DP` (= 41) | `.default` | 48 kHz · IO 5 ms · micrófono integrado preferido |
| Laboratorio PCM | `.playback` | `.default` | `[]` | `.default` | ninguna |

La variante de lanzamiento `multiRoute` (solo DEBUG/Lab) usa `.multiRoute` + `.mixWithOthers`.

## Variantes

| Id | Qué se prueba | Cómo seleccionarlo |
|---|---|---|
| **A** | Global aislado original: no se crea ningún servicio Local. | Lab → “Variante al abrir” = *Global aislado* (cerrar y reabrir la app). Control positivo de build 25: instalar desde el checkout `codex/build-25 @ d8d667b` con `scripts/global-device.sh --install`. |
| **B** | App unificada en frío: Local nunca se crea. | Variante *Unificado (control)*. Abrir la app y no reproducir nada local. |
| **C** | App unificada después de Local: reproducir una pista local, pausarla y luego activar Tiempo real. | Igual que B, con la receta elegida abajo. |
| **25** | Receta de build 25: pausa, y medios al llegar el peer, sin desactivar. | Receta = *25*. |
| **D** | Detener E/S Local sin desactivar la sesión. | Receta = *D*. |
| **E** | D + desactivar la sesión. | Receta = *E*. |
| **F** | D + retirar Now Playing y comandos, sin desactivar. | Receta = *F*. |
| **G** | D + retirar medios + desactivar (candidata). | Receta = *G* (valor por defecto). |

- Dos interruptores adicionales, también en Diagnóstico:
  - **Forzar altavoz** (`speakerOverride`): el comportamiento de build 25 cuando la única salida resultante es el dispositivo virtual.
  - **Recuperación suave de underruns:** activada por defecto; apagada reproduce build 25.
- La receta y el modo de underrun se aplican al **activar** Tiempo real (desactivar y volver a activar). La variante de lanzamiento requiere cerrar la app desde el selector de apps.
- Cada fila cambia una sola variable respecto a la anterior: D→E añade D; D→F añade M; F→G añade D. Hay una prueba que lo garantiza (`testRecipeMatrixChangesOneVariableAtATime`).

## Procedimiento por variante (C con cada receta)

1. Instalar Lab: `scripts/global-device.sh --install-lab`.
2. Abrir la app. En Tiempo real › Diagnóstico, elegir la receta.
3. Biblioteca → reproducir una pista ~10 s → pausar.
4. Tiempo real → activar.
5. Abrir Apple Music, Spotify y YouTube Music, reproducir, y en el Centro de control elegir **EpicenterDSP Global**.
6. Anotar:
   - si suena procesado y por qué salida;
   - si aparece en la lista de salidas;
   - el tiempo hasta oír audio;
   - los microcortes en 5 minutos.
7. Copiar el diagnóstico (botón **Copiar diagnóstico**) y pegarlo en el informe.
8. Desactivar Tiempo real y comprobar que la biblioteca vuelve a reproducirse con Play, sin arranque automático.

B y A siguen el mismo procedimiento sin el paso 3.

## Campos del diagnóstico relevantes

| Campo | Significado |
|---|---|
| `sessionOwner` | Dueño, época y estado de la reserva. |
| `coordinatorPhase` | Fase actual del coordinador. |
| `handoffRecipe` | Receta activa. |
| `handoff` | Informe categórico del traspaso: `S:stopIO`, `M:withdrawn`, `D:deactivated+released` o `deactivate failed…`. |
| `sessionCalls` | Historial con el antes y después de cada llamada de sesión. |
| `category`, `mode`, `categoryOptions`, `routeSharingPolicy`, `hostOutputs` | Estado real de la sesión. |
| `underruns`, `partialUnderruns`, `reprimes`, `overruns` | Eventos del anillo PCM. |
| `bufferLowWaterFrames` | Nivel mínimo del anillo con el flujo cebado (-1 = aún no medido). |
| `receiveGapMaxUS`, `receiveGapsOver20ms` | Jitter de entrega de la extensión al host. Incluye el sondeo de 5 ms. |
| `callbacks`, `callbackMaxGapUS`, `lateCallbacks` | Planificación del render: un callback tardío llega con un hueco mayor que el doble de la duración esperada. |
| `lastUS`, `peakUS` | Tiempo de render del DSP. |
| `clockDriftPPM` (+ `clockDriftWindowS` ≥ 5 s) | Deriva productor/consumidor. Positiva: la cola crece; negativa: se vacía. |
| `events` | `routeChanges`, `interruptions`, `mediaServicesResets`, `engineStarts`. |
| `peerConnections` | Reconexiones de la extensión. |

## Microcortes: comparación A/B del transporte

1. La misma fuente y la misma salida durante 5 minutos con **recuperación suave = apagada**. Anotar `underruns`, `partialUnderruns`, `receiveGapMaxUS`, `lateCallbacks` y `clockDriftPPM`.
2. Repetir con **recuperación suave = encendida**.
3. Si los underruns coinciden con `receiveGapsOver20ms`, el origen es la entrega (extensión o sondeo).
4. Si coinciden con `lateCallbacks`, es la planificación del render.
5. Una `clockDriftPPM` sostenida de más de ±100 ppm con underruns periódicos indicaría deriva de reloj. Solo en ese caso, y con esas mediciones, valdría la pena evaluar un ASRC. Hoy no se introduce ninguno.

## YouTube Music

La extensión registra en `os_log`, con subsistema `com.epicenterdsp.player.fusiondev.global`, categoría `route`, cada callback MediaDevice: descubrimiento, `activateDevice` con las capacidades negociadas, entrega PCM en tiempo real, `startSession(url)` (sesión por URL), `sendData` y retiro.

Para capturar los registros, con el iPhone conectado al Mac:

1. Abre Console.app y selecciona el iPhone en la barra lateral.
2. Pulsa **Iniciar transmisión** y filtra por `subsystem:com.epicenterdsp.player.fusiondev.global`.
3. Activa Acción › Incluir mensajes de información.
4. Reproduce en YouTube Music y elige EpicenterDSP Global.

Si se cerró la sesión de Console, se puede recuperar después con `sudo log collect --device --last 10m --output ~/Desktop/epicenter.logarchive` y abrir el archivo en Console.

| Lo que aparece en el registro | Interpretación |
|---|---|
| `startSession(url)` y no `startRealtimeSampleDelivery` | YouTube Music intenta una sesión por URL, que este dispositivo no implementa: solo PCM en tiempo real. |
| `activateDevice … realtime=false` | La app no negocia la capacidad de PCM en tiempo real. |
| Ningún callback | La app no ofrece el dispositivo. |

No se usan APIs privadas.
