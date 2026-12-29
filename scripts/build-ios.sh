#!/usr/bin/env bash
# Build AcroBato and the AcroBato Test app for iPhone. Needs a Mac with Xcode 26 (not 27: SDL2 can't
# start on that SDK), cmake, ninja, python3. Run by .github/workflows/ios.yml.
# Usage: build-ios.sh simulator|device <probe|acrobato>      -> out/ios/<...>.app or .ipa
set -euo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"
IOS="$HERE/packaging/ios"
TARGET="$1"; WHAT="$2"
W="${ACROBATO_WORK:-$HERE/build/ios}"; OUT="$HERE/out/ios"
mkdir -p "$W" "$OUT"
VERSION="$(cat "$HERE/packaging/branding/VERSION")"

if [ "$TARGET" = device ]; then SDK=iphoneos TRIPLET=acrobato-arm64-ios PLATFORM=iPhoneOS
else SDK=iphonesimulator TRIPLET=acrobato-arm64-ios-simulator PLATFORM=iPhoneSimulator; fi

checkout() { # <dir> <repo> <commit>
  [ "$(git -C "$1" rev-parse HEAD 2>/dev/null || true)" = "$3" ] && return
  rm -rf "$1"; git init -q "$1"
  git -C "$1" fetch -q --depth 1 "$2" "$3"; git -C "$1" checkout -q FETCH_HEAD
}

# ---- libraries
VCPKG="$W/vcpkg"
checkout "$VCPKG" https://github.com/microsoft/vcpkg.git d7d5eee2611cd25a114e65ac4d148738f206be81
[ -x "$VCPKG/vcpkg" ] || "$VCPKG/bootstrap-vcpkg.sh" -disableMetrics
"$VCPKG/vcpkg" install --triplet "$TRIPLET" --overlay-triplets="$IOS/triplets" --clean-after-build \
  sdl2 'freetype[core]' curl rapidjson

CMAKE=(-G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_SYSTEM_NAME=iOS "-DCMAKE_OSX_SYSROOT=$SDK"
  -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0 -DCMAKE_CXX_STANDARD=17 -DCMAKE_MACOSX_BUNDLE=OFF
  -DCMAKE_POLICY_VERSION_MINIMUM=3.5 "-DCMAKE_TOOLCHAIN_FILE=$VCPKG/scripts/buildsystems/vcpkg.cmake"
  "-DVCPKG_TARGET_TRIPLET=$TRIPLET" "-DVCPKG_OVERLAY_TRIPLETS=$IOS/triplets"
  # else the Mac's own libraries can slip in
  -DCMAKE_DISABLE_FIND_PACKAGE_PkgConfig=ON)

# ---- the program
APP="$W/$TARGET/$WHAT.app"; rm -rf "$APP"; mkdir -p "$APP"
B="$W/$TARGET/$WHAT"
if [ "$WHAT" = probe ]; then
  NAME="AcroBato Test" EXE=AcroBatoTest ID=io.github.kevobato.acrobato.test SCHEME=acrobatotest
  cmake -S "$IOS/probe" -B "$B" "${CMAKE[@]}"
  cmake --build "$B" -- -k 0
  cp "$B/$EXE" "$APP/$EXE"
