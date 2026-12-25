#!/usr/bin/env bash
# iOS build, on a Mac with Xcode: ios/build.sh [version] [device-arm64|simulator-arm64|simulator-x86_64]
#   brew install cmake pkg-config meson ninja gperf
# device-arm64 (the default): build/release/glassline-ios[-version].ipa. The .ipa is not signed: iOS installs
# it only after it is signed with your own Apple ID (Xcode, AltStore, Sideloadly and the like do that).
# A simulator target stops at the app: build/ios-<target>/medecomp.app, for `xcrun simctl install`.
# The libraries' folder must have no spaces: set MEDECOMP_IOS_DIR if the checkout's path has them.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$PWD
NUMBER=
if [[ "${1:-}" =~ ^[0-9] ]]; then
	NUMBER=$1
	shift
fi
TARGET=${1:-device-arm64}
case "$TARGET" in
device-arm64) SDK=iphoneos ;;
simulator-arm64 | simulator-x86_64) SDK=iphonesimulator ;;
*) echo "ios/build.sh [version] [device-arm64|simulator-arm64|simulator-x86_64]" >&2; exit 1 ;;
esac
LABEL=${NUMBER:-dev}
SUFFIX=${NUMBER:+-$NUMBER}
NAME=$(sed -n 's/^#define MEDECOMP_PORT_NAME "\(.*\)"$/\1/p' port/include/port/brand.h)
[ -n "$NAME" ] || { echo "no MEDECOMP_PORT_NAME in port/include/port/brand.h" >&2; exit 1; }
FILE=$(echo "$NAME" | tr 'A-Z' 'a-z')
A=${MEDECOMP_IOS_DIR:-$ROOT/build/ios}
MIN=${MEDECOMP_IOS_MIN:-15.0}
P=$A/sysroot/$TARGET
B=$ROOT/build/ios-$TARGET
OUT=$ROOT/build/release

ios/deps.sh "$TARGET"

echo "== iOS $TARGET ($LABEL)"
export PKG_CONFIG_LIBDIR=$P/lib/pkgconfig:$P/share/pkgconfig
unset PKG_CONFIG_PATH
cmake -S port -B "$B" -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=$SDK "-DCMAKE_OSX_ARCHITECTURES=${TARGET#*-}" \
	"-DCMAKE_OSX_DEPLOYMENT_TARGET=$MIN" "-DCMAKE_FIND_ROOT_PATH=$P" "-DCMAKE_CXX_FLAGS=-isystem $P/include" \
	-DMEDECOMP_M32=OFF -DMEDECOMP_GNS_BUNDLE=ON -DMEDECOMP_FFMPEG_BUNDLE=OFF "-DMEDECOMP_VERSION=$LABEL" > /dev/null
cmake --build "$B" -j"$(sysctl -n hw.ncpu)"
[ -f "$B/medecomp.app/medecomp" ] || { echo "no $B/medecomp.app: the build did not finish" >&2; exit 1; }
if [ "$SDK" != iphoneos ]; then
	echo "-> $B/medecomp.app"
	exit 0
fi

echo "== ipa"
stage=$ROOT/build/ios-ipa
rm -rf "${stage:?}" && mkdir -p "$stage/Payload" "$OUT"
cp -R "$B/medecomp.app" "$stage/Payload/$NAME.app"
# Whatever signed the build folder for a test on a device stays out of the .ipa
rm -rf "$stage/Payload/$NAME.app/_CodeSignature" "$stage/Payload/$NAME.app/embedded.mobileprovision"
cp -R "$P/licenses/" "$stage/Payload/$NAME.app/licenses/"
cp LICENSE "$stage/Payload/$NAME.app/licenses/$NAME-LICENSE.txt"
ipa=$OUT/$FILE-ios$SUFFIX.ipa
rm -f "$ipa"
(cd "$stage" && zip -qry "$ipa" Payload)
echo "-> $ipa"
