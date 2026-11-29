# Pruebas de procesamiento PCM · simulador e iPhone

## Preparación

Desde el proyecto en un Mac, genera el destino con `bash ABRIR_APP_NATIVA.command`. En Xcode selecciona **EpicenterDSP-Fusion-DEV**, configuración Debug y tu iPhone. Los controles PCM local y el tap de archivo usan las APIs de la base iOS 15.6. Para el tap de mezcla con HLS, compila con un SDK de iOS 27 o posterior y ejecuta en iOS 27 o posterior. [Firma DEV y MusicKit](DEVELOPMENT_SETUP.md)

En el iPhone abre **Música → Configuración → Fusion Lab → Pruebas de procesamiento PCM**. Baja el volumen antes de usar los tonos. La prueba toma el control de la reproducción mientras la pantalla está activa y lo devuelve al salir. Para oír la diferencia sobre música, usa un archivo propio o uno cuyo procesamiento hayas autorizado.

## Matriz verificable

| Prueba | Procedimiento | Evidencia |
|---|---|---|
| AVAudioEngine | Inicia la señal propia. En B, mueve la intensidad de 0 a 80. Alterna entre A y B dejando transcurrir al menos 1 s para renovar la ventana | PCM presente, contadores, diferencia RMS, espectro, puerta y envolvente. A en estado estable tiene diferencia cero si no hay limitación |
| AVPlayer y tap clásico | Repite la señal WAV de 30 s. Después repite con una canción propia mediante Archivos | Si AVPlayer avanza pero callbacks = 0, el tap no llegó a ejecutarse. Si hay callbacks pero buffers PCM = 0, revisa formato y OSStatus |
| Biblioteca | En el selector de iOS elige un archivo sincronizado sin DRM y una pista añadida del catálogo. Si existe, compara la descarga offline de suscripción | Registra protegido sí/no, URL presente/ausente y nube sí/no. El ensayo de reproducción acepta solo activos sin protección. Una bandera ausente por sí sola no concede acceso |
| HLS propio | Genera el control de abajo. En iOS 27, pega la URL HTTPS del playlist. Repite A y B | Si el reproductor avanza y el tap recibe y modifica PCM, queda demostrada la cadena HLS sin FairPlay. El fixture no representa el catálogo |
| Regresión MusicKit | Detén el experimento. Conecta el servicio en Música, inicia una pista y abre Fusion Lab | La vista general identifica MusicKit y muestra PCM y DSP local como no disponibles. El experimento no se atribuye audio del catálogo |
| Salidas | Repite las pruebas con altavoz, auriculares Bluetooth y USB. En cada ruta exporta el reporte después de estabilizar A y B | Comparar tipo de puerto, frecuencia PCM, canales, tamaño de E/S, muestras limitadas y pico de tiempo de proceso |

El informe se exporta desde **Pruebas PCM**. Contiene la etiqueta de fuente, resultados A/B, RMS, potencia por bandas, estado del núcleo y errores de código. No incluye la URL, la ruta del archivo ni el nombre de la pista. El espectro usa ventana Hann de 8192 muestras y promedia potencia por canales. Los contadores son acumulativos desde el inicio de cada sesión. Los bloques de entrada intercalada se convierten en fragmentos de hasta 1024 muestras por canal. El contador de callbacks y el de bloques sirven para distinguir fragmentación. El límite final ±1 actúa ante picos fuera de escala, también en bypass. El tiempo en microsegundos mide la llamada a EpicenterDSPCore, no el transporte total.

### Control HLS

Desde el proyecto, con Python y FFmpeg:

```sh
python3 scripts/fusion_pcm_hls.py
```

Sirve `.dev-build/pcm-hls/` en un origen HTTPS bajo tu control, con certificado válido para iOS. Publica `control.m3u8`, `init.mp4` y los segmentos fMP4 en la misma ruta. Usa MIME `application/vnd.apple.mpegurl` para .m3u8 y `audio/mp4` o `video/mp4` para los archivos ISO BMFF. Usa solo la señal generada o material que tienes permiso de procesar. La app no incluye un origen de terceros ni cambia las excepciones de seguridad de transporte.

### XCTest

```sh
cd ios-native
xcodegen generate
xcrun simctl list devices available
xcodebuild -project EpicenterDSP-Fusion-DEV.xcodeproj -scheme EpicenterDSP-Fusion-DEV \
  -configuration Debug -destination "platform=iOS Simulator,id=$SIMULATOR_UDID" \
  -derivedDataPath ../.dev-build/xcode -parallel-testing-enabled NO \
  -only-testing:EpicenterDSPTests/FusionPCMIntegrationTests CODE_SIGNING_ALLOWED=NO test
```

En dispositivo físico usa su UUID en `platform=iOS,id=...` y firma Debug. La prueba AVCapture no es necesaria para validar un tap de reproducción. Las pruebas verifican PCM con AVAudioEngine y AVPlayer tanto al procesar como al observar el bypass en el grafo propio. La latencia audible requiere una ruta física de medición y marcas conocidas.

### Interpretar fallos

- Sin callbacks y tiempo de reproducción inmóvil. Revisa el código de `AVPlayerItem.error`, conectividad TLS, permisos de Archivos o estado de la sesión de audio.
- Tiempo de reproducción creciente y cero callbacks. Verifica que el modo clásico se use con una pista de archivo y que el modo HLS use el SDK 27 y el tap de mezcla.
- Callbacks sin bloques compatibles. El prefijo `FusionPCMExperiment` y código -2 indica formato fuera de Float32 mono/estéreo. -3 identifica un AudioBufferList con una disposición inconsistente. Otros códigos del callback provienen de MediaToolbox.
- Bloques DSP en B pero sin diferencia. Verifica intensidad y RMS de entrada. Usa la señal controlada de 84 Hz. Si hay diferencia y abundan muestras limitadas, repite con menor nivel antes de comparar.
- `AudioSession` o `AVAudioEngine` reporta error. Conecta una salida compatible, comprueba la interrupción y vuelve a iniciar la prueba. Registra el dominio y código exportados.

**Estado registrado.** Verificados en Windows el adaptador C++ con el núcleo original, el fixture HLS y la sintaxis Swift. La compilación con SDK de Apple, las pruebas XCTest y la salida física siguen pendientes. [Resultados crudos](integrity/pcm-experiment.json)
