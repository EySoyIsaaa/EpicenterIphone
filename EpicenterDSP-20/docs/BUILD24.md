# EpicenterDSP 20.0 (24)

La referencia comercial es el árbol de trabajo local de **IOS APP EPICENTER**, versión 12.0.0 (22) en su especificación nativa. La comparación incluyó los archivos locales. El prototipo validado por el propietario en iPhone corresponde a `global-v0.1-working` (`5bb0fab`). La base unificada es `67fffe8`, respaldada como `epicenter-20-build-23`. El propietario confirmó compilación, firma, instalación y arranque del build 23 en el iPhone 15 Pro Max con iOS 27.2.1.

## Auditoría de experiencia y datos

| Área | Comparación y cambios |
| --- | --- |
| Navegación | Producción usa el TabView del sistema con cinco Label y tinte rojo. Sus ópticas y márgenes vienen de iOS. Para seis destinos visibles, RootView usa una cápsula con el efecto nativo interactivo de iOS 26, indicador animado y material adaptativo en sistemas anteriores. Conserva los cinco símbolos y añade Tiempo real. El área segura reserva sitio para la barra y el minirreproductor. La coincidencia visual exacta en el teléfono requiere inspección. |
| Inicio, reproducción y minirreproductor | Se cotejaron iconos, favorito, cola, controles y transiciones. El adaptador local añade letras y reloj compartido. La carátula utiliza miniaturas y escala con el espacio disponible. Se repuso la animación del minirreproductor. |
| Música, menús y hojas | Biblioteca, cola, búsqueda, filas de canciones, hojas de playlists y acciones contextuales reutilizan los componentes comerciales. |
| Epicenter, efectos y EQ | Perillas y modos Classic y Headphones, efectos, curva y faders se conservaron. El EQ mantiene su navegación horizontal, el Preamp y los presets de la unificación. |
| Estilo, ajustes e idioma | Tema, imagen de marca, degradados, espaciados base y preferencias de idioma se reutilizan. Se restauró el contador de uso para reseñas y se localizó la acción de letras y el acceso Debug. El tutorial 20.0 mantiene su clave de versión. |
| Biblioteca e importaciones | La base SQLite, tablas, identificadores y directorio Documents/AudioLibrary coinciden. Producción guardaba rutas absolutas. El lector del build 24 resuelve archivos y carátulas trasladados al contenedor actual al leer la fila. Conserva rutas vigentes, URL externas y referencias sin destino verificable. |
| Favoritos, historial y playlists | El almacén nativo y sus formatos siguen en uso con epicenter.favorites.v1, epicenter.playlists.v1 y epicenter.recentlyPlayed.v1. Sus referencias usan el ID original de pista. |
| Ajustes y presets | La referencia nativa conserva modo, opciones automáticas, crossfade, idioma y tema en UserDefaults. 20.0 lee esas claves y persiste los controles compartidos en epicenter.dsp. Los presets EQ sin Preamp admiten 0 dB. No se encontró un almacén de presets personalizados en la interfaz nativa 12.0. El árbol también contiene una variante web histórica que utilizaba localStorage. La migración descrita cubre la actualización nativa 12.0. |
| Volumen, segundo plano y rutas | Ambas versiones nativas declaran audio en segundo plano. El controlador local conserva cola y posición al ceder el transporte y recupera sus comandos al desconectar Global. DAC, Bluetooth, USB, volumen, bloqueo y reanudación necesitan pruebas físicas. |

## Investigación de la salida física

En el build 23 el mensaje observado exigía un aumento reciente de frames con el enlace conectado y el cierre de la compuerta de salida. La compuerta examinaba los puertos de la sesión del anfitrión y distinguía su propia ruta, AirPlay o una lista vacía. El icono de la Dynamic Island por sí solo no identifica el puerto.

