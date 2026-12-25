#!/usr/bin/env bash
# Static libraries for iOS, built on a Mac with Xcode: ios/deps.sh [simulator-x86_64|simulator-arm64|device-arm64]...
# Needs cmake, meson, ninja, pkg-config and gperf. Output: $MEDECOMP_IOS_DIR/sysroot/<target>.
# The path must have no spaces (autotools); set MEDECOMP_IOS_DIR if the checkout's path has them.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$PWD
A=${MEDECOMP_IOS_DIR:-$ROOT/build/ios}
case "$A" in *" "*) echo "space in $A: set MEDECOMP_IOS_DIR to a path without spaces" >&2; exit 1 ;; esac
MIN=${MEDECOMP_IOS_MIN:-15.0}
SRC=$A/src
JOBS=$(sysctl -n hw.ncpu)
mkdir -p "$SRC"

fetch() {
	local f=$SRC/${3:-$(basename "$1")}
	if [ ! -f "$f.ok" ]; then
		curl -sSfL --retry 5 -o "$f" "$1"
		echo "$2  $f" | shasum -a 256 -c --quiet -
		tar -C "$SRC" -xf "$f"
		touch "$f.ok"
	fi
}

licenses() {
	mkdir -p "$P/licenses/$2"
	find "$1" -maxdepth 2 -type f \( -iname 'COPYING*' -o -iname 'LICENSE*' -o -iname 'LICENCE*' -o -name 'FTL.TXT' \) \
		-exec cp {} "$P/licenses/$2/" \;
}

autotools() {
	local name=$1 src=$2
	shift 2
	local b=$A/deps-build/$TARGET/$name
	rm -rf "$b" && mkdir -p "$b"
	(cd "$b" && "$src/configure" --host=$HOST --prefix="$P" --disable-shared --enable-static --with-pic "$@" \
		&& make -j"$JOBS" && make install)
}

cross_file() {
	cat > "$A/deps-build/$TARGET/meson-cross.ini" <<EOF
[binaries]
c = ['$CLANG', '-arch', '$ARCH', '-isysroot', '$SDKROOT', '$MINFLAG']
cpp = ['$CLANGXX', '-arch', '$ARCH', '-isysroot', '$SDKROOT', '$MINFLAG']
objc = ['$CLANG', '-arch', '$ARCH', '-isysroot', '$SDKROOT', '$MINFLAG']
ar = '$AR'
strip = '$STRIP'
pkg-config = ['pkg-config', '--static']

[built-in options]
c_args = ['-fPIC', '-I$P/include']
cpp_args = ['-fPIC', '-I$P/include']
c_link_args = ['-L$P/lib']

[properties]
pkg_config_libdir = '$P/lib/pkgconfig'
needs_exe_wrapper = true

[host_machine]
system = 'darwin'
subsystem = '$SUBSYSTEM'
cpu_family = '$CPU_FAMILY'
cpu = '$CPU_FAMILY'
endian = 'little'
EOF
}

meson_lib() {
	local name=$1 src=$2
	shift 2
	local b=$A/deps-build/$TARGET/$name
	rm -rf "$b"
	meson setup "$b" "$src" --cross-file "$A/deps-build/$TARGET/meson-cross.ini" --prefix="$P" --libdir=lib \
		--buildtype=release -Ddefault_library=static "$@"
	ninja -C "$b" install
}

cmake_lib() {
	local name=$1 src=$2
	shift 2
	local b=$A/deps-build/$TARGET/$name
	rm -rf "$b"
	env -u CC -u CXX -u CFLAGS -u CXXFLAGS -u CPPFLAGS -u LDFLAGS cmake -S "$src" -B "$b" -DCMAKE_SYSTEM_NAME=iOS \
		-DCMAKE_OSX_SYSROOT=$SDK -DCMAKE_OSX_ARCHITECTURES=$ARCH -DCMAKE_OSX_DEPLOYMENT_TARGET=$MIN \
		-DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$P" -DCMAKE_INSTALL_LIBDIR=lib \
		-DCMAKE_POSITION_INDEPENDENT_CODE=ON -DCMAKE_FIND_ROOT_PATH="$P" "$@"
	cmake --build "$b" -j"$JOBS" && cmake --install "$b"
}