else
  NAME="AcroBato" EXE=AcroBato ID=io.github.kevobato.acrobato SCHEME=acrobato
  ES="$W/$TARGET/es"
  if [ ! -d "$ES" ]; then
    checkout "$ES.new" https://github.com/batocera-linux/batocera-emulationstation.git b722aa988afb2c661e0eaaa7e6971707395ba9fc
    git -C "$ES.new" submodule update -q --init --recursive --depth 1
    for p in "$HERE"/patches/emulationstation/*.patch; do git -C "$ES.new" apply "$p"; done
    for s in branding fixes ios; do python3 "$HERE/scripts/apply-es-$s.py" "$ES.new"; done
    mv "$ES.new" "$ES"
  fi
  cmake -S "$ES" -B "$B" "${CMAKE[@]}" "-DACROBATO_IOS=$IOS" -DGLES3=ON -DBATOCERA=ON -DCEC=OFF -DDISABLE_KODI=ON
  cmake --build "$B" -- -k 0
  cp "$ES/emulationstation" "$APP/$EXE"

  # ---- menus' files: same layout as the Linux app's usr/share
  THEME="$W/theme"
  checkout "$THEME" https://github.com/PixelNostalgia/Carbon-PixN.git a68c196c1cec3b47e6aee572a9d79f65889e4e5f
  E="$APP/share/emulationstation"; T="$E/themes/es-theme-carbon"
  mkdir -p "$T" "$E/resources"
  cp -R "$ES/resources/." "$E/resources/"
  # languages; and an empty list of emulator settings, else menus offer all of them (they'd do nothing)
  mkdir -p "$E/resources/locale"; cp -R "$ES/locale/lang" "$E/resources/locale/"
  echo '<features/>' > "$E/es_features.cfg"
  mkdir -p "$APP/share/batocera"; echo "$VERSION" > "$APP/share/batocera/batocera.version"
  (cd "$THEME" && tar cf - --exclude .git .) | tar xf - -C "$T"
  # same clean-up as build-appdir.sh: no third-party logos, AcroBato's own files on top
  rm -f "$T"/art/logos/{pixn,pixn-bato,pixn-rb,batocera-pixn,pixel}.* "$T"/art/logos/arcadepc* \
    "$T"/art/background/pixn*.jpg "$T"/art/consoles/pixn.png
  cp -R "$HERE/packaging/theme/es-theme-carbon/." "$T/"
  # "= 32" doesn't compile on OpenGL ES: menus had no blurred background
  sed -i.bak 's/float Size = 32;/float Size = 32.0;/' "$T/subsets/gaussianblur.glsl" && rm "$T/subsets/gaussianblur.glsl.bak"
  cp "$IOS/es_systems.cfg" "$E/es_systems.cfg"
  python3 "$HERE/scripts/prune-theme.py" "$T" "$E/es_systems.cfg"
  python3 - "$E/es_systems.cfg" "$APP/share/systems.txt" <<'PY'
import sys, xml.etree.ElementTree as ET
names = [s.findtext('path').rstrip('/').split('/')[-1] for s in ET.parse(sys.argv[1]).getroot()]
open(sys.argv[2], 'w').write('\n'.join(sorted(set(names))) + '\n')
PY
  curl -fsSL --retry 5 https://raw.githubusercontent.com/certifi/python-certifi/2026.11.20/certifi/cacert.pem -o "$APP/share/cacert.pem"
  echo "bb92c6ac31c92f4f553bffd6bf093db02c858c23e111b0b4df9bafa3fdbe00d1  $APP/share/cacert.pem" | shasum -a 256 -c -
  # logo and splash (as stage-branding.sh does on Linux)
  cp "$HERE/packaging/branding/logo.svg" "$E/resources/splash.svg"
  cp "$HERE/packaging/branding/logo.svg" "$E/resources/splash_batocera.svg"
  cp "$HERE/packaging/branding/splash-1080.png" "$E/resources/logo.png"
  cp "$HERE/packaging/branding/logo.svg" "$T/art/splash_batocera.svg"
fi

# ---- the app
mkdir -p "$APP/share"
cp "$HERE/packaging/store/emulators-ios.json" "$APP/share/emulators-ios.json"
sed -e "s|@NAME@|$NAME|g; s|@EXE@|$EXE|g; s|@ID@|$ID|g; s|@SCHEME@|$SCHEME|g; s|@VERSION@|$VERSION|g" \
    -e "s|@BUILD@|${GITHUB_RUN_NUMBER:-1}|g; s|@PLATFORM@|$PLATFORM|g; s|@SDKVERSION@|$(xcrun --sdk $SDK --show-sdk-version)|g; s|@SDK@|$SDK|g" \
    "$IOS/Info.plist" > "$APP/Info.plist"
plutil -lint "$APP/Info.plist"
for s in 2 3; do sips -z $((60*s)) $((60*s)) "$HERE/packaging/branding/icon.png" --out "$APP/AppIcon60x60@${s}x.png" >/dev/null; done
strip -x "$APP/$EXE" 2>/dev/null || true
codesign -s - --force "$APP" # placeholder; SideStore/LiveContainer sign it for the phone
if [ "$TARGET" = device ]; then
  rm -rf "$W/Payload"; mkdir -p "$W/Payload"; cp -R "$APP" "$W/Payload/$EXE.app"
  rm -f "$OUT/$EXE.ipa"; (cd "$W" && zip -qry "$OUT/$EXE.ipa" Payload); ls -la "$OUT/$EXE.ipa"
else
  rm -rf "$OUT/$EXE.app"; cp -R "$APP" "$OUT/$EXE.app"
fi
du -sh "$APP"
