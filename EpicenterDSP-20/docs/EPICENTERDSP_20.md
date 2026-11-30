# EpicenterDSP 20.0 · implementación y validación

## Arquitectura

El esquema principal conserva los cinco destinos originales y añade **Tiempo real / Live**. Una barra propia evita la pestaña «Más» y conserva el estado de las secciones ya visitadas. Los lectores de pantalla reciben el nombre de cada botón, también con texto de accesibilidad. El tutorial 20.0 utiliza una clave nueva, respeta omisión y se abre desde Tiempo real y Ajustes. La vista dedicada de letras se presenta desde Inicio y conserva el reloj, el desplazamiento, la búsqueda, el ajuste de sincronía y el seek.

En la variante Global hay un target de aplicación, `EpicenterDSP`, y un target **embebido** `EpicenterDSPGlobalExtension`. El driver AudioServerPlugIn, el UTI de MediaDevice, el puerto de escucha, el framing y los buffers del prototipo siguen sirviendo para PCM estéreo a 48 kHz. La app usa el listener cuando el usuario habilita Tiempo real. Al recibir PCM toma el transporte, pausa el motor local y abre la salida física de Global. Si el sistema elige de nuevo la propia ruta virtual, el anfitrión silencia su salida. Si al apagar Global sigue seleccionada la ruta virtual, la interfaz indica cómo volver a elegir una salida física. La aplicación no cambia por sí misma la selección de Centro de control.

La configuración `DSPConfiguration` se almacena en el contenedor y es la fuente compartida de ajustes manuales. `AudioService` actualiza la reproducción local y notifica al grafo Global. Cada fuente tiene su instancia de núcleo y el mismo adaptador C++ con configuración atómica. Ambos grafos reutilizan `EpicenterEffectsGraph` para Preamp, EQ, suma paralela de señal directa, reverberación y Hall, y limitador Apple. Los ajustes automáticos que analizan archivos y el crossfade que utiliza fronteras de una cola siguen ligados al reproductor local. MediaDevice entrega una mezcla sin eventos de canción o cue points. El fallback local para archivos con decodificación superior al presupuesto existente conserva Preamp, EQ y efectos del grafo. Su núcleo Epicenter personalizado sigue limitado al camino PCM compatible del reproductor.

El Preamp tiene rango de −12 a +12 dB y resolución de 0,1 dB, como el rango disponible en Android. Se programa en una unidad de ganancia previa al EQ. Los cambios con el grafo activo solicitan una rampa de 256 frames. La rampa del bypass de Epicenter dura 5 ms al cambiar el estado del algoritmo. Tras la transición, intensidad 0 o Epicenter apagado deja pasar PCM sin procesarlo. El bypass de Epicenter permite que Preamp, EQ y efectos sigan activos.