step() {
	local stamp
	stamp="$P/.done-$1-$(declare -f "lib_$1" | shasum -a 256 | cut -c1-12)"
	[ -f "$stamp" ] && return
	echo "== $TARGET: $1"
	rm -f "$P/.done-$1" "$P/.done-$1"-*
	"lib_$1"
	touch "$stamp"
}

lib_zlib() {
	mkdir -p "$P/lib/pkgconfig"
	printf 'Name: zlib\nDescription: zlib (iOS SDK)\nVersion: 1.2.12\nLibs: -lz\nCflags:\n' > "$P/lib/pkgconfig/zlib.pc"
}

# Khronos headers: the port includes <GLES2/gl2.h>, the iOS SDK names them differently.
header() {
	mkdir -p "$(dirname "$P/include/$1")"
	curl -sSfL --retry 5 -o "$P/include/$1" "$2/$1"
	echo "$3  $P/include/$1" | shasum -a 256 -c --quiet -
}

lib_gles() {
	local gl=https://raw.githubusercontent.com/KhronosGroup/OpenGL-Registry/6af574a14089ccfee87efe230ebcdd8742859813/api
	local egl=https://raw.githubusercontent.com/KhronosGroup/EGL-Registry/aa39a34729e6d20b0b982e279c351976a5c91075/api
	header GLES2/gl2.h "$gl" ba5e8e1755642efeb2d0f34b4cfe261cdbf6471e7763a40c7de10dff4c3c4921
	header GLES2/gl2platform.h "$gl" f5da0747540a50be5f44aad264aae45bdf157a192c40f17487dd9a2f99c71b6c
	header KHR/khrplatform.h "$egl" 7b1e01aaa7ad8f6fc34b5c7bdf79ebf5189bb09e2c4d2e79fc5d350623d11e83
}

lib_libpng() {
	fetch https://download.sourceforge.net/libpng/libpng-1.6.59.tar.xz d80dd2a38a37f803cb9b6ac7b14bd6e74ddc3b654780a8380bdf93523fdb4389
	autotools libpng "$SRC/libpng-1.6.59" --enable-hardware-optimizations=no
	licenses "$SRC/libpng-1.6.59" libpng
}

lib_freetype() {
	fetch https://download.savannah.gnu.org/releases/freetype/freetype-2.15.0.tar.xz 93cd47eb719c325107f2d3cf087d06299e944c3b48a40b55537302304dea1dd5
	CC_BUILD=cc autotools freetype "$SRC/freetype-2.15.0" --with-zlib=yes --with-png=yes --with-harfbuzz=no \
		--with-bzip2=no --with-brotli=no --with-hvf=no
	licenses "$SRC/freetype-2.15.0" freetype
}

lib_expat() {
	fetch https://github.com/libexpat/libexpat/releases/download/R_2_9_0/expat-2.9.0.tar.xz 1e6371862cc31999b368c3b89b49994f0677e1bab5f1b2b85ae3741f5d803051
	autotools expat "$SRC/expat-2.9.0" --without-docbook --without-examples --without-tests
	licenses "$SRC/expat-2.9.0" expat
}

lib_fontconfig() {
	fetch https://www.freedesktop.org/software/fontconfig/release/fontconfig-2.15.0.tar.xz 63a0658d0e06e0fa886106452b58ef04f21f58202ea02a94c39de0d3335d7c0e
	# The tests call system(), which the iOS SDK does not have: build without the test folder.
	local b=$A/deps-build/$TARGET/fontconfig
	rm -rf "$b" && mkdir -p "$b"
	(cd "$b" && "$SRC/fontconfig-2.15.0/configure" --host=$HOST --prefix="$P" --disable-shared --enable-static --with-pic \
		--disable-docs --disable-cache-build --disable-nls --with-default-fonts=/System/Library/Fonts \
		--with-add-fonts=/System/Library/Fonts/Core,/System/Library/Fonts/CoreUI \
		&& make -j"$JOBS" SUBDIRS="fontconfig fc-case fc-lang src" \
		&& make install SUBDIRS="fontconfig fc-case fc-lang src")
	licenses "$SRC/fontconfig-2.15.0" fontconfig
}

