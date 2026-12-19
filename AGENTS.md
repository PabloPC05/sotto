# AGENTS.md

Sotto (antes Globo): teclado de dictado ligero para iPhone. Al cambiar a él con 🌐 empieza a grabar.
La especificación completa, que manda, está en `docs/SPEC.md`; el contrato entre Rust y
Swift, en `core/include/globo.h`.

## Reglas

- La marca visible es **Sotto**: `CFBundleDisplayName`, `PRODUCT_NAME`, textos de la
  interfaz, icono, README y docs. Todo lo demás (bundle ids, App Group, esquema `globo`,
  targets y esquema de XcodeGen, `GloboCore`, `globo.h`, tipos `Globo*`) sigue llamándose
  Globo a propósito: cambiarlo rompe el App Group, la firma o la ficha de App Store
  Connect. Lo que hay que tocar a mano fuera del repo está en `docs/BRANDING.md`.
- Ligero ante todo: sin dependencias nuevas (ni crates ni paquetes de Swift) salvo que
  `docs/SPEC.md` lo diga. Nada de red ni analítica.
- `core/include/globo.h` es la fuente de verdad. Si hay que cambiar una firma, cambia la
  cabecera, el Rust y el Swift en el mismo commit y explícalo en la PR.
- Textos de la interfaz en español. Identificadores en inglés. Comentarios cortos en
  español, solo cuando digan algo que el código no dice.
- Código de hex (https://github.com/anomalyco/hex, MIT) se puede consultar y adaptar;
  si copias un trozo reconocible, cita el archivo de origen en un comentario.
- Nunca subas un `DEVELOPMENT_TEAM`, certificados ni `ios/Local.xcconfig`.
- Trabaja en una rama y abre una PR contra `main`; no hagas push a `main`.

## Núcleo en Rust (Linux, sin Mac)

En dev-machine (NixOS) no hay Rust instalado; usa rustup desde nix:

```bash
export RUSTUP_HOME=$HOME/.rustup CARGO_HOME=$HOME/.cargo
nix-shell -p rustup gcc --run 'cd core && cargo fmt && cargo clippy -- -D warnings && cargo test'
nix-shell -p rustup gcc --run 'cd core && cargo build --release --target aarch64-apple-ios'
```

Los targets `aarch64-apple-ios` y `aarch64-apple-ios-sim` ya están instalados.

## App de iOS

No se puede compilar Swift para iOS en Linux. La única comprobación es la CI de GitHub
(job `ios`, en macOS): sube tu rama, abre la PR y mira el resultado con
`gh run list --branch <rama>` y `gh run view <id> --log-failed`. Itera hasta que esté
en verde. El micrófono, el 🌐 y el regreso al teclado anterior solo se prueban en un
iPhone real: dilo en la PR en vez de darlo por probado.

En un Mac:

```bash
rustup target add aarch64-apple-ios aarch64-apple-ios-sim
scripts/build-xcframework.sh
cd ios && xcodegen generate && open Globo.xcodeproj
```
