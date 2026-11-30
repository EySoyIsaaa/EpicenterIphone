# EpicenterDSP 20.0 · Build 25

## Qué ocurrió en el iPhone

En el iPhone 15 Pro Max con iOS 27.2.1 el build 24 recibió 347 paquetes y 355 328 frames. El listener tenía un peer, el motor figuraba activo y el motor local estaba suspendido. El anfitrión reportó el puerto MediaDeviceExtension con UUID 45504943-474C-4F42-8000-000000000001. La compuerta reconoció la salida propia. El contador de frames entregados al grafo quedó en cero. La petición de altavoz fue seguida por un cambio de configuración que seguía mostrando ese UUID. Los 4.096 frames de overrun contabilizan falta de espacio en el anillo. El RMS antiguo se calculaba después de la compuerta; esa captura no permite determinar si los paquetes contenían música o silencio digital.

La causa inmediata del silencio está demostrada. La decisión interna de iOS que asignó esa ruta sigue pendiente de aislar. La barra, el tutorial y el código del núcleo comercial no intervienen en la decisión de permitir una salida.

## Comparación reproducible

La referencia local etiquetada `global-v0.1-working` apunta a `5bb0fab`. Se verificó el historial completo del respaldo `.dev-build/epicenter-global-v0.1-backup.bundle` en la copia Fusion DEV. La publicación independiente corresponde a `4d546b0`. Su GlobalPlayback, GlobalAudio, LocalLink, GlobalExtension y generador Global tienen los mismos blobs Git que la etiqueta. La copia comercial IOS APP EPICENTER aporta el reproductor nativo y su configuración. La base unificada está etiquetada en GitHub como `epicenter-20-build-24`, commit `47ee00a`. [Prototipo público](https://github.com/EySoyIsaaa/epicenterdsp-global-ios/tree/4d546b0f341054f4c33b401a6f1861989385e894) · [Build 24](https://github.com/EySoyIsaaa/EpicenterIphone/tree/epicenter-20-build-24)

| Aspecto | Independiente | Comercial original y unificado |
| --- | --- | --- |
| Arranque | El anfitrión dedicado abre su pantalla Global y lee fusion.global.controls. | RootView abre Inicio. AudioService inicializa NativePlaybackController, que crea y prepara un motor, instala observadores y registra comandos remotos. El build 24 también accedía al singleton local desde la inicialización, controles y diagnóstico de Global. Marcar Local como suspendido no destruye esos objetos. |
| Sesión | Instancia compartida en su propio proceso. Configura playAndRecord, modo default. | La app comercial configura playback al reproducir. En la unificación ambos pipelines comparten la instancia del anfitrión. Global solicita la misma categoría, modo y opciones que el independiente. |
| Opciones y política | 41 = 0x01 mixWithOthers + 0x08 defaultToSpeaker + 0x20 allowBluetoothA2DP. No selecciona explícitamente routeSharingPolicy. | Coincide con la captura. Se descarta un cambio de esos tres bits como diferencia entre las fuentes. Se mide la política efectiva antes y después de cada operación. |
| Orden | Peer → categoría → preferencia de 48 kHz → preferencia de 5 ms → activación → micrófono integrado como entrada preferida si existe → grafo → prepare/start → aplicar controles → comprobar puertos. | En el build 24 Global también arranca al conectar el peer. Antes toma el transporte de Local, pausa el motor, retira los comandos/Now Playing y entrega la propiedad de la sesión. Su grafo aplica controles antes de prepare/start. Una preferencia de 5 ms puede negociar los 21,33 ms observados. |
| Salida | AVAudioSourceNode → EQ → peak limiter → mainMixer → salida negociada por AVAudioEngine. Cierra ante el dispositivo propio. | El unificado usa el grafo comercial compartido con EQ, Preamp, reverberación, hall y limitador. Ninguno de los dos fija un UID de DAC en outputNode. Los canales y la frecuencia del nodo describen un formato. |
| Cambios de ruta | Relee currentRoute al recibir notificaciones y al sondear. Detiene y reconstruye el grafo tras interrupciones o reinicios del servicio. | Global observa también la ruta anterior y puede pedir recuperar el altavoz cuando era la única salida física. Local conserva observadores con guardas en su cola. El build 25 registra estado, puertos, errores y orden de llamadas. |
| Multimedia | El anfitrión dedicado carece de Now Playing y comandos locales. | El comercial publica metadatos y progreso y registra transporte y favorito. En el build 24 un evento ya encolado podía volver a escribir el estado del comando favorito tras retirar su target. Se cerró esa vía. Su relación causal con el enrutamiento queda abierta. |
| Driver y transporte | Dispositivo virtual estable, AudioServerPlugIn, localhost 47219, estéreo Float32 a 48 kHz. | El driver, UUID, protocolo y extensión son equivalentes para esta comparación. La extensión del build 24 añadió el import de ExtensionFoundation. La entrega de PCM al listener quedó confirmada en el teléfono. |
| Identidad y ciclo de vida | Host fusiondev.globalhost y extensión correspondiente, interfaz dedicada, URL para abrir desde la otra app, audio en segundo plano. | Host com.epicenterdsp.player, extensión com.epicenterdsp.player.route. El esquema URL antiguo desapareció. Ambos declaran audio en segundo plano y el mismo protocolo. El anfitrión del prototipo y el unificado declaran el entitlement como array vacío y la extensión declara el protocolo. El diagnóstico de firma del instalador coteja los binarios. |
| Persistencia | Las preferencias originales viven en el contenedor del prototipo. | La app comercial mantiene biblioteca, preferencias y epicenter.dsp. Las variantes aisladas leen los controles compartidos al arrancar. Los ajustes de prueba de intensidad y modo duran esa ejecución. Volver a Unificado recupera los controles comerciales. |

## Qué comprobar en el SDK y en el dispositivo

El workflow fija Xcode 27.2. `routing-sdk.py` inspecciona las interfaces públicas y cabeceras de MediaDevice, AVSystemRouting y AVFAudio del SDK de dispositivo realmente seleccionado. El artefacto `build25-xcode/routing-sdk.txt` contiene nombres de símbolos y huellas de los archivos. Para repetir en la Mac:

~~~sh
python3 EpicenterDSP-20/scripts/routing-sdk.py "$(xcrun --sdk iphoneos27.2 --show-sdk-path)"
~~~

MediaDevice registra y activa el destino anunciado por la extensión. AVSystemRouting proporciona a la app emisora control sobre el dispositivo remoto. El host observa los puertos de **su** AVAudioSession mediante currentRoute. Una ruta observada con el UID propio justifica mantener la salida cerrada. No hay una medición independiente del transductor en estos datos. [Apple · MediaDevice](https://developer.apple.com/documentation/mediadevice/creating-a-media-device-extension) · [Apple · AVSystemRouting](https://developer.apple.com/documentation/avsystemrouting/routing-and-streaming-media-to-remote-devices) · [Apple · currentRoute](https://developer.apple.com/documentation/avfaudio/avaudiosession/currentroute)

El override a speaker pertenece a playAndRecord y puede cambiar con la ruta. La política independent está destinada al caso de vídeo inalámbrico gestionado por el sistema. setOutputDataSource selecciona fuentes ofrecidas por determinados accesorios USB. Se incluye una prueba Debug con la categoría pública multiRoute para observar cómo negocia iOS una salida física. Solo permite una salida física identificada en este experimento. [Override de altavoz](https://developer.apple.com/documentation/avfaudio/avaudiosession/overrideoutputaudioport(_:)) · [Política independent](https://developer.apple.com/documentation/avfaudio/avaudiosession/routesharingpolicy-swift.enum/independent) · [Fuente USB](https://developer.apple.com/documentation/avfaudio/avaudiosession/setoutputdatasource(_:)) · [Categoría multiRoute](https://developer.apple.com/documentation/avfaudio/avaudiosession/category-swift.struct/multiroute)

**Distribución comercial.** La ficha del entitlement exige dedicar la app contenedora a entregar e instalar la extensión y excluye otros entitlements administrados. El acuerdo del programa describe la extensión como un mecanismo de envío a otro dispositivo. Para publicar la combinación de reproductor comercial y reprocesamiento local hace falta aclarar con Apple la autorización aplicable. Que el prototipo se ejecutara y que el build 24 se firmara demuestra hechos técnicos concretos; el motivo de selección del UID en este iPhone sigue siendo una pregunta independiente. [Apple · entitlement](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.media-device-extension) · [Acuerdo del programa, sección 3.3.7(L)](https://developer.apple.com/support/downloads/terms/apple-developer-program/Apple-Developer-Program-License-Agreement-English.pdf#page=37)

La inspección de iPhoneOS27.2.sdk identificó arm64e-apple-ios.swiftinterface de MediaDevice (SHA-256, prefijo c1725d7f9b5ead78), AVSystemRouting (022181e2adfcf9f8) y AVAudioSession.h (40d14cf57687a516). Revisamos activateDevice, startRealtimeSampleDelivery, AVSystemRouteController, overrideOutputAudioPort y setOutputDataSource. No encontramos una API pública documentada en esas superficies para excluir el UID propio y escoger por UID un puerto físico alternativo para este AVAudioEngine. No hay en esas declaraciones evidencia de que iOS clasifique el host por la presencia de seis pestañas, por sus preferencias o por el Bundle ID comercial. [Inventario extraído de Xcode 27.2](https://github.com/EySoyIsaaa/EpicenterIphone/actions/runs/46510970230)

## Instalar desde el PR en la Mac Intel

Conecta y desbloquea el iPhone. Abre Overtime para cargar el SDK 27.2 y Swift 6.4.2 de tu instalación. Desde el clon existente:

~~~sh
git fetch origin
git switch codex/build-25
git pull --ff-only origin codex/build-25
xcrun swift --version
xcodebuild -showsdks | grep iphoneos
bash EpicenterDSP-20/scripts/global-device.sh --install
~~~

Para un primer clon usa `git clone -b codex/build-25 https://github.com/EySoyIsaaa/EpicenterIphone.git` y entra en EpicenterIphone. XcodeGen debe estar instalado. Si hace falta indica el equipo de Apple con `export EPICENTER_TEAM="TU_TEAM_ID"`. Para seleccionar explícitamente una toolchain instalada usa `export EPICENTER_TOOLCHAIN="IDENTIFICADOR_DE_LA_TOOLCHAIN"`. El script informa el ejecutable Swift y el SDK efectivos, comprueba la versión indicada por el módulo y ejecuta un typecheck antes de generar el proyecto. Intel mantiene los módulos explícitos desactivados. Xcode oficial conserva su proyecto habitual. Con varios iPhones añade el identificador después del modo. Los registros y los entitlements efectivos quedan en EpicenterDSP-20/.dev-build/build25.*/.

## Variantes y orden de prueba

En **Tiempo real → Diagnóstico de audio → Variante al abrir**, elige la configuración, desactiva Global, cambia el destino del Centro de control a la salida física, cierra la app desde el selector y vuelve a abrirla. Verifica el nombre de la variante activa. También puedes usar `-epicenter.debug.routingVariant VALOR` en los argumentos de lanzamiento Debug de Xcode. Release siempre inicia la app comercial.

| Valor | Arranque real y diferencia que mide |
| --- | --- |
| unified | Referencia unificada. Inicio comercial, motor y multimedia locales. Global toma la sesión al conectar la extensión. |
| isolated | El punto de entrada sustituye RootView por la pantalla Global. Se omiten AudioService, controlador, motor, observadores y centros multimedia locales. Conserva el grafo comercial de Global. |
| prototype | Mismo arranque aislado, secuencia y grafo EQ/limitador del prototipo. Aplica los controles después de iniciar. Omite la recuperación de altavoz añadida en el build 24. Conserva las protecciones e instrumentación del build 25. |
| localEngine | Sobre isolated crea únicamente la instancia verdadera de NativeAudioEngine con su grafo preparado. |
| localObservers | Añade al paso anterior el gestor local y sus observadores reales de ruta e interrupción, sin controlador de reproducción. |
| withoutMedia | Inicia el reproductor completo, con callback de ruta y reloj, sin construir los centros locales de Now Playing y comandos ni registrar favoritos remotos. Comparar con unified. |
| earlySession | Conserva el reproductor comercial. Cede el transporte y prepara la sesión y el grafo Global en cuanto se arma, antes de elegir la ruta. Mantiene esa reserva hasta desactivar Global. Anotar si cambia el dispositivo antes de conectar el peer. |
| multiRoute | Desde isolated cambia la categoría a multiRoute con mezcla, sin override de altavoz ni preferencia de entrada. Empezar con auriculares o USB. Si iOS devuelve salida vacía, virtual o múltiple, se registra y permanece silenciado. |

**Primera pasada.** En la misma canción y con el mismo accesorio, compara primero unified e isolated. Si isolated abre la ruta, repite localEngine → localObservers → withoutMedia → unified para localizar el primer cambio reproducible. Si isolated continúa bloqueado, compara prototype con la referencia A; luego earlySession y multiRoute. Cambia una sola condición, repite el par y conserva ambos diagnósticos. Una diferencia entre los dos hosts con la misma sesión y grafo también puede corresponder a identidad, registro o estado de iOS.

**Referencia A sin dos extensiones con el mismo UUID.** Vuelve a la salida física en el Centro de control y cierra ambos anfitriones. En este orden, el primer comando actualiza en el mismo contenedor la app comercial con un paquete temporal sin extensión. El segundo compila y firma el checkout histórico fijado, con su propio Bundle ID y sus fuentes originales.

~~~sh
bash EpicenterDSP-20/scripts/global-device.sh --reference-control
bash EpicenterDSP-20/scripts/global-device.sh --install-reference
~~~

En el independiente abre su interruptor Global y selecciona la salida en el Centro de control. Registra audibilidad y diagnóstico. Para volver a la app unificada, selecciona primero la salida física, desarma y cierra el independiente. El primer comando siguiente reemplaza solo el prototipo por el control sin extensión. El segundo restaura el paquete comercial completo. Los dos contenedores conservan sus datos.

~~~sh
bash EpicenterDSP-20/scripts/global-device.sh --park-reference
bash EpicenterDSP-20/scripts/global-device.sh --install
~~~

Los perfiles de desarrollo deben corresponder a los IDs de cada anfitrión y extensión. Apple puede conservar en caché un destino anterior; espera que cese su sesión y confirma que el listener correcto recibe un peer nuevo. Si hay dos entradas indistinguibles, la comparación queda indeterminada. [Caché de descubrimiento](https://developer.apple.com/documentation/mediadevice/creating-a-media-device-extension)

## Lectura y aceptación física

Copia el diagnóstico en tres momentos por variante: antes de elegir el destino, durante al menos cinco segundos de música y al volver a una salida física. Anota app emisora, accesorio, orden de acciones, qué se oyó y posición de los controles.

| Observación | Interpretación |
| --- | --- |
| framesIn aumenta, packetPeakBeforeGate y packetRMSBeforeGate positivos | El payload contiene señal numérica antes del filtro. nonzeroPacketsBeforeGate recuerda si algún paquete tuvo muestras distintas de cero desde que se armó. Compara el mismo pasaje y escucha. |
| hostOutputs muestra el UUID virtual, routeGate explica el bloqueo, routeDiscardedFrames aumenta | La ruta del anfitrión es insegura. El receptor descarta antes del anillo aunque deje de ejecutarse el callback. El mezclador final también se silencia para contener colas de reverberación. |
| routeGate = clear, engineRunning, renderedSourceFrames crece | El nodo fuente entregó PCM. Al activar Classic o Headphones con intensidad positiva también deben subir processed (bloques) y processedFrames. inputRMS/outputRMS miden el núcleo antes de los efectos posteriores. |
| Puerto físico previo diferente de la ruta presente | lastPhysical sirve para reconstruir la historia. sessionCalls incluye componente, tiempo Unix, resultado/error y puertos antes/después. recentEvents registra peer, ruta, creación y arranque del grafo. localObjectsCreated cuenta construcciones reales desde el inicio del proceso. |
| Recuperación tras un bloqueo | Se marca la frontera de descarte en la cola, se vuelve a cebar con PCM nuevo y se aplica una entrada gradual de 240 frames a 48 kHz. queue, overruns, underruns y la escucha permiten detectar retrasos. ioMs/outputMs/lastUS miden etapas distintas. |

| Matriz pendiente en iPhone | Secuencia |
| --- | --- |
| Transiciones E | Inicio directo en Global; Local sin pista, pausado y reproduciendo → Global; armar antes y después de seleccionar la ruta externa; desarmar y volver a Local. Registrar si cambian peer, categoría y puertos. |
| Salidas F | Repetir en altavoz integrado, audífonos por cable, Bluetooth A2DP, DAC USB, sistema externo y car audio. Anotar nombre, tipo y UID. Probar desconexión y reconexión de cada accesorio. |
| Aplicaciones y controles | Apple Music, Spotify, YouTube y YouTube Music. Alternar bypass, Classic, Headphones, EQ, Preamp y efectos. Escuchar en la salida identificada. Observar duplicación o retorno. |
| Continuidad | Pasar al fondo, bloquear y desbloquear, provocar interrupción, cambiar de salida, desarmar y reproducir un archivo local. Verificar preferencias, biblioteca y navegación. |

La comparación A/B del enrutamiento termina cuando una diferencia se reproduce en el dispositivo y explica la primera operación que cambia el UID. Las pruebas de modelos, las ejecuciones del simulador y un build firmado miden otros aspectos.

## Evidencia y archivos de revisión

La regresión ejecutada en Windows contra la carpeta comercial comparó 4 934 400 bytes de salida. Ambos SHA-256 dieron `7120870571f8b050ec2a0dc96fd9fab08c7dbd7b0b2d0dea4ed128080a28dd64`. El núcleo Classic coincidió con la invocación directa a 44,1, 48, 96 y 192 kHz; también se comprueban Headphones, bypass, parser y framing. El workflow repite la igualdad con la referencia independiente en su propia arquitectura. Los ejecutables y los tiempos del simulador no miden latencia acústica.

En Xcode 27.2 pasaron las 15 pruebas del build 24 y cuatro pruebas nuevas. El ensayo por localhost envía PCM conocido, bloquea la salida con muestras pendientes y comprueba que tras reabrir solo aparece el nuevo contenido. La prueba de arranque crea cinco procesos sucesivos y verifica qué servicios locales se construyen realmente en cada variante. Compilaron los paquetes Global Debug y Release, el prototipo fijado y el control temporal sin extensión. Se verificaron los ajustes de ambos targets Intel en Debug y Release. [Primera ejecución completa de las 19 pruebas](https://github.com/EySoyIsaaa/EpicenterIphone/actions/runs/46512928770) · [Comprobaciones de la revisión actual](https://github.com/EySoyIsaaa/EpicenterIphone/pull/9/checks)

Los cambios de sesión y de grafo están en GlobalPlayback, NativeAudioSessionManager, AudioSessionOperations y NativePlaybackController. Los puntos de entrada y el registro multimedia están en EpicenterApp, LiveScreen, RoutingExperiment, AudioService, NowPlayingManager y RemoteCommandManager. LocalLink mide paquetes y gestiona la cola. GlobalAudio controla el silencio y la entrada gradual; PCMExperiment cuenta frames de DSP activo. Los generadores, el instalador, el workflow y las pruebas verifican empaquetado, rutas, recepción y arranque. [Diff completo del PR](https://github.com/EySoyIsaaa/EpicenterIphone/pull/9/files)
