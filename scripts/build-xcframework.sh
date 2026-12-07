#!/usr/bin/env bash
# Compila el núcleo en Rust para iPhone y simulador y lo empaqueta en
# ios/Frameworks/GloboCore.xcframework, que la app importa como `import GloboCore`.
# Solo en macOS (usa xcodebuild). Necesita: rustup target add aarch64-apple-ios aarch64-apple-ios-sim
set -euo pipefail
cd "$(dirname "$0")/.."

targets=(aarch64-apple-ios aarch64-apple-ios-sim)
for t in "${targets[@]}"; do
  cargo build --manifest-path core/Cargo.toml --release --target "$t"
done

out=ios/Frameworks/GloboCore.xcframework
rm -rf "$out"
mkdir -p ios/Frameworks
xcodebuild -create-xcframework \
  -library core/target/aarch64-apple-ios/release/libglobo_core.a -headers core/include \
  -library core/target/aarch64-apple-ios-sim/release/libglobo_core.a -headers core/include \
  -output "$out"
echo "Listo: $out"