lib_pixman() {
	fetch https://cairographics.org/releases/pixman-0.44.2.tar.gz 6349061ce1a338ab6952b92194d1b0377472244208d47ff25bef86fc71973466
	meson_lib pixman "$SRC/pixman-0.44.2" -Dtests=disabled -Ddemos=disabled -Dgtk=disabled -Dlibpng=disabled \
		-Dopenmp=disabled -Darm-simd=disabled -Dneon=disabled -Da64-neon=disabled
	licenses "$SRC/pixman-0.44.2" pixman
}

lib_cairo() {
	fetch https://cairographics.org/releases/cairo-1.18.6.tar.xz 1c767308174337a74694da0f3ec069c271452163a1ef4540964c50c301f157d4
	meson_lib cairo "$SRC/cairo-1.18.6" -Dxlib=disabled -Dxcb=disabled -Dquartz=disabled -Dglib=disabled \
		-Dtests=disabled -Dspectre=disabled -Dsymbol-lookup=disabled -Dgtk_doc=false \
		-Dfreetype=enabled -Dfontconfig=enabled -Dpng=enabled -Dzlib=enabled
	licenses "$SRC/cairo-1.18.6" cairo
}

lib_sdl2() {
	fetch https://github.com/libsdl-org/SDL/releases/download/release-2.30.10/SDL2-2.30.10.tar.gz f59adf36a0fcf4c94198e7d3d776c1b3824211ab7aeebeb31fe19836661196aa
	# Shared: the port has its own objc_msgSend for the game code; SDL must bind to the real Objective-C runtime.
	cmake_lib sdl2 "$SRC/SDL2-2.30.10" -DSDL_STATIC=OFF -DSDL_SHARED=ON -DSDL_TEST=OFF -DCMAKE_INSTALL_NAME_DIR=@rpath \
		-DCMAKE_BUILD_WITH_INSTALL_NAME_DIR=ON
	licenses "$SRC/SDL2-2.30.10" sdl2
}

lib_openal() {
	fetch https://openal-soft.org/openal-releases/openal-soft-1.24.1.tar.bz2 0b9883d2e372d4ce66d37b142ab10b606a8a0ed3e873d1e070b1c878b695425a
	# Shared: the port wraps some al* functions and reaches the real ones with dlsym(RTLD_NEXT).
	cmake_lib openal "$SRC/openal-soft-1.24.1" -DLIBTYPE=SHARED -DCMAKE_INSTALL_NAME_DIR=@rpath \
		-DCMAKE_BUILD_WITH_INSTALL_NAME_DIR=ON -DALSOFT_EXAMPLES=OFF -DALSOFT_UTILS=OFF \
		-DALSOFT_INSTALL_EXAMPLES=OFF -DALSOFT_INSTALL_UTILS=OFF -DALSOFT_EMBED_HRTF_DATA=ON
	licenses "$SRC/openal-soft-1.24.1" openal
}

