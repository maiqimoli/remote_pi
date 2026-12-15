#!/usr/bin/env bash
set -euo pipefail

# Build the Remote Pi APK.
# Default: host Flutter SDK (3.50.2+). Set USE_DOCKER=1 for the old container path.
# The cirruslabs/flutter:stable image is stuck at 3.44.0 and rewrites pubspec.lock.

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MAIN_ROOT="$(git -C "$ROOT" worktree list --porcelain 2>/dev/null | awk '/^worktree / { sub(/^worktree /, ""); print; exit }')"
MAIN_ROOT="${MAIN_ROOT:-$ROOT}"
MODE="${1:-debug}"
IMAGE="${FLUTTER_DOCKER_IMAGE:-ghcr.io/cirruslabs/flutter:stable}"
USE_DOCKER="${USE_DOCKER:-0}"
FLUTTER_BIN="${FLUTTER_BIN:-/home/moli/flutter/bin/flutter}"
ANDROID_USER_HOME="${ANDROID_USER_HOME:-/home/moli/.config/.android}"
PUB_HOSTED_URL="${PUB_HOSTED_URL:-https://pub.flutter-io.cn}"
GRADLE_USER_HOME="${GRADLE_USER_HOME:-$HOME/.gradle}"
# Optional extra args for harness builds: target entrypoint + one --dart-define.
BUILD_TARGET="${BUILD_TARGET:-}"
BUILD_DART_DEFINE="${BUILD_DART_DEFINE:-}"

case "$MODE" in
  debug|release|profile) ;;
  *)
    echo "usage: $0 [debug|release|profile]" >&2
    exit 2
    ;;
esac

if [[ "$USE_DOCKER" == "1" ]]; then
  CACHE_DIR="$MAIN_ROOT/dockercache"
  PUB_CACHE="$CACHE_DIR/pub"
  GRADLE_CACHE="$CACHE_DIR/gradle"
  ANDROID_CACHE="$CACHE_DIR/android-sdk"
  ANDROID_PLATFORMS="$ANDROID_CACHE/platforms"
  ANDROID_BUILD_TOOLS="$ANDROID_CACHE/build-tools"
  ANDROID_NDK="$ANDROID_CACHE/ndk"
  ANDROID_CMAKE="$ANDROID_CACHE/cmake"
  ANDROID_LICENSES="$ANDROID_CACHE/licenses"
  mkdir -p "$PUB_CACHE" "$GRADLE_CACHE" "$ANDROID_PLATFORMS" "$ANDROID_BUILD_TOOLS" "$ANDROID_NDK" "$ANDROID_CMAKE" "$ANDROID_LICENSES"
  tty_args=()
  if [[ -t 0 && -t 1 ]]; then
    tty_args=(-it)
  fi
  docker run --rm --network host -e https_proxy=http://127.0.0.1:7890 -e http_proxy=http://127.0.0.1:7890 -e all_proxy=socks5://127.0.0.1:7890 "${tty_args[@]}" \
    -v "$ROOT":/work \
    -v /home/moli/.config/.android:/root/.android \
    -v "$PUB_CACHE":/root/.pub-cache \
    -v "$GRADLE_CACHE":/root/.gradle \
    -v "$ANDROID_PLATFORMS":/opt/android-sdk-linux/platforms \
    -v "$ANDROID_BUILD_TOOLS":/opt/android-sdk-linux/build-tools \
    -v "$ANDROID_NDK":/opt/android-sdk-linux/ndk \
    -v "$ANDROID_CMAKE":/opt/android-sdk-linux/cmake \
    -v "$ANDROID_LICENSES":/opt/android-sdk-linux/licenses \
    -w /work/app \
    "$IMAGE" \
    bash -lc "yes | flutter doctor --android-licenses >/dev/null && flutter pub get && flutter build apk --$MODE"
  exit 0
fi

export PUB_HOSTED_URL
export ANDROID_USER_HOME
export GRADLE_USER_HOME

# Cap the Gradle daemon on small hosts; app/android/gradle.properties still asks -Xmx8G
# and the OOM killer takes the build down (~4.5G RSS on a 10G box).
GRADLE_PROPS="$GRADLE_USER_HOME/gradle.properties"
mkdir -p "$GRADLE_USER_HOME"
if ! grep -q '^org.gradle.jvmargs=' "$GRADLE_PROPS" 2>/dev/null; then
  cat > "$GRADLE_PROPS" <<'PROPS'
org.gradle.jvmargs=-Xmx2560m -XX:MaxMetaspaceSize=1g -XX:ReservedCodeCacheSize=256m
org.gradle.workers.max=2
kotlin.daemon.jvmargs=-Xmx1g
PROPS
fi
if [[ -d /usr/lib/jvm/java-21-openjdk-amd64 ]]; then
  export JAVA_HOME=/usr/lib/jvm/java-21-openjdk-amd64
  export PATH="$JAVA_HOME/bin:$PATH"
fi
echo "== host build: $("$FLUTTER_BIN" --version 2>/dev/null | head -1) =="
cd "$ROOT/app"
"$FLUTTER_BIN" pub get
# 10G host: Gradle daemon memory is capped in ~/.gradle/gradle.properties
# (project android/gradle.properties still asks -Xmx8G and gets OOM-killed).
"$FLUTTER_BIN" build apk --"$MODE" ${BUILD_TARGET:+--target="$BUILD_TARGET"} \
  ${BUILD_DART_DEFINE:+--dart-define="$BUILD_DART_DEFINE"}