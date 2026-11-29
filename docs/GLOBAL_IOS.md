# EpicenterDSP Global para iPhone

EpicenterDSP Global es la app complementaria del proyecto Fusion DEV para la ruta MediaDevice. Conserva los modos originales en la app **EpicenterDSP DEV**. Desde **Música → Global** se abre el anfitrión. También puede iniciarse desde su icono y usar Apple Music, Spotify u otra app externa que iOS permita enrutar.

## Compilar y firmar

1. Abre un Mac con Xcode y el SDK iPhoneOS 27 o posterior. Instala XcodeGen con `brew install xcodegen`. Ejecuta `bash ABRIR_APP_NATIVA.command --global` desde la carpeta del proyecto.
2. En Xcode selecciona **EpicenterDSP-Global** y tu iPhone iOS 27 o posterior. El esquema de Global apunta a dispositivo físico y Debug. El esquema **EpicenterDSP-Fusion-DEV** sigue disponible para Fusion en el proyecto generado.
3. Selecciona tu equipo en **Signing & Capabilities** para **EpicenterDSPGlobal** y **EpicenterDSPGlobalExtension**. Los identificadores de desarrollo son `com.epicenterdsp.player.fusiondev.globalhost` y `com.epicenterdsp.player.fusiondev.globalhost.route`. El entitlement de ruta debe estar permitido por la firma correspondiente. El proyecto no aporta un Team ID, perfil ni credenciales.
4. La extensión declara `media-device-protocol.com.epicenterdsp.fusiondev.global` en el entitlement, el UTI y el código. El anfitrión declara la clave como array vacío, de acuerdo con la configuración de desarrollo publicada por EffectDeck para abrir AVAudioSession. La referencia oficial de Apple prescribe declarar la clave en el anfitrión y la extensión. La aceptación del valor por los perfiles y el sistema de esta instalación requiere comprobación. Si Xcode rechaza el entitlement o AVAudioSession devuelve `!pla`, registra el mensaje y los entitlements reales. [Apple · entitlement](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.media-device-extension) · [EffectDeck · firma](https://github.com/satomasahiro2005/EffectDeck)
5. Ejecuta **Run**. Si iOS solicita acceso por la categoría de audio dúplex, comprueba el aviso del sistema. El grafo Global solo usa una fuente PCM del enlace y una salida. No instala un tap de micrófono.

Para identificar problemas de SDK antes de firmar:

```sh
cd ios-native
xcodegen generate --spec project-global.yml
xcodebuild -project EpicenterDSP-Fusion-Global.xcodeproj -scheme EpicenterDSP-Global \
  -configuration Debug -destination 'generic/platform=iOS' \
  -derivedDataPath ../.dev-build/xcode-global CODE_SIGNING_ALLOWED=NO build
```

Para verificar un artefacto ya firmado:

```sh
codesign -d --entitlements :- "ruta/EpicenterDSP Global.app"
find "ruta/EpicenterDSP Global.app" -name '*.appex' -exec codesign -d --entitlements :- {} \;
```

No se solicitó ninguna capacidad a Apple en nombre del usuario. Apple limita el propósito del contenedor que aloja la extensión. El contenedor Global está dedicado a esa ruta y tiene un bundle distinto de Fusion. [Apple · Media Device Extension](https://developer.apple.com/documentation/mediadevice/creating-a-media-device-extension)

## Arquitectura de audio

```text
Reproductor externo → ruta elegida por iOS → Media Device Extension
  → AudioServerPlugIn / WriteMix → ring de envío → TCP localhost
  → framing y ring de recepción → AVAudioSourceNode → EpicenterDSPCore o Headphones
  → EQ / Peak Limiter → salida física de AVAudioEngine
```

La extensión publica un único dispositivo de salida con UID estable y transporte `RemoteStreaming`. Solicita Float32 estéreo intercalado de 48 kHz. El anfitrión separa en dos planos para los núcleos y conserva 48 kHz hasta el mezclador de salida. AVAudioEngine adapta la tasa de hardware si difiere. No se garantiza Hi-Res, Lossless ni reproducción bit-perfect.

Los hilos de audio usan buffers preasignados y contadores atómicos. Los sockets, colas de envío y reintentos viven fuera de los callbacks. La capacidad del ring es finita y el prellenado nominal es 1024 frames, unos 21,3 ms de buffer a 48 kHz. La latencia física total depende también de hardware, enlace, codecs y sistema. La conexión TCP escucha solo en `127.0.0.1:47219`. Se validan la cabecera, los límites y la finitud de las muestras. El enlace DEV no autentica la identidad del proceso mediante firma. El control de UI nunca viaja por el socket, porque el DSP y los controles viven en el anfitrión.

El modo A suspende el núcleo y el EQ. Las protecciones de pico siguen disponibles. El modo B deja pasar por el núcleo seleccionado y después por EQ y limitador. El espectro, RMS y pico cubren el punto antes y después de la etapa PCM, anterior al EQ. La cifra de reducción indica la diferencia de pico por el techo PCM, no la ganancia interna del limitador Apple. El sintetizador de Classic expone su envolvente. El objetivo del medidor es distinguir la señal realmente recibida, procesada y entregada al grafo de salida.

El anfitrión abre una ventana breve de activación en segundo plano y mantiene ejecución por reproducción cuando iOS entrega audio. Se silencia si la sesión intenta devolverla a la propia ruta virtual o si solo hay rutas de tipo AirPlay. Reconstruye el grafo al perder configuración y espera permiso del sistema para reanudar tras una interrupción. Estos comportamientos necesitan pruebas en el dispositivo.

## Protocolo físico

1. Arranca Global y activa el interruptor. Deja A/B en bypass. Comienza a reproducir desde otra app. En **Centro de control → selector de salida**, elige **EpicenterDSP Global**. Mantén volumen moderado.
2. Confirma que aparece la ruta, que se oye salida y que suben los **buffers recibidos**. En bypass, con señal por debajo del techo, la diferencia RMS debe aproximarse a cero. Anota salida física y tasa.
3. Desactiva bypass, selecciona Classic y sube intensidad. Expórtalo con el espectro de 20–120 Hz y RMS de diferencia. Repite en Headphones. Para un control estable, genera el WAV con `python3 scripts/fusion_pcm_hls.py` y reprodúcelo desde un reproductor externo. En B deben subir los bloques procesados. En A debe dejar de subir ese contador.
4. Repite con **Apple Music, Spotify, YouTube Music, YouTube, Tidal y archivos locales**. Marca si el sistema permite elegir la ruta y si entrega PCM. En Spotify prueba audio con Canvas desactivado y registra cualquier sesión que iOS clasifique como vídeo. YouTube con vídeo puede revertir la ruta. El estado de protección del sistema se respeta.
5. Con cada fuente que funcione prueba **altavoz integrado, audífonos Bluetooth CRUSHER 720, bocina Bluetooth, USB-C, car audio y CarPlay** como casos separados. Repite al bloquear, pasar a segundo plano, cambiar canción o app, desconectar y reconectar, y recibir una llamada. Registrar cada resultado, incluso si iOS deniega la ruta.
6. Valida **Local** y **Apple Music dentro de Fusion** después del ensayo. Local debe bloquearse si detecta la salida virtual propia y volver a reproducir al elegir una salida física. La reproducción Fusion ya existe y mantiene su modo de letras. Apple Music externa no depende de MusicKit en Global.

| Resultado observado | Comprobación siguiente |
|---|---|
| La ruta no aparece | Confirmar iOS 27, extensión instalada y firmada, UTI y entitlement. Revisar Console con subsistema `com.epicenterdsp.player.fusiondev.global` |
| Aparece pero indica que no puede conectar | Activar Global con el anfitrión abierto y audio externo reproduciéndose. Verificar enlace localhost y revisar consola de CoreAudio. Si un reemplazo de instalación deja la ruta obsoleta, probar reinicio y registrar |
| Conecta pero hay cero frames | Confirmar que Apple entrega WriteMix para esa app y estado de reproducción. Registrar si muestra vídeo o si el sistema revierte la ruta |
| Recibe PCM pero no suena | Revisar que el anfitrión vea una salida física, que AVAudioSession arranque y que el grafo no detecte realimentación |
| Hay audio con cortes | Registrar cola, underruns, overruns, ruta física y tiempo de núcleo durante un minuto. Las cifras de EffectDeck aportadas por el usuario no son métricas de este proyecto |

## Referencias y atribuciones

El driver y la base de transporte se adaptaron de **ios27-media-device-passthrough**, commit `0ed6091ec6e82d5aa9fb4320bef7a083260f6a0f`, licencia MIT No Attribution. Se incluye el texto de licencia. La revisión consultó **EffectDeck** commit `ea40d0331a15a22be7cc6d1c77f2ea755fbab165`, licencia MIT. El código distribuido aquí usa el DSP y la interfaz propios. [Passthrough · fuentes](https://github.com/satomasahiro2005/ios27-media-device-passthrough/tree/0ed6091ec6e82d5aa9fb4320bef7a083260f6a0f) · [EffectDeck · fuentes](https://github.com/satomasahiro2005/EffectDeck/tree/ea40d0331a15a22be7cc6d1c77f2ea755fbab165) · [EffectDeck · guía](https://effectdeck.nemut.ai/) · [Licencia incluida](../ios-native/Global/LICENSE-MIT-0)