El prototipo abría el grafo al conectar la extensión. El build 23 esperaba PCM reciente y el controlador local podía desactivar la sesión compartida antes de reconfigurarla. El build 24 abre el grafo al conectar el peer y pausa Local en su cola serie. Entrega la sesión sin un ciclo intermedio de desactivación, mantiene su propiedad durante los reintentos y la devuelve al desconectar. Se conservan playAndRecord, default, mezcla, A2DP, altavoz por defecto, preferencias de 48 kHz y 5 ms, activación y negociación de salida. El driver, el puerto 47219 y el formato del transporte se mantienen.

La compuerta utiliza la ruta actual del anfitrión. Cierra ante una lista vacía, un destino propio o un puerto AirPlay sin salida física comprobada. Comprueba el nombre completo o UUID virtual. Solo solicita restaurar el altavoz cuando era la única salida física observada y el anfitrión terminó en su propia ruta. El grafo arranca silenciado. Durante el bloqueo se drenan muestras para evitar reproducir audio antiguo al recuperar la salida.

## Compilación e instalación

Desde la raíz de EpicenterIphone, con XcodeGen instalado y Overtime activo en la Mac Intel:

~~~sh
git switch main
git pull --ff-only origin main
bash EpicenterDSP-20/ABRIR_APP_NATIVA.command --global
bash EpicenterDSP-20/scripts/global-device.sh --install
~~~

El proyecto **Global-Intel** fija el SDK detectado y el compilador Swift del SDK en host y extensión. Desactiva módulos Swift explícitos en Debug y Release. **Global** usa los ajustes de Xcode oficial. El instalador crea un DerivedData nuevo. Sigue pendiente aislar la contribución de cada ajuste al fallo interno de Xcode 26.3.

Para compilar sin firma usa `--build`. Si necesitas especificar el equipo usa `export EPICENTER_TEAM=TU_TEAM_ID`. Con varios iPhones, usa `--install ID_DEL_IPHONE`. Los ajustes efectivos, el registro y los entitlements firmados quedan en `.dev-build/build24.*/`. El script comprueba los identificadores, build, prefijo de firma y protocolo antes de instalar. Desbloquea el iPhone para abrir la app.

## Comprobación física pendiente

1. Conserva instalada la versión anterior con archivos, playlist y favoritos conocidos. Instala encima y comprueba reproducción local, carátulas, EQ, preferencias y volumen.
2. Activa Tiempo real, inicia audio externo y selecciona EpicenterDSP Global en el Centro de control. En Debug abre **Diagnóstico de audio → Copiar diagnóstico** antes y después de seleccionar la ruta. En Console busca el subsistema com.epicenterdsp.player y la categoría GlobalPlayback.
3. Comprueba que `peer` sea verdadero y que `framesIn` aumente. Lee la salida del anfitrión en `hostOutputs` y la decisión de enrutamiento en `routeGate`. Con la salida permitida, `engineRunning` debe ser verdadero y `renderedSourceFrames` debe aumentar. El valor numérico `gate` pertenece al sintetizador subarmónico. RMS y picos corresponden a entrada y salida del núcleo. Latencia de la sesión, búfer de E/S y tiempo de DSP miden etapas distintas. La audibilidad y la latencia de extremo a extremo requieren prueba física.
4. Comprueba Classic, Headphones, bypass 0 %, EQ, Preamp y efectos con una canción conocida. Repite con auriculares, bocinas, Bluetooth y USB. Bloquea y desbloquea el teléfono, cambia la ruta, provoca una interrupción y regresa a Local. Comprueba ausencia de duplicación y realimentación.

Las regresiones portátiles compararon 4.934.400 bytes de PCM con producción y obtuvieron el mismo SHA-256, `7120870571f8b050ec2a0dc96fd9fab08c7dbd7b0b2d0dea4ed128080a28dd64`. Pasaron letras, framing, Classic, Headphones y bypass. El workflow EpicenterDSP Global iOS registra la compilación sin firma, los ajustes generados y las pruebas de navegación y actualización. La aceptación acústica corresponde al build firmado en el dispositivo.
