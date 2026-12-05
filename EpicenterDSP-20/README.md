# EpicenterDSP 20.0

Reproductor nativo de iOS con Epicenter Classic, Headphones, ecualizador de 31 bandas, Preamp y efectos. La edición con MediaDevice incorpora **Tiempo real** dentro de la misma app y aloja la extensión de ruta.

```sh
brew install xcodegen
bash ABRIR_APP_NATIVA.command --global
```

Para ejecutar la edición local en simulador o en un iPhone sin la extensión, usa `bash ABRIR_APP_NATIVA.command`. La edición unificada requiere Xcode con SDK de iPhoneOS 27 y un iPhone con iOS 27 para comprobar la ruta Global. El destino de la app conserva iOS 15.6.

- [Build 26, arquitectura Global First: cambios, pruebas y handoff](docs/build26/HANDOFF_TO_CODEX_REVIEW.md)
- [Build 25, aislamiento de Global y pruebas en iPhone](docs/BUILD25.md)
- [Build 24, actualización desde producción y diagnóstico de la salida](docs/BUILD24.md)
- [Implementación, firma y pruebas de la 20.0](docs/EPICENTERDSP_20.md)
- [Resultados de las pruebas](docs/integrity/20-portable-dsp.json)
- [Estado del respaldo funcional](GLOBAL_DEVELOPMENT_STATUS.md)