# Same decoders as port/src/audio/ffmpeg.cmake. Shared, like on the other platforms (LGPL).
lib_ffmpeg() {
	fetch https://ffmpeg.org/releases/ffmpeg-9.0.3.tar.xz ca9648b3add91f598ae8fecdddc18d8e58adc210efff22fd14a3ed39664aa7da
	local b=$A/deps-build/$TARGET/ffmpeg arch=$ARCH enable=() d
	[ "$arch" = arm64 ] && arch=aarch64
	for d in caf mov mp3 ogg flac wav aac asf ape wv matroska aiff; do enable+=(--enable-demuxer=$d); done
	for d in aac aac_latm alac mp3float mp3 mp2float flac vorbis opus wmav1 wmav2 wmapro ape wavpack \
		pcm_s16le pcm_s16be pcm_s24le pcm_s24be pcm_s32le pcm_f32le pcm_u8 adpcm_ima_qt adpcm_ima_wav; do
		enable+=(--enable-decoder=$d)
	done
	for d in aac mpegaudio flac vorbis opus; do enable+=(--enable-parser=$d); done
	rm -rf "$b" && mkdir -p "$b"
	(cd "$b" && "$SRC/ffmpeg-9.0.3/configure" --prefix="$P" --libdir="$P/lib" --enable-cross-compile --target-os=darwin \
		--arch=$arch --cc="$CLANG" --cxx="$CLANGXX" --extra-cflags="-arch $ARCH -isysroot $SDKROOT $MINFLAG" \
		--extra-ldflags="-arch $ARCH -isysroot $SDKROOT $MINFLAG" --install-name-dir=@rpath --pkg-config=false \
		--enable-pic --disable-asm --enable-shared --disable-static --disable-programs --disable-doc --disable-debug \
		--disable-autodetect --disable-everything --disable-network --disable-avdevice --disable-avfilter \
		--disable-swscale --enable-protocol=file --enable-swresample "${enable[@]}" \
		&& make -j"$JOBS" && make install)
	licenses "$SRC/ffmpeg-9.0.3" ffmpeg
}

# OpenSSL goes into libcurl statically; the certificates are the system's (Apple SecTrust), no bundle is shipped.
lib_curl() {
	fetch https://github.com/openssl/openssl/releases/download/openssl-3.5.9/openssl-3.5.9.tar.gz 603f5602e2eef00d77fbd429d34dcd5822bb301757a1bc9cdb24c670f1eb859a
	local ssl=$A/deps-build/$TARGET/ssl target
	case $TARGET in
	device-arm64) target=ios64-xcrun ;;
	simulator-arm64) target=iossimulator-arm64-xcrun ;;
	*) target=iossimulator-x86_64-xcrun ;;
	esac
	rm -rf "$A/deps-build/$TARGET/openssl" && cp -a "$SRC/openssl-3.5.9" "$A/deps-build/$TARGET/openssl"
	(cd "$A/deps-build/$TARGET/openssl" && env -u CC -u CXX -u AR -u RANLIB -u CFLAGS -u CXXFLAGS -u CPPFLAGS -u LDFLAGS \
		./Configure $target $MINFLAG no-shared no-tests no-apps no-docs no-module no-legacy -fPIC \
		--prefix="$ssl" --libdir=lib --openssldir=/nonexistent/medecomp-openssl \
		&& env -u CC -u CXX -u AR -u RANLIB -u CFLAGS -u CXXFLAGS -u CPPFLAGS -u LDFLAGS make -j"$JOBS" build_libs \
		&& env -u CC -u CXX -u AR -u RANLIB -u CFLAGS -u CXXFLAGS -u CPPFLAGS -u LDFLAGS make install_dev)
	fetch https://curl.se/download/curl-8.23.0.tar.xz 8dadd7d2536a314f982ad05a651b713f426bf7d02cc2c76cffb9796f2218e6c5
	cmake_lib curl "$SRC/curl-8.23.0" -DBUILD_SHARED_LIBS=ON -DBUILD_STATIC_LIBS=OFF -DBUILD_CURL_EXE=OFF \
		-DBUILD_TESTING=OFF -DBUILD_LIBCURL_DOCS=OFF -DBUILD_MISC_DOCS=OFF -DENABLE_CURL_MANUAL=OFF \
		-DCURL_USE_OPENSSL=ON -DOPENSSL_ROOT_DIR="$ssl" -DOPENSSL_USE_STATIC_LIBS=ON "-DCMAKE_FIND_ROOT_PATH=$ssl;$P" \
		-DUSE_APPLE_SECTRUST=ON -DCURL_CA_BUNDLE=none -DCURL_CA_PATH=none -DCURL_USE_LIBPSL=OFF -DCURL_BROTLI=OFF \
		-DCURL_ZSTD=OFF -DUSE_NGHTTP2=OFF -DUSE_LIBIDN2=OFF -DUSE_APPLE_IDN=OFF -DCURL_USE_LIBSSH2=OFF \
		-DCURL_DISABLE_LDAP=ON -DCURL_DISABLE_LDAPS=ON -DCMAKE_INSTALL_NAME_DIR=@rpath \
		-DCMAKE_BUILD_WITH_INSTALL_NAME_DIR=ON
	# OpenSSL is inside the library and has no .pc in the sysroot: pkg-config must not ask for it.
	sed -i '' '/^Requires.private:/d' "$P/lib/pkgconfig/libcurl.pc"
	licenses "$SRC/curl-8.23.0" curl
	licenses "$SRC/openssl-3.5.9" openssl
}

