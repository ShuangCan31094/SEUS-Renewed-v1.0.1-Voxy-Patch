#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
WROOT="$(cygpath -w "$ROOT" 2>/dev/null || printf '%s' "$ROOT")"
BUILD="$ROOT/build"
CLASS="$ROOT/classes"
rm -rf "$BUILD" "$CLASS"
mkdir -p "$BUILD/META-INF" "$BUILD/add" "$CLASS"
javac --release 8 -encoding UTF-8 -d "$WROOT/classes" "$WROOT/src/voxy/patch/LinePatchMain.java"
cp -r "$CLASS"/. "$BUILD"/
cp "$ROOT/resources/patch.txt" "$ROOT/resources/patch-v11.txt" "$ROOT/resources/order.txt" "$ROOT/resources/meta.txt" "$BUILD"/
cp "$ROOT/resources/add/"* "$BUILD/add/"
cp "$ROOT/resources/META-INF/MANIFEST.MF" "$BUILD/META-INF/MANIFEST.MF"
jar cfm "$WROOT/SEUS-Renewed-v1.0.1-Voxy.jar" "$WROOT/build/META-INF/MANIFEST.MF"   -C "$WROOT/build" voxy -C "$WROOT/build" patch.txt -C "$WROOT/build" patch-v11.txt -C "$WROOT/build" order.txt   -C "$WROOT/build" meta.txt -C "$WROOT/build" add
echo "built: $ROOT/SEUS-Renewed-v1.0.1-Voxy.jar"
