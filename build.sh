#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
INPUT_ZIP="${1:-}"
OUT_APK="${2:-$SCRIPT_DIR/out/app.apk}"

SDK_ROOT="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-/usr/local/lib/android/sdk}}"
BT_VER="$(find "$SDK_ROOT/build-tools" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | grep -E '^[0-9]+\.[0-9]+\.[0-9]+$' | awk -F. '$1 <= 35' | sort -V | tail -n 1 || true)"
if [ -z "$BT_VER" ]; then
  BT_VER="$(find "$SDK_ROOT/build-tools" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | grep -E '^[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | tail -n 1 || true)"
fi
BUILD_TOOLS="$SDK_ROOT/build-tools/$BT_VER"

COMPILE_SDK="$(find "$SDK_ROOT/platforms" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | sed -n 's/^android-\([0-9][0-9]*\)$/\1/p' | awk '$1 <= 35' | sort -n | tail -n 1 || true)"
if [ -z "$COMPILE_SDK" ]; then
  COMPILE_SDK="$(find "$SDK_ROOT/platforms" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | sed -n 's/^android-\([0-9][0-9]*\)$/\1/p' | sort -n | tail -n 1 || true)"
fi
PLATFORM_DIR="$SDK_ROOT/platforms/android-$COMPILE_SDK"
ANDROID_JAR="$PLATFORM_DIR/android.jar"
TARGET_SDK="$COMPILE_SDK"
if [ "$TARGET_SDK" -gt 35 ]; then TARGET_SDK=35; fi

echo "Available build-tools:"
ls -1 "$SDK_ROOT/build-tools"
echo "Available platforms:"
ls -1 "$SDK_ROOT/platforms"
echo "Selected build-tools=$BT_VER compileSdk=$COMPILE_SDK targetSdk=$TARGET_SDK"

[[ -n "$BT_VER" ]]
[[ "$COMPILE_SDK" =~ ^[0-9]+$ ]]
[[ "$TARGET_SDK" =~ ^[0-9]+$ ]]
test -f "$ANDROID_JAR"
test -x "$BUILD_TOOLS/aapt2"
test -x "$BUILD_TOOLS/d8"
test -x "$BUILD_TOOLS/zipalign"
test -x "$BUILD_TOOLS/apksigner"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

mkdir -p "$WORK/assets" "$WORK/res/values" "$WORK/res/mipmap-xxxhdpi" "$WORK/gen" "$WORK/classes" "$WORK/dex" "$(dirname "$OUT_APK")"

python3 - "$INPUT_ZIP" "$SCRIPT_DIR/icon.png" "$WORK" <<'PY'
import json
import os
import re
import shutil
import sys
import zipfile
from xml.sax.saxutils import escape

input_zip, default_icon, work = sys.argv[1], sys.argv[2], sys.argv[3]
assets_dir = os.path.join(work, "assets")
allowed = {"meta.json", "game.html", "game.wasm", "icon.png"}
max_entry_bytes = 64 * 1024 * 1024
meta = {}

if input_zip:
    with zipfile.ZipFile(input_zip, "r") as zf:
        for info in zf.infolist():
            name = info.filename.replace("\\", "/")
            if name not in allowed:
                continue
            if info.file_size > max_entry_bytes:
                raise SystemExit(f"Entry too large: {name}")
            data = zf.read(info)
            if name == "meta.json":
                meta = json.loads(data.decode("utf-8"))
            else:
                with open(os.path.join(assets_dir, name), "wb") as f:
                    f.write(data)
else:
    meta = {
        "title": "Sample Game",
        "packageId": "com.sampleengine.sample",
        "versionCode": 1,
        "versionName": "1.0.0",
        "width": 800,
        "height": 600,
        "fullscreen": False,
        "bg": "111827",
        "orientation": "sensorLandscape",
    }
    sample_html = (
        "<!DOCTYPE html><html lang='en'><head><meta charset='UTF-8'>"
        "<meta name='viewport' content='width=device-width,initial-scale=1,user-scalable=no'>"
        "<style>html,body{margin:0;height:100%;display:grid;place-items:center;"
        "background:#111827;color:#f9fafb;font-family:sans-serif}</style></head>"
        "<body><h1>Sample Engine APK OK</h1></body></html>"
    )
    with open(os.path.join(assets_dir, "game.html"), "w", encoding="utf-8") as f:
        f.write(sample_html)

