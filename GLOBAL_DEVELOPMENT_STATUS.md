# EpicenterDSP Global · estado de desarrollo

Este repositorio contiene el proyecto iOS experimental y las pruebas portables. La implementación se puede trasladar a Xcode. La ruta de nuestra extensión sigue pendiente de compilación, firma e instalación en un iPhone.

| Fase | Implementación y evidencia |
|---|---|
| 1 · Passthrough | Extensión iOS 27, descubrimiento y selección en el sistema, AudioServerPlugIn adaptado de la referencia MIT-0 y transporte TCP localhost. La app arranca en bypass por defecto en una instalación nueva |
| 2 · Núcleo C++ | AVAudioSourceNode toma PCM del enlace, lo separa en planos y llama al adaptador con memoria preasignada. Las pruebas portables comparan directamente las salidas |
| 3 · Controles y EQ | Classic, Headphones, perilla original, Sweep, Width, Balance, volumen, EQ de 31 bandas, presets y limitador. Los núcleos son los existentes |
| 4 · Rutas y segundo plano | Activación temporal, interrupciones, reintento, eventos de configuración, reconexión TCP y prevención de realimentación. Bluetooth, USB y segundo plano pendientes de iPhone |
| 5 · Interfaz | Selector Local, Apple Music y Global dentro de Música. Global abre la app complementaria. Sigue el lenguaje visual de Epicenter y mantiene las cinco pestañas |
| 6 · Diagnóstico | Medición de buffers, RMS, pico, diferencia, energía de graves, FFT, límite PCM, latencias reportadas, tiempo por bloque, cola y errores. Exportación sin contenido de audio |

## Archivos y decisiones

- `ios-native/project-global.yml` añade el esquema y dos targets Global a la especificación existente. `Global/Extension/` implementa registro y ciclo de vida. `Global/Shared/` delimita el transporte y el formato PCM.
- `Global/Host/` contiene la app dedicada a la extensión, el grafo de salida, controles y diagnóstico. El anfitrión separado responde al alcance descrito por Apple para el entitlement Media Device Extension. La app Fusion no contiene el entitlement.
- `fusion/pcm/` llama directamente a ambos núcleos, recibe controles como una sola palabra atómica y obtiene estadísticas fuera del render. Classic mantiene los parámetros originales. El modo Headphones usa intensidad y volumen. Sweep, Width y Balance pertenecen a Classic.
- `NativeAudio/EpicenterEqualizer.swift`, `Components/EQCurve.swift` y `Components/KnobControl.swift` comparten el comportamiento y recursos visuales. Los nueve presets derivan del código existente. La reverberación y el Hall se identificaron en el grafo local y siguen en esa modalidad.
- `NativeAudio/EpicenterGlobalRoute.swift` y `NativePlaybackController.swift` detectan la ruta Global y bloquean o pausan el transporte local para evitar una segunda etapa Epicenter. Para probar archivos por Global, usa Archivos u otro reproductor externo que iOS enrute.
- `ios-native/Tests/FusionPCMChecks.cpp` verifica identidad de ambos núcleos, A/B, límites de ganancia y framing IPC.

## Pruebas ejecutadas

- Compilación C++17 con advertencias como errores en Windows. Classic coincide con el núcleo directo a 44,1, 48, 96 y 192 kHz. Headphones coincide a la tasa de la ruta Global de 48 kHz. Bypass sin diferencia por debajo del límite. Los tests cubren pico, saturación, parser de paquetes fragmentados y capacidad de ring. El PCM del DSP local conservó el SHA-256 histórico.
- Análisis sintáctico de Swift de Fusion, anfitrión Global y extensión. Validación estática de la especificación, plists y entitlements. El SDK iPhoneOS y el runtime Apple requieren Mac. MediaDevice se valida en dispositivo físico.
- La evidencia de iPhone con EffectDeck es independiente. Sirve como control de referencia, no acredita todavía la ruta de EpicenterDSP Global.

## Siguiente acción concreta

En Mac, genera el proyecto con `bash ABRIR_APP_NATIVA.command --global`. Compila el esquema **EpicenterDSP-Global** sin firma para validar el SDK. Luego selecciona un equipo válido para los targets **EpicenterDSPGlobal** y **EpicenterDSPGlobalExtension** y ejecuta el protocolo de passthrough, primero con la salida integrada. Si no aparece la ruta registra los entitlements firmados. Si aparece sin PCM, registra la conexión y los callbacks antes de activar el DSP. [Instalación, diagnóstico y protocolo](docs/GLOBAL_IOS.md)
