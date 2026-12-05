# Build 26: pruebas físicas (las ejecuta el propietario)

- **Dispositivo:** iPhone 15 Pro Max · iOS 27.2.1.
- **Build:** Lab (`scripts/global-device.sh --install-lab`) para mediciones, y Debug o Release para la validación final.
- **Ningún criterio de esta lista está cumplido** hasta que el propietario lo marque.

| # | Prueba | Esperado | Resultado |
|---|---|---|---|
| 1 | Arranque en frío, Tiempo real activado, Apple Music por EpicenterDSP Global con audífonos | Suena procesado y sin eco por los audífonos. `coordinatorPhase=globalActive`. | ☐ |
| 2 | Igual que 1 con Spotify | Igual que 1. | ☐ |
| 3 | Igual que 1 con YouTube Music | Suena; si no, adjuntar el registro de Console.app de la extensión (ver EXPERIMENTS). | ☐ |
| 4 | Reproducir biblioteca → pausar → activar Tiempo real → Apple Music (receta G) | Funciona igual que 1. `handoff` contiene `S:stopIO M:withdrawn D:deactivated+released`. | ☐ |
| 5 | Repetir 4 con las recetas 25, D, E y F | Anotar cuáles funcionan. Base para decidir la receta final. | ☐ |
| 6 | Con Tiempo real activo, pulsar Play en la biblioteca | No suena Local. Alerta “Audio en uso” con botón a Tiempo real. | ☐ |
| 7 | Desactivar Tiempo real | La biblioteca vuelve a Now Playing en pausa. Play reproduce. Nada arranca solo. | ☐ |
| 8 | Sin audífonos, Global seleccionado como salida | Suena por el altavoz (override) o queda en silencio con instrucciones. Nunca hay realimentación. | ☐ |
| 9 | AirPlay como salida física | Silencio con la instrucción de salida segura (gate). | ☐ |
| 10 | Desconectar Bluetooth en plena reproducción Global | Sin estallido por el altavoz. El gate decide y la UI lo explica. | ☐ |
| 11 | Llamada o Siri durante Global | `interrupted`. Al terminar, reanuda o pide reactivar. | ☐ |
| 12 | Mover perillas y EQ durante Global | Cambio inmediato y sin clics. El preamp se aplica. Los mismos valores aparecen después en Local. | ☐ |
| 13 | Epicenter al 0 % (Classic y Headphones) | Idéntico al bypass. | ☐ |
| 14 | Headphones con Volumen 50 vs 12.0 comercial | Mismo nivel percibido que la 12.0. | ☐ |
| 15 | 10 min de Global con recuperación suave encendida y luego apagada | Comparar `underruns`, `receiveGapsOver20ms`, `lateCallbacks` y `clockDriftPPM`, y la percepción de microcortes. | ☐ |
| 16 | Latencia percibida | Casi imperceptible: igual que build 25. | ☐ |
| 17 | Pantalla bloqueada / app en segundo plano 10 min | Global sigue procesando. | ☐ |
| 18 | CarPlay con Tiempo real desactivado | Biblioteca y botón Epicenter. El botón cambia el mismo ajuste que el teléfono. | ☐ |
| 19 | CarPlay con Tiempo real activo | Sin evidencia de soporte; anotar el comportamiento (ver KNOWN_LIMITATIONS). | ☐ |
| 20 | Actualizar desde la 12.0 comercial instalada | Se conservan biblioteca, favoritos, listas, historial, ajustes, compras y modo Headphones. | ☐ |
| 21 | Tutorial | Aparece una sola vez tras actualizar. | ☐ |
| 22 | VoiceOver en Tiempo real | Interruptor, estado y guía legibles. | ☐ |

Al terminar cada prueba, pega el diagnóstico copiado junto al resultado.
