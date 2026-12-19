# Sotto

Teclado de dictado para iPhone, ligero y en local. **Cambias a Sotto con el botón 🌐 y ya
está grabando**: hablas, pulsas ✓, el texto aparece donde estaba el cursor y vuelves solo
a tu teclado de siempre. Sin tocar «Dictar».

Inspirado en el teclado de [hex](https://github.com/anomalyco/hex), pero solo con lo
necesario para dictar rápido:

- El núcleo (corte por silencio, medidor, formato del texto y la lógica del teclado) está
  en Rust, en `core/`.
- La parte de iOS es lo mínimo en Swift: la extensión de teclado en UIKit y una app para
  dar permisos y elegir ajustes.
- La voz se transcribe en el iPhone con el reconocedor de Apple (`SpeechAnalyzer`, iOS 26).
  El audio no sale del teléfono ni se guarda.

Requisitos: iPhone con iOS 26 o posterior.

## Estado

En desarrollo. Ver [`docs/SPEC.md`](docs/SPEC.md).

## Compilar

En un Mac con Xcode 26, [rustup](https://rustup.rs) y [XcodeGen](https://github.com/yonaskolb/XcodeGen):

```bash
rustup target add aarch64-apple-ios aarch64-apple-ios-sim
scripts/build-xcframework.sh
echo 'DEVELOPMENT_TEAM = TU_EQUIPO' > ios/Local.xcconfig
cd ios && xcodegen generate && open Globo.xcodeproj
```

El proyecto se llama `Globo.xcodeproj` y los identificadores internos siguen siendo los de
Globo; lo que se ve (icono, nombre en la app, en Ajustes y en el teclado) es Sotto. Ver
[`docs/BRANDING.md`](docs/BRANDING.md).

Después, en el iPhone: abre Sotto y sigue los pasos (micrófono, idioma, añadir el teclado
y permitir el acceso completo).

No hay que compilar a mano para saber si compila: la CI (`.github/workflows/ci.yml`) hace
`cargo fmt`, `clippy`, `cargo test` y la compilación para iPhone del núcleo, y en macOS
construye el xcframework, genera el proyecto con XcodeGen y compila la app y el teclado
para el simulador. Solo se ejecuta cuando cambian `core/`, `ios/`, `scripts/` o el propio
workflow.

Para TestFlight: en el Mac, con la cuenta del equipo iniciada en Xcode, Product › Archive y
Distribute App › TestFlight. Con una clave de App Store Connect de administrador en los
secretos del repo, `.github/workflows/testflight.yml` lo hace sin Mac (se lanza a mano).

Lo que la CI no puede demostrar, porque hace falta un iPhone: el micrófono dentro del
teclado, el cambio con 🌐, el regreso al teclado anterior y la memoria de la extensión.

## Licencia

MIT.
