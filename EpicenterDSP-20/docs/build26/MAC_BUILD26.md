# Build 26 · compilar e instalar en el Mac

Pensado para el Mac Intel con Overtime (SDK iOS 27.2, Swift 6.4.2) y el iPhone 15 Pro Max.

## Opción rápida: doble clic

1. Clona el repo en el Escritorio, en la rama de la build 26 (una sola vez):
   ```bash
   cd ~/Desktop
   git clone -b claude/build-26-global-first https://github.com/EySoyIsaaa/EpicenterIphone.git EpicenterIphone-build26
   ```
   Si ya tienes un clon de EpicenterIphone en el Escritorio sin cambios pendientes, en su lugar basta con:
   ```bash
   git fetch origin
   git checkout claude/build-26-global-first
   ```
2. *(Histórico)* El instalador de doble clic `INSTALAR_BUILD26.command` se retiró en la limpieza de seguridad del 7 de diciembre de 2026: actualizaba la rama desde GitHub y la instalaba sin revisión. Sigue disponible en la etiqueta `legacy-capacitor`. Usa `bash ABRIR_APP_NATIVA.command --global` o los comandos de la sección siguiente.
3. Lo que hacía el instalador:
   - comprueba Xcode/Overtime, Swift y python3;
   - instala XcodeGen si falta. Usa Homebrew, y si Homebrew tampoco está te pregunta antes de instalarlo;
   - actualiza la rama desde GitHub. Solo avanza (`--ff-only`) y no toca cambios locales;
   - te pide el **Team ID** una sola vez. Intenta detectarlo desde Xcode y lo guarda en `~/.epicenterdsp/team`;
   - te deja elegir qué hacer:

| Opción | Qué hace |
|---|---|
| 1 (recomendada) | Verificar todo y, si pasa, instalar la build Lab en el iPhone |
| 2 | Solo verificar (pruebas C++, pruebas en simulador, compilación Debug y Lab sin firmar) |
| 3 | Instalar Debug directamente |
| 4 | Instalar Release directamente |

Si algo falla, se abre la carpeta de registros (`EpicenterDSP-20/.dev-build/build26-mac-<fecha>/`). Envía `summary.txt` y los `.log` marcados FALLO.

**La primera vez es probable que falle la compilación Swift:** este código no se ha compilado nunca. Con esos registros lo corrijo.

Si la app comercial está en `~/Desktop/IOS APP EPICENTER`, el instalador compara además el núcleo DSP bit a bit con ella.

## Opción manual (Terminal)

```bash
cd ~/Desktop/EpicenterIphone-build26/EpicenterDSP-20
bash scripts/build26-mac.sh                                    # verificar
EPICENTER_TEAM=<Team ID> bash scripts/build26-mac.sh --install-lab
bash scripts/build26-mac.sh --only-build                       # repetir solo las compilaciones
```

Variables útiles:

- `EPICENTER_SIMULATOR=<UDID>`: elegir el simulador.
- `EPICENTER_TOOLCHAIN=<id>`: forzar la toolchain de Overtime.
- `EPICENTER_ORIGINAL=<ruta>`: ubicación de la app comercial, para la comparación del núcleo DSP.

## Sin GitHub: bundle de git

Si no quieres usar GitHub, copia `build26.bundle` al Mac y clona desde él:

```bash
git clone -b claude/build-26-global-first ~/Downloads/build26.bundle ~/Desktop/EpicenterIphone-build26
```

## Después de instalar

- Sigue `BUILD26_PHYSICAL_TESTS.md`, empezando por las pruebas 1 y 4.
- En cada prueba, pega el diagnóstico de Tiempo real › Diagnóstico de audio › **Copiar diagnóstico**.
- Para los registros de YouTube Music: Console.app → selecciona el iPhone → **Iniciar transmisión** → filtra `subsystem:com.epicenterdsp.player.fusiondev.global`. Detalle en `BUILD26_EXPERIMENTS.md`.
