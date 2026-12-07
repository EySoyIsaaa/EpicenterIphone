# Política de seguridad

## Cómo reportar una vulnerabilidad

No abras un issue público. Escribe en privado al propietario del repositorio desde
**GitHub → Security → Report a vulnerability** (reporte privado), indicando:

- qué componente está afectado (app, extensión Global, enlace local, importación de archivos…),
- los pasos para reproducirlo y la versión/build,
- el impacto que observas.

Se confirma la recepción en un máximo de 7 días y se corrige según la gravedad:
crítica en 7 días, alta en 30 días, el resto en la siguiente versión.

## Versiones con soporte

Solo la última build publicada de **EpicenterDSP 20** recibe correcciones de seguridad.
La app React/Capacitor anterior (etiqueta `legacy-capacitor`) ya no tiene soporte.

## Medidas en vigor

- El enlace de audio Global (`127.0.0.1:47219`) exige un handshake mutuo HMAC-SHA256 con una
  clave aleatoria por instalación guardada en el Keychain compartido por la app y la
  extensión; ninguna otra app puede recibir ni inyectar audio por ese puerto.
- Las builds Release no escriben títulos, rutas ni URLs de la biblioteca en el log del sistema.
- Manifiestos de privacidad (`PrivacyInfo.xcprivacy`) en la app y en la extensión: sin
  rastreo ni recogida de datos.
- CI con escaneo de secretos (gitleaks) y pruebas del DSP y del enlace en cada push y PR.
- Secretos y certificados nunca se versionan (ver `.gitignore`); el Team ID de Xcode Cloud
  llega como variable de entorno del flujo.
