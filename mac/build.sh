#!/usr/bin/env bash
# Native macOS build, on a Mac with Xcode's command line tools and Homebrew: mac/build.sh [version]
#   brew install cmake pkg-config sdl2 openal-soft cairo freetype fontconfig curl qrencode
# Output: build/release/glassline-macos-<arm64|x86_64>[-version].dmg with Glassline.app, for this Mac's
# processor and this macOS or newer (Homebrew's libraries are built for the macOS they are installed on).
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$PWD
NUMBER=${1:-}
[ -z "$NUMBER" ] || [[ "$NUMBER" =~ ^[0-9A-Za-z._-]+$ ]] || { echo "version: letters, digits, '.', '_', '-': $NUMBER" >&2; exit 1; }
LABEL=${NUMBER:-dev}
SUFFIX=${NUMBER:+-$NUMBER}
NAME=$(sed -n 's/^#define MEDECOMP_PORT_NAME "\(.*\)"$/\1/p' port/include/port/brand.h)
[ -n "$NAME" ] || { echo "no MEDECOMP_PORT_NAME in port/include/port/brand.h" >&2; exit 1; }
FILE=$(echo "$NAME" | tr 'A-Z' 'a-z')
ARCH=$(uname -m)
A=$ROOT/build/mac
B=$A/port-$ARCH
OUT=$ROOT/build/release
APP=$A/$NAME.app
mkdir -p "$A" "$OUT"

command -v brew > /dev/null || { echo "Homebrew is needed: https://brew.sh" >&2; exit 1; }
BREW=$(brew --prefix)
# openal-soft and curl are keg-only: macOS has its own, older ones
export PKG_CONFIG_PATH=$BREW/opt/openal-soft/lib/pkgconfig:$BREW/opt/curl/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}
for lib in sdl2 openal cairo freetype2 fontconfig libcurl; do
	pkg-config --exists $lib || { echo "no $lib: brew install cmake pkg-config sdl2 openal-soft cairo freetype fontconfig curl qrencode" >&2; exit 1; }
done

# OpenGL ES over Metal: ANGLE as MacPorts builds it (Homebrew has none), one archive per macOS and processor
ANGLE=2.1.29420_0
DARWIN=$(uname -r | cut -d. -f1)
case "$DARWIN.$ARCH" in
24.arm64) sum=2c0efa5b3eb04b7a92a28b80a7324feb8eb3aa2facce0e43c7c4766b69180b30 ;;
24.x86_64) sum=65bbbe28c32647b15a3c9c11d905e021ca3b67c5ce40e66c14592857bacb9c86 ;;
25.arm64) sum=e9f0b323d214d1c8d0383c33eed9dc6be954093aac2ff131ab1fec89252ad71a ;;
25.x86_64) sum=77240c468b3d81d7db2b8a49ec78473b085f23e75e61c580a902f9a3450d4532 ;;
*) echo "no ANGLE archive is listed for this macOS (Darwin $DARWIN, $ARCH): add it to mac/build.sh" >&2; exit 1 ;;
esac
archive=angle-$ANGLE.darwin_$DARWIN.$ARCH.tbz2
if [ ! -f "$A/angle/$archive.ok" ]; then
	rm -rf "${A:?}/angle" && mkdir -p "$A/angle"
	curl -sSfL --retry 5 -o "$A/angle/$archive" "https://packages.macports.org/angle/$archive"
	echo "$sum  $A/angle/$archive" | shasum -a 256 -c --quiet -
	tar -C "$A/angle" -xjf "$A/angle/$archive" ./opt/local/lib ./opt/local/include
	touch "$A/angle/$archive.ok"
fi
GL=$A/angle/opt/local

echo "== macOS $ARCH ($LABEL)"
cmake -S port -B "$B" -DMEDECOMP_M32=OFF -DMEDECOMP_GNS_BUNDLE=ON -DMEDECOMP_FFMPEG_BUNDLE=ON "-DMEDECOMP_VERSION=$LABEL" \
	"-DCMAKE_C_FLAGS=-isystem '$GL/include'" "-DCMAKE_CXX_FLAGS=-isystem '$GL/include'" > /dev/null
