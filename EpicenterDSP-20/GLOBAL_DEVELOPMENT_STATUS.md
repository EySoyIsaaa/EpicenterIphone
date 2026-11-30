# Estado de EpicenterDSP 20.0

La rama de integración es `codex/epicenterdsp-20-unified`. El tag `global-v0.1-working` identifica el prototipo de dos apps en `5bb0fab`. Ese prototipo sigue disponible en el árbol de trabajo `codex/fusion-dev` y en el respaldo Git. El repositorio público conserva su versión anterior.

El usuario reprodujo Apple Music, Spotify, YouTube y YouTube Music con el prototipo en un iPhone 15 Pro Max con iOS 27.2.1. Reportó funcionamiento en segundo plano, ambos núcleos y salida por audífonos y equipos externos. Ese resultado precede a la unificación.

La rama 20.0 incluye un esquema local y otro con la misma app y la extensión empaquetada. Se retiró la integración directa con MusicKit. Ambos grafos usan la misma configuración, el mismo adaptador al DSP, los mismos nodos AVAudioUnit y la protección de salida. La validación de la nueva composición en Xcode e iPhone permanece abierta.

La siguiente comprobación es construir ambos esquemas con Xcode, instalar el unificado sobre el bundle DEV que antes alojaba Global y comprobar la ruta, la reconexión y el audio en el dispositivo. [Instrucciones y criterios de aceptación](docs/EPICENTERDSP_20.md)
