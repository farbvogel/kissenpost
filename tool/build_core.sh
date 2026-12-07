#!/usr/bin/env bash
# Baut den Rust-Kern für die App und legt ihn dorthin, wo Flutter ihn erwartet.
#   tool/build_core.sh android   (braucht das Android-NDK: ANDROID_NDK_HOME, und cargo-ndk)
#   tool/build_core.sh ios       (nur auf dem Mac)
#   tool/build_core.sh host      (für Tests auf dem Entwicklungsrechner)
set -euo pipefail
cd "$(dirname "$0")/../core"
PLUGIN=../app/native/kissenpost_core

case "${1:-}" in
  android)
    command -v cargo-ndk >/dev/null || cargo install cargo-ndk --locked
    rustup target add aarch64-linux-android armv7-linux-androideabi x86_64-linux-android
    # 16-KB-Speicherseiten: Pflicht für neue Android-Geräte
    RUSTFLAGS="-C link-arg=-Wl,-z,max-page-size=16384" \
      cargo ndk -t arm64-v8a -t armeabi-v7a -t x86_64 -P 24 -o "$PLUGIN/android/src/main/jniLibs" build --release --locked --lib
    find "$PLUGIN/android/src/main/jniLibs" -name '*.so' ! -name 'libkissenpost_core.so' -delete
    ls -la "$PLUGIN"/android/src/main/jniLibs/*/
    ;;
  ios)
    rustup target add aarch64-apple-ios aarch64-apple-ios-sim
    IPHONEOS_DEPLOYMENT_TARGET=13.0 cargo build --release --locked --lib --target aarch64-apple-ios
    IPHONEOS_DEPLOYMENT_TARGET=13.0 cargo build --release --locked --lib --target aarch64-apple-ios-sim
    mkdir -p "$PLUGIN/ios/libs/iphoneos" "$PLUGIN/ios/libs/iphonesimulator"
    cp target/aarch64-apple-ios/release/libkissenpost_core.a "$PLUGIN/ios/libs/iphoneos/"
    cp target/aarch64-apple-ios-sim/release/libkissenpost_core.a "$PLUGIN/ios/libs/iphonesimulator/"
    ls -la "$PLUGIN"/ios/libs/*/
    ;;
  host)
    cargo build --locked --lib
    ls -la target/debug/libkissenpost_core.*
    ;;
  *)
    echo "Aufruf: $0 android|ios|host" >&2
    exit 1
    ;;
esac
