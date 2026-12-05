# Build 26: limitaciones conocidas

1. **Swift y Objective-C sin compilar.** No hay toolchain de Swift en Windows. Todo el código de la app es revisión manual. Puede haber errores de compilación triviales (firmas, aislamiento de actores) que se corrijan en la primera build del Mac.
2. **Ninguna receta de traspaso está probada físicamente.** G es una candidata provisional.
3. **Underrun sobre bloque completo.** Si el bloque anterior al hueco llegó completo, el corte sigue siendo duro: anticiparlo requeriría look-ahead, es decir, más latencia, y no se hizo. Solo la reentrada se suaviza. Ver `link-recovery.json`, caso `aligned480x240`.
4. **Sin ASRC.** La deriva de reloj se mide (`clockDriftPPM`) pero no se corrige. Solo debe añadirse si las mediciones lo justifican.
5. **YouTube Music.** Si solicita sesiones por URL (`startSession(url)`) en lugar de PCM en tiempo real, no puede funcionar con este dispositivo: el propio dispositivo tendría que descargar y reproducir esa URL. El registro de la extensión permite confirmarlo. No se usan APIs privadas.
6. **CarPlay.**
   - No hay evidencia de que la salida MediaDevice “EpicenterDSP Global” esté disponible ni sea segura en CarPlay, así que **no se declara compatible**.
   - Con Tiempo real activo, Play desde CarPlay se rechaza en silencio. El aviso aparece en el teléfono, no en la pantalla del auto.
   - El botón Epicenter de CarPlay ahora modifica el ajuste compartido.
7. **El `like` y Now Playing** de Local se retiran durante Global (paso M). Al desarmar vuelven, pero en pausa.
8. **Pruebas que crean un controlador propio** (AutoEQ determinista) reconfiguran temporalmente los manejadores de `MPRemoteCommandCenter` en el proceso de pruebas. No afecta a la app.
9. **`NativePlaybackController.shared`** se mantiene como intención de transporte (pruebas y fixture del simulador). Llamarlo crea Local.
10. **El control positivo de build 25** usa los mismos identificadores. Instalarlo sustituye a build 26 en el iPhone, y viceversa; los datos se conservan porque el contenedor es el mismo.
11. **iPad.** Se mantiene la familia 1,2. Tiempo real requiere iOS 27; con iOS anteriores solo hay Local (destino mínimo 15.6).
