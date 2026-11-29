# EpicenterDSP Global para iOS

Proyecto experimental de EpicenterDSP para iPhone. La extensión MediaDevice registra una salida que procesa con Epicenter el PCM que iOS le entrega. El proyecto incluye la app Global, su extensión y el reproductor nativo Fusion con música local, Apple Music y letras.

## Descargar y abrir en el Mac

```sh
git clone https://github.com/EySoyIsaaa/epicenterdsp-global-ios.git
cd epicenterdsp-global-ios
brew install xcodegen
bash ABRIR_APP_NATIVA.command --global
```

Usa Xcode con el SDK iPhoneOS 27 o posterior. Selecciona el esquema **EpicenterDSP-Global**, configuración Debug y un iPhone con iOS 27 o posterior. Configura tu equipo de firma en los dos targets Global. La ruta MediaDevice necesita validación física. Los dos núcleos DSP y el formato de transporte se probaron en escritorio.

- [Instalación, firma y protocolo de pruebas](docs/GLOBAL_IOS.md)
- [Estado de desarrollo](GLOBAL_DEVELOPMENT_STATUS.md)
- [Mediciones de las pruebas DSP](docs/integrity/global-dsp-checks.json)