if not os.path.isfile(os.path.join(assets_dir, "game.html")):
    raise SystemExit("Missing game.html in input bundle")

raw_title = str(meta.get("title") or "Sample Game")
title = "".join(ch for ch in raw_title if ch >= " ").strip()[:64] or "Sample Game"
pkg = str(meta.get("packageId") or "com.sampleengine.game").strip().lower()
if not re.fullmatch(r"[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)+", pkg):
    pkg = "com.sampleengine.game"

try:
    version_code = max(1, min(2100000000, int(meta.get("versionCode", 1))))
except (TypeError, ValueError):
    version_code = 1

version_name = str(meta.get("versionName") or "1.0.0").strip()
if not re.fullmatch(r"[A-Za-z0-9._-]{1,32}", version_name):
    version_name = "1.0.0"

bg = str(meta.get("bg") or "000000").strip().lstrip("#")
if not re.fullmatch(r"[0-9a-fA-F]{6}", bg):
    bg = "000000"

fullscreen = bool(meta.get("fullscreen", False))
width = int(meta.get("width", 800) or 800)
height = int(meta.get("height", 600) or 600)
orientation = str(meta.get("orientation") or ("sensorLandscape" if width >= height else "sensorPortrait"))
if orientation not in {"unspecified", "portrait", "landscape", "sensorPortrait", "sensorLandscape"}:
    orientation = "sensorLandscape" if width >= height else "sensorPortrait"

# FNV-1a host keeps each game's localStorage/IndexedDB isolated inside its WebView origin.
h = 0x811C9DC5
for b in pkg.encode("utf-8"):
    h = ((h ^ b) * 0x01000193) & 0xFFFFFFFF
host = f"g{h:08x}.local"

icon_src = os.path.join(assets_dir, "icon.png")
icon_dst = os.path.join(work, "res", "mipmap-xxxhdpi", "ic_launcher.png")
use_custom_icon = False
if os.path.isfile(icon_src):
    with open(icon_src, "rb") as f:
        use_custom_icon = f.read(8) == b"\x89PNG\r\n\x1a\n"
shutil.copyfile(icon_src if use_custom_icon else default_icon, icon_dst)

xml_title = escape(title, {"'": "\\'", '"': '\\"'})
if xml_title.startswith(("@", "?")):
    xml_title = "\\" + xml_title
with open(os.path.join(work, "res", "values", "strings.xml"), "w", encoding="utf-8") as f:
    f.write(f'<?xml version="1.0" encoding="utf-8"?>\n<resources>\n    <string name="app_name">{xml_title}</string>\n</resources>\n')

manifest = f'''<?xml version="1.0" encoding="utf-8"?>
<manifest xmlns:android="http://schemas.android.com/apk/res/android"
    package="{pkg}"
    android:versionCode="{version_code}"
    android:versionName="{version_name}">
    <uses-permission android:name="android.permission.INTERNET" />
    <application
        android:allowBackup="true"
        android:hardwareAccelerated="true"
        android:icon="@mipmap/ic_launcher"
        android:label="@string/app_name"
        android:theme="@android:style/Theme.NoTitleBar">
        <activity
            android:name=".MainActivity"
            android:configChanges="orientation|screenSize|keyboardHidden|screenLayout|smallestScreenSize"
            android:exported="true"
            android:screenOrientation="{orientation}">
            <intent-filter>
                <action android:name="android.intent.action.MAIN" />
                <category android:name="android.intent.category.LAUNCHER" />
            </intent-filter>
        </activity>
    </application>
</manifest>
'''
with open(os.path.join(work, "AndroidManifest.xml"), "w", encoding="utf-8") as f:
    f.write(manifest)

pkg_dir = os.path.join(work, "src", *pkg.split("."))
os.makedirs(pkg_dir, exist_ok=True)
with open(os.path.join(pkg_dir, "Config.java"), "w", encoding="utf-8") as f:
    f.write(
        f"package {pkg};\n\n"
        f"final class Config {{\n"
        f'    static final String HOST = "{host}";\n'
        f"    static final int BG_COLOR = 0xFF{bg.upper()};\n"
        f"    static final boolean FULLSCREEN = {'true' if fullscreen else 'false'};\n"
        f"}}\n"
    )