cmake --build "$B" -j"$(sysctl -n hw.ncpu)"
[ -f "$B/medecomp" ] || { echo "no $B/medecomp: the build did not finish" >&2; exit 1; }

echo "== $NAME.app"
rm -rf "${APP:?}"
R=$APP/Contents/Resources
mkdir -p "$APP/Contents/MacOS" "$R/config" "$R/licenses"
cp "$B/medecomp" "$APP/Contents/MacOS/$NAME"
cp config/string_overrides.tsv config/strings_ru.tsv "$R/config/"
cp -R config/achievements "$R/config/"
cp -R "$B/branding" "$R/"
cp LICENSE "$R/licenses/$NAME-LICENSE.txt"
cp "$B"/lib/*-LICENSE.txt "$R/licenses/"
echo "ANGLE (libEGL, libGLESv2), from MacPorts: https://chromium.googlesource.com/angle/angle/+/main/LICENSE" > "$R/licenses/ANGLE.txt"

icons=$A/$NAME.iconset
rm -rf "${icons:?}" && mkdir -p "$icons"
for size in 16 32 128 256; do
	sips -z $size $size port/branding/app-icon-512.png --out "$icons/icon_${size}x${size}.png" > /dev/null
	sips -z $((size * 2)) $((size * 2)) port/branding/app-icon-512.png --out "$icons/icon_${size}x${size}@2x.png" > /dev/null
done
cp port/branding/app-icon-512.png "$icons/icon_512x512.png"
iconutil -c icns -o "$R/$NAME.icns" "$icons"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>en</string>
	<key>CFBundleExecutable</key>
	<string>$NAME</string>
	<key>CFBundleIconFile</key>
	<string>$NAME</string>
	<key>CFBundleIdentifier</key>
	<string>space.mooncellar.$FILE</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>$NAME</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>$LABEL</string>
	<key>CFBundleVersion</key>
	<string>$LABEL</string>
	<key>LSApplicationCategoryType</key>
	<string>public.app-category.action-games</string>
	<key>LSMinimumSystemVersion</key>
	<string>$(sw_vers -productVersion | cut -d. -f1).0</string>
	<key>NSHighResolutionCapable</key>
	<true/>
	<key>NSLocalNetworkUsageDescription</key>
	<string>Multiplayer races connect to players on the same network.</string>
</dict>
</plist>
PLIST

add=("--add=$GL/lib/libEGL.dylib" "--add=$GL/lib/libGLESv2.dylib" "--add=$B/lib/libGameNetworkingSockets.dylib"
	"--add=$BREW/opt/curl/lib/libcurl.4.dylib")
if [ -f "$BREW/opt/qrencode/lib/libqrencode.4.dylib" ]; then
	add+=("--add=$BREW/opt/qrencode/lib/libqrencode.4.dylib")
else
	echo "no qrencode (brew install qrencode): sign-in will show a link without the QR code" >&2
fi
# sdl2-compat is SDL 2 over SDL 3, which it loads by name from its own folder
sdl=$(pkg-config --variable=libdir sdl2)/libSDL2-2.0.0.dylib
if strings "$sdl" | grep -q 'libSDL3'; then add+=("--add=$BREW/opt/sdl3/lib/libSDL3.dylib=libSDL3.dylib"); fi
python3 -I mac/bundle.py --app "$APP" --program "$NAME" "${add[@]}"

echo "== dmg"
stage=$A/dmg
rm -rf "${stage:?}" && mkdir -p "$stage"
cp -R "$APP" "$stage/"
ln -s /Applications "$stage/Applications"
dmg=$OUT/$FILE-macos-$ARCH$SUFFIX.dmg
hdiutil create -quiet -volname "$NAME" -srcfolder "$stage" -ov -format UDZO "$dmg"
echo "-> $dmg"