lib_qrencode() {
	fetch https://github.com/fukuchi/libqrencode/archive/refs/tags/v4.1.1.tar.gz 5385bc1b8c2f20f3b91d258bf8ccc8cf62023935df2d2676b5b67049f31a049c libqrencode-4.1.1.tar.gz
	cmake_lib qrencode "$SRC/libqrencode-4.1.1" -DWITH_TOOLS=NO -DBUILD_SHARED_LIBS=YES -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
		-DCMAKE_INSTALL_NAME_DIR=@rpath -DCMAKE_BUILD_WITH_INSTALL_NAME_DIR=ON
	licenses "$SRC/libqrencode-4.1.1" qrencode
}

build_target() {
	TARGET=$1
	case $TARGET in
	simulator-x86_64) SDK=iphonesimulator ARCH=x86_64 HOST=x86_64-apple-darwin CPU_FAMILY=x86_64 SUBSYSTEM=ios-simulator ;;
	simulator-arm64) SDK=iphonesimulator ARCH=arm64 HOST=aarch64-apple-darwin CPU_FAMILY=aarch64 SUBSYSTEM=ios-simulator ;;
	device-arm64) SDK=iphoneos ARCH=arm64 HOST=aarch64-apple-darwin CPU_FAMILY=aarch64 SUBSYSTEM=ios ;;
	*) echo "unknown target: $TARGET" >&2; exit 1 ;;
	esac
	if [ $SDK = iphoneos ]; then MINFLAG=-miphoneos-version-min=$MIN; else MINFLAG=-mios-simulator-version-min=$MIN; fi
	SDKROOT=$(xcrun --sdk $SDK --show-sdk-path)
	CLANG=$(xcrun --sdk $SDK -f clang) CLANGXX=$(xcrun --sdk $SDK -f clang++)
	P=$A/sysroot/$TARGET
	mkdir -p "$P" "$A/deps-build/$TARGET"
	export CC="$CLANG -arch $ARCH -isysroot $SDKROOT $MINFLAG" CXX="$CLANGXX -arch $ARCH -isysroot $SDKROOT $MINFLAG"
	export AR=$(xcrun --sdk $SDK -f ar) RANLIB=$(xcrun --sdk $SDK -f ranlib) STRIP=$(xcrun --sdk $SDK -f strip) \
		NM=$(xcrun --sdk $SDK -f nm)
	export CFLAGS="-O2 -fPIC" CXXFLAGS="-O2 -fPIC" CPPFLAGS="-I$P/include" LDFLAGS="-L$P/lib"
	export PKG_CONFIG_LIBDIR=$P/lib/pkgconfig:$P/share/pkgconfig
	unset PKG_CONFIG_PATH
	cross_file
	for lib in gles zlib libpng freetype expat fontconfig pixman cairo sdl2 openal ffmpeg curl qrencode; do step $lib; done
}

for target in "${@:-simulator-x86_64}"; do build_target "$target"; done
echo "done: $A/sysroot"