La interfaz directa con Apple Music, su dependencia MusicKit y la autorización de biblioteca de streaming se retiraron. El selector de audio externo queda a cargo de iOS. Las letras se eligen entre las temporizadas incrustadas, los LRC asociados, las temporizadas de LRCLIB con coincidencia fuerte y las estáticas. Una selección manual del usuario se conserva. LRCLIB usa primero `/api/get` y recurre a `/api/search` cuando corresponde. Envía título, artista, álbum y duración donde se necesitan, sin archivos ni identificadores de cuenta. Usa un User-Agent identificado, timeout, límites de respuesta, cancelación y caché en memoria. La bandera `EPICENTER_LRCLIB` se define en Debug. El usuario puede activar la consulta en Ajustes. Release no define la bandera. La licencia MIT del servidor no concede los derechos de las letras. [API oficial](https://lrclib.net/docs) · [Código del servidor](https://github.com/tranxuanthang/lrclib)

## Compilar y probar en Mac

Desde la raíz, con XcodeGen instalado:

```sh
bash ABRIR_APP_NATIVA.command --global
```

Selecciona el esquema **EpicenterDSP-20** dentro de **EpicenterDSP-20-Global.xcodeproj**. Selecciona un iPhone con iOS 27 o posterior y asigna el mismo equipo a los dos targets. La app usa `com.epicenterdsp.player.fusiondev.globalhost` y la extensión `com.epicenterdsp.player.fusiondev.globalhost.route`, iguales a los identificadores de Global del prototipo. Se conserva el protocolo `media-device-protocol.com.epicenterdsp.fusiondev.global`. El entitlement del host sigue con el array vacío como el prototipo, y la extensión declara el identificador del protocolo. El perfil real deberá autorizar el uso. La app conserva su sesión de audio y la capacidad de audio en segundo plano. Si el sistema muestra una solicitud por la categoría dúplex, el código de Tiempo real toma audio del enlace MediaDevice y no instala entrada de micrófono.

El proyecto incorpora el icono y nombre **EpicenterDSP**, `MARKETING_VERSION=20.0`, build provisional **23** y mínimo de iOS 15.6 para la app. La extensión requiere iOS 27. El host carece de dependencia directa de MediaDevice. Probar la instalación del paquete con extensión sobre un iPhone anterior a iOS 27 sigue pendiente. La variante local compila sin la extensión para verificar versiones anteriores. La pestaña Live informa si la instalación no admite la función.

```sh
cd ios-native
xcodegen generate --spec project.yml
xcodebuild -project EpicenterDSP-20.xcodeproj -scheme EpicenterDSP-20 \
  -configuration Debug -destination "platform=iOS Simulator,id=$SIMULATOR_UDID" \
  -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO test

xcodegen generate --spec project-global.yml
xcodebuild -project EpicenterDSP-20-Global.xcodeproj -scheme EpicenterDSP-20 \
  -configuration Debug -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

Para comprobar la firma del paquete de desarrollo construido e instalado, usa `codesign -d --entitlements :-` sobre `EpicenterDSP.app` y su `.appex`. Verifica el equipo, la extensión embebida, el ID padre, el UTI y que se instala un único icono del nuevo paquete. Si instalaste previamente la app Fusion con otro bundle de DEV, iOS puede conservar ese icono separado y sus datos de prueba. La unificación no borra esa instalación anterior.

## Validación física y de upgrade

1. Instala el esquema unificado con iOS 27. Abre Tiempo real y elige **EpicenterDSP Global** en Centro de control con audio externo. Comprueba salida física, estados desactivado y conectado, y progreso de PCM en Diagnóstico Debug. Repite su apagado y el regreso a una salida física.
2. Prueba Apple Music, Spotify, YouTube y YouTube Music de forma separada. Usa auriculares, bocinas, Bluetooth, car audio y USB. Repite con el teléfono bloqueado, al cambiar de app, al desconectar y reconectar una salida, y durante una interrupción. Registra ruta, duración, silencios, underruns y observación de latencia. El resultado del prototipo de dos apps no sustituye esta prueba.
3. En un archivo autorizado y luego en Global, comprueba Classic y Headphones al 0 %. Comprueba 70 %, cambios de modo, Preamp ±6 dB, EQ, cada efecto y las dos reverberaciones en paralelo. Comparar oscilación de salida al alternar y con señales sin clipping. Confirma que apagar Epicenter no desactiva los demás efectos. Prueba presets y reinicio de la app.
4. Confirma que Local no se reproduce dos veces si Global está armado. El motor se pausa durante la toma de la ruta y los comandos locales se reactivan al liberar. Comprueba la recuperación seleccionando salida física. Verifica seis pestañas en pantalla pequeña, texto grande, VoiceOver y rail del EQ en ambos sentidos.
5. En la variante local, prueba arranque, reproducción, ajustes y letras en iOS anterior. En la variante con extensión prueba además la instalación anterior a iOS 27 y el estado no disponible. Verifica tutorial al instalar o actualizar, omisión y ausencia de repetición. Prueba letras con la red apagada, una respuesta vacía o fallida, cambios rápidos de archivo, y seek de línea.
6. Con una copia de datos autorizada y el mismo bundle en una instalación de prueba, valida que la actualización conserva biblioteca, archivos, favoritos, playlists, historial, ajustes y licencia. La clave nueva de DSP conserva los ajustes previos en el contenedor, con 0 dB si faltaba el Preamp. Si recupera el JSON antiguo de la app Global, preserva su valor de Preamp. Los presets decodificables sin ese campo obtienen 0 dB. La transferencia entre dos contenedores DEV aislados y cualquier almacén WebView de la variante histórica quedan fuera de esta migración automática.

## TestFlight y actualización comercial

La documentación de Apple para `com.apple.developer.media-device-extension` exige declarar la capacidad en el host y la extensión, restringe el contenedor a la entrega e instalación de la extensión y señala que no puede tener otros entitlements administrados. El candidato unificado incluye también el reproductor local. La aceptación de esa composición y sus entitlements para la app existente necesita confirmación oficial, independientemente de que una firma de desarrollo funcione. No se solicitó una capacidad ni se hizo un envío. [Entitlement oficial](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.media-device-extension)

Cuando Apple confirme el empaquetado y se cumpla la matriz física, verifica el App ID vigente en el registro existente, incluido su Team ID, entitlements y perfiles. El ID leído del código base es `com.epicenterdsp.player`. Si corresponde al registro, configura el destino unificado con ese App ID y una extensión hija debidamente firmada. Usa un número de build superior al disponible en el registro. Prueba la migración en un entorno de upgrade autorizado. Conserva el mismo registro y las compras existentes, sin agregar transacciones propias. Luego valida el Archive de Xcode, distribuye primero a los testers internos autorizados y solo después considera la versión 20.0 para revisión. No reutilices las credenciales DEV ni asumas la aceptación del valor vacío para distribución. [Crear una versión de la app](https://developer.apple.com/help/app-store-connect/update-your-app/create-a-new-version/) · [Subir compilaciones](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds/)

## Pruebas y código

En Windows se construyeron y ejecutaron las pruebas C++17 para el parser, el núcleo original, ambos adaptadores, bypass, métricas y framing. Los 4 934 400 bytes de PCM de la regresión original y de DEV coincidieron. Classic coincidió con el núcleo directo a 44,1, 48, 96 y 192 kHz. Headphones coincidió a 48 kHz. A intensidad cero ambas rutas conservaron muestras de seno, impulso, ruido y una señal compuesta con distintos tamaños de bloque y amplitudes. Las pruebas Swift portables cubrieron persistencia de Preamp, presets sin el campo, cola, reloj y coincidencia de letras. Una comprobación HTTPS con metadatos sintéticos observó 404 en /get y una lista JSON con 200 en /search. Las pruebas XCTest de AVAudioEngine, LRCLIB nativo y la interfaz se quedaron preparadas para Xcode. [Resultados de DSP](integrity/20-portable-dsp.json)

Archivos nuevos principales: `RealtimeEpicenter.hpp`, `DSPConfiguration.swift`, `EpicenterEffectsGraph.swift`, `LocalPlayback.swift`, `LiveScreen.swift`, `UpdateTour.swift`, `EQBandScroll.swift`, `EQPresets.swift` y `AudioGraph20Tests.swift`. Los cambios existentes abarcan ambos specs de XcodeGen, el host Global, AudioService, el reproductor, las letras, el EQ, la barra de navegación y los tests. El listado registra los cambios frente al tag de respaldo. [Archivos cambiados](20-FILES.txt)

El driver y transporte conservan la atribución MIT-0 de la referencia Passthrough. EffectDeck sirvió de referencia para la ruta y las condiciones del anfitrión. [Passthrough](https://github.com/satomasahiro2005/ios27-media-device-passthrough) · [EffectDeck](https://github.com/satomasahiro2005/EffectDeck) · [Licencia incluida](../ios-native/Global/LICENSE-MIT-0)
