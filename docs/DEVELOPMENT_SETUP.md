# Instalar Fusion DEV en iOS

## Abrir en el Mac

Copia el directorio experimental o descomprime el paquete de fuentes iOS. Instala Xcode con un SDK de iOS actual y un simulador de iOS. El despliegue mínimo configurado es iOS 15.6. Desde la raíz de Fusion ejecuta:

```sh
brew install xcodegen
bash ABRIR_APP_NATIVA.command
```

El asistente genera y abre `ios-native/EpicenterDSP-Fusion-DEV.xcodeproj`. Los frameworks vienen con Xcode. El parser y el DSP se incluyen como fuentes. El esquema SwiftUI se construye sin instalar Node, CocoaPods o paquetes de Android.

## Compilar en simulador

```sh
cd ios-native
xcodegen generate
xcodebuild -project EpicenterDSP-Fusion-DEV.xcodeproj -scheme EpicenterDSP-Fusion-DEV \
  -configuration Debug -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath ../.dev-build/xcode CODE_SIGNING_ALLOWED=NO build
```

## Usar MusicKit con un iPhone

1. En la cuenta de Apple Developer del equipo, abre **Certificates, Identifiers & Profiles → Identifiers → + → App IDs → App**. Registra un identificador explícito con el bundle `com.epicenterdsp.player.fusiondev` y una descripción distinguible.
2. En **Identifiers**, abre ese identificador DEV. En **App Services** marca **MusicKit** y guarda el cambio. Apple documenta el servicio en esta sección. [Configurar MusicKit](https://developer.apple.com/help/account/services/musickit/)
3. En Xcode, selecciona el destino **EpicenterDSP → Signing & Capabilities**. Elige el equipo de desarrollo para Debug y la firma de desarrollo correspondiente al App ID nuevo. Si gestionas perfiles manualmente, crea uno de tipo iOS App Development para ese identificador y ese dispositivo. Mantén los certificados y perfiles comerciales existentes.
4. Selecciona el iPhone, habilita el modo de desarrollador cuando iOS lo solicite y ejecuta **Product → Run**. Comprueba que aparece **EpicenterDSP DEV** con distintivo DEV junto a la app comercial. La coexistencia necesita validación en el dispositivo.
5. En Fusion abre **Música → Apple Music → Conectar Apple Music**. El permiso lo presenta iOS. Prueba una cuenta con suscripción activa y otra sin acceso al catálogo. La biblioteca personal depende también de la biblioteca en la nube.

El DSP local se encuentra disponible directamente en el destino de desarrollo. El código nativo auditado expone sus controles sin verificar compras. El proyecto bloquea compilaciones distintas de Debug. MusicKit usa la gestión automática de tokens del sistema. [Tokens automáticos de Apple](https://developer.apple.com/documentation/musickit/using-automatic-token-generation-for-apple-music-api)
