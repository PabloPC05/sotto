# Globo

Teclado de dictado para iPhone, ligero y en local. **Cambias a Globo con el botón 🌐 y ya
está grabando**: hablas y el texto aparece donde está el cursor según lo dices, sin tocar
«Dictar» y sin confirmar nada. ⏸ pausa y el micrófono vuelve a abrirse en el mismo teclado.

Inspirado en el teclado de [hex](https://github.com/anomalyco/hex), pero solo con lo
necesario para dictar rápido:

- El núcleo (corte por silencio, medidor, formato del texto y la lógica del teclado) está
  en Rust, en `core/`.
- La parte de iOS es lo mínimo en Swift: la extensión de teclado en UIKit y una app para
  dar permisos y elegir ajustes.
- La voz se transcribe en el iPhone con el reconocedor de Apple (`SpeechAnalyzer`, iOS 26).
  El audio no sale del teléfono ni se guarda.
- El teclado es solo dictado, con el look del teclado de Apple (keycaps y colores de iOS) y
  la barra de hex: lo que se va entendiendo, las bolitas del nivel y el botón de pausa.
- Sin permiso de micrófono o sin Acceso completo no hay dictado, y lo dice en una línea: el
  botón pasa a «Dictar» para reintentar y 🌐 sigue ahí, así que nunca te quedas atascado.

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

Después, en el iPhone: abre Globo y sigue los pasos (micrófono, idioma, añadir el teclado y
permitir el acceso completo, que es lo que deja al teclado llegar al micrófono).

No hay que compilar a mano para saber si compila: la CI (`.github/workflows/ci.yml`) hace
`cargo fmt`, `clippy`, `cargo test` y la compilación para iPhone del núcleo, y en macOS
construye el xcframework, genera el proyecto con XcodeGen y compila la app y el teclado
para el simulador. Solo se ejecuta cuando cambian `core/`, `ios/`, `scripts/` o el propio
workflow.

Para TestFlight: en el Mac, con la cuenta del equipo iniciada en Xcode, Product › Archive y
Distribute App › TestFlight. Con una clave de App Store Connect de administrador en los
secretos del repo, `.github/workflows/testflight.yml` lo hace sin Mac (se lanza a mano).

Lo que la CI no puede demostrar, porque hace falta un iPhone: el micrófono dentro del
teclado, el cambio con 🌐, que el texto se escriba según se dicta y la memoria de la
extensión.

## Licencia

MIT.