with open(os.path.join(work, "meta.env"), "w", encoding="utf-8") as f:
    f.write(f"VERSION_CODE={version_code}\nVERSION_NAME={version_name}\nPKG_DIR={pkg.replace('.', '/')}\n")
PY

# shellcheck disable=SC1091
source "$WORK/meta.env"

mkdir -p "$WORK/src/$PKG_DIR"
PKG_NAME="${PKG_DIR//\//.}"
sed "s/__PACKAGE__/$PKG_NAME/g" "$SCRIPT_DIR/template/MainActivity.java" > "$WORK/src/$PKG_DIR/MainActivity.java"

"$BUILD_TOOLS/aapt2" compile --dir "$WORK/res" -o "$WORK/res.zip"
"$BUILD_TOOLS/aapt2" link \
  --manifest "$WORK/AndroidManifest.xml" \
  -I "$ANDROID_JAR" \
  --java "$WORK/gen" \
  -A "$WORK/assets" \
  -0 wasm \
  --min-sdk-version 24 \
  --target-sdk-version "$TARGET_SDK" \
  --version-code "$VERSION_CODE" \
  --version-name "$VERSION_NAME" \
  -o "$WORK/unsigned.apk" \
  "$WORK/res.zip"

mapfile -t JAVA_FILES < <(find "$WORK/src" "$WORK/gen" -name '*.java')
javac -source 8 -target 8 -encoding UTF-8 -cp "$ANDROID_JAR" -d "$WORK/classes" "${JAVA_FILES[@]}"

mapfile -t CLASS_FILES < <(find "$WORK/classes" -name '*.class')
"$BUILD_TOOLS/d8" --lib "$ANDROID_JAR" --min-api 24 --output "$WORK/dex" "${CLASS_FILES[@]}"

python3 - "$WORK/unsigned.apk" "$WORK/dex/classes.dex" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "a", compression=zipfile.ZIP_DEFLATED) as zf:
    zf.write(sys.argv[2], "classes.dex")
PY

"$BUILD_TOOLS/zipalign" -f -p 4 "$WORK/unsigned.apk" "$WORK/aligned.apk"

if [ -n "${ANDROID_KEYSTORE_B64:-}" ]; then
  printf '%s' "$ANDROID_KEYSTORE_B64" | base64 -d > "$WORK/release.jks"
  export ANDROID_KEY_PASSWORD="${ANDROID_KEY_PASSWORD:-$ANDROID_KEYSTORE_PASSWORD}"
  "$BUILD_TOOLS/apksigner" sign \
    --ks "$WORK/release.jks" \
    --ks-pass env:ANDROID_KEYSTORE_PASSWORD \
    --ks-key-alias "$ANDROID_KEY_ALIAS" \
    --key-pass env:ANDROID_KEY_PASSWORD \
    --v1-signing-enabled true \
    --v2-signing-enabled true \
    --v3-signing-enabled true \
    --out "$OUT_APK" \
    "$WORK/aligned.apk"
else
  keytool -genkeypair -keystore "$WORK/debug.jks" -storetype PKCS12 \
    -storepass android -keypass android -alias androiddebugkey \
    -keyalg RSA -keysize 2048 -validity 10000 \
    -dname "CN=Sample Engine,O=Sample Engine,C=US" >/dev/null 2>&1
  "$BUILD_TOOLS/apksigner" sign \
    --ks "$WORK/debug.jks" \
    --ks-pass pass:android \
    --ks-key-alias androiddebugkey \
    --key-pass pass:android \
    --v1-signing-enabled true \
    --v2-signing-enabled true \
    --v3-signing-enabled true \
    --out "$OUT_APK" \
    "$WORK/aligned.apk"
fi

"$BUILD_TOOLS/apksigner" verify --verbose "$OUT_APK"
BADGING="$("$BUILD_TOOLS/aapt2" dump badging "$OUT_APK")"
echo "$BADGING" | head -n 15
echo "$BADGING" | grep -q "targetSdkVersion:'$TARGET_SDK'"
"$BUILD_TOOLS/zipalign" -c -v 4 "$OUT_APK"
ls -lh "$OUT_APK"
