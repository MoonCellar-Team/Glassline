#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")"

usage() {
	echo "./build.sh [--check] [linux|windows|windows-check|android|mac|ios|web|all] [номер] — например: ./build.sh windows или ./build.sh all 1.0" >&2
	exit 1
}

CHECK_ONLY=0
if [ "${1:-}" = --check ]; then CHECK_ONLY=1; shift; fi
[ "$#" -le 2 ] || usage
TARGET=${1:-linux}
NUMBER=${2:-}
case "$TARGET" in linux | windows | windows-check | android | mac | ios | web | all) ;; *) usage ;; esac
[ -z "$NUMBER" ] || [[ "$NUMBER" =~ ^[0-9A-Za-z._-]+$ ]] || { echo "номер — буквы, цифры, «.», «_», «-»: $NUMBER" >&2; exit 1; }
LABEL=${NUMBER:-dev}
SUFFIX=${NUMBER:+-$NUMBER}
OUT=build/release
[ "$CHECK_ONLY" = 1 ] || mkdir -p "$OUT"
NAME=$(sed -n 's/^#define MEDECOMP_PORT_NAME "\(.*\)"$/\1/p' port/include/port/brand.h)
[ -n "$NAME" ] || { echo "нет MEDECOMP_PORT_NAME в port/include/port/brand.h" >&2; exit 1; }
FILE=$(echo "$NAME" | tr 'A-Z' 'a-z')
JOBS=$(nproc 2>/dev/null || echo 4)

build() {
	cmake --build "$1" -j"$JOBS" || { echo "сборка не прошла — ещё раз (загрузки рвутся)" >&2; cmake --build "$1" -j"$JOBS"; }
}

gcc_flag() {
	local tmp
	tmp=$(mktemp -d)
	printf '#include <string>\nint main() { return std::string("x").size() - 1; }\n' > "$tmp/t.cpp"
	if clang++ "$tmp/t.cpp" -o "$tmp/t" 2>/dev/null; then rm -rf "$tmp"; return; fi
	for d in $(ls -d /usr/lib/gcc/x86_64-linux-gnu/* 2>/dev/null | sort -rV); do
		if [ -e "$d/libstdc++.so" ] && clang++ --gcc-install-dir="$d" "$tmp/t.cpp" -o "$tmp/t" 2>/dev/null; then
			echo "--gcc-install-dir=$d"
			rm -rf "$tmp"
			return
		fi
	done
	rm -rf "$tmp"
	return 1
}
FLAG=
source tools/distrobox_build.sh

linux() {
	echo "== Linux ($LABEL)"
	local engine image user=() opts=()
	engine=$(command -v podman || command -v docker) ||
		{ echo "нужен podman или docker: сборка для игроков идёт в контейнере (glibc 2.28)" >&2; exit 1; }
	if [ "$(basename "$engine")" = podman ] && [ ! -S "${XDG_RUNTIME_DIR:-/nonexistent}/bus" ]; then
		opts=(--cgroup-manager=cgroupfs --events-backend=file)
	fi
	image=medecomp-linux-build:$(cat tools/linux-dist/Containerfile tools/linux-dist/deps.sh | sha256sum | cut -c1-12)
	if ! "$engine" "${opts[@]}" image inspect "$image" > /dev/null 2>&1; then
		echo "образ сборки $image — один раз, около 20 минут"
		"$engine" "${opts[@]}" build -t "$image" -f tools/linux-dist/Containerfile tools/linux-dist
	fi
	[ "$(basename "$engine")" = docker ] && user=(-u "$(id -u):$(id -g)" -e HOME=/tmp)
	"$engine" "${opts[@]}" run --rm "${user[@]}" -v "$PWD:/src:z" -w /src "$image" bash tools/linux-dist/dist.sh "$LABEL"
	rm -f "$OUT"/*-linux-x64*.tar.gz "$OUT"/*-linux-x64*.AppImage
	tar -C "$OUT" -czf "$OUT/$FILE-linux-x64$SUFFIX.tar.gz" linux
	mv "$OUT/$FILE.AppImage" "$OUT/$FILE-linux-x64$SUFFIX.AppImage"
	echo "-> $OUT/linux, $OUT/$FILE-linux-x64$SUFFIX.tar.gz, $OUT/$FILE-linux-x64$SUFFIX.AppImage"
}

windows() {
	local dir=$OUT/win-build w=build/win
	echo "== Windows ($LABEL)"
	python3 -I tools/win_deps.py --root "$w/sysroot" --mingw "$w"
	cmake -S port -B "$dir" "-DCMAKE_TOOLCHAIN_FILE=$PWD/port/cmake/mingw-w64.cmake" -DMEDECOMP_M32=OFF \
		"-DMEDECOMP_MINGW=$(ls -d "$PWD/$w"/llvm-mingw-* | tail -1)" "-DMEDECOMP_WIN_SYSROOT=$PWD/$w/sysroot" \
		"-DMEDECOMP_HOST_CXX_FLAGS=$FLAG" "-DMEDECOMP_VERSION=$LABEL" > /dev/null
	build "$dir"
	[ -f "$dir/medecomp.exe" ] || { echo "нет $dir/medecomp.exe — сборка под Windows не прошла" >&2; exit 1; }
	python3 -I tools/win_dist.py --build "$dir" --sysroot "$w/sysroot"
	rm -rf "$OUT/windows"
	cp -r "$dir/dist/$FILE-windows-x64" "$OUT/windows"
	rm -f "$OUT"/*-windows-x64*.zip
	cp "$dir/$FILE-windows-x64.zip" "$OUT/$FILE-windows-x64$SUFFIX.zip"
	echo "-> $OUT/windows, $OUT/$FILE-windows-x64$SUFFIX.zip"
}

android() {
	echo "== Android ($LABEL)"
	android/build.sh $NUMBER
	rm -f "$OUT"/*-android*.apk
	cp "build/android/$FILE-android$SUFFIX.apk" "$OUT/"
	echo "-> $OUT/$FILE-android$SUFFIX.apk"
}

ios() {
	ios/build.sh $NUMBER
}

mac() {
	local arch dir
	# На самом Mac — своя сборка с Homebrew (mac/build.sh); ниже — кросс-сборка с Linux через osxcross
	if [ "$(uname)" = Darwin ]; then
		mac/build.sh $NUMBER
		return
	fi
	for arch in arm64 x86_64; do
		dir=$OUT/mac-$arch-build
		echo "== macOS $arch ($LABEL)"
		python3 -I tools/mac_deps.py --arch "$arch"
		cmake -S port -B "$dir" "-DCMAKE_TOOLCHAIN_FILE=$PWD/port/cmake/macos.cmake" "-DMEDECOMP_MAC_ARCH=$arch" \
			-DMEDECOMP_FFMPEG_BUNDLE=OFF "-DMEDECOMP_VERSION=$LABEL" > /dev/null
		build "$dir"
		[ -f "$dir/medecomp" ] || { echo "нет $dir/medecomp — сборка под macOS не прошла" >&2; exit 1; }
		python3 -I tools/mac_dist.py --arch "$arch" --build "$dir"
		rm -f "$OUT"/*-macos-$arch*.zip
		cp "$dir/$FILE-macos-$arch.zip" "$OUT/$FILE-macos-$arch$SUFFIX.zip"
		echo "-> $OUT/$FILE-macos-$arch$SUFFIX.zip"
	done
}

web() {
	local dir=$OUT/web-build
	echo "== Браузер ($LABEL)"
	command -v emcc > /dev/null || { echo "нужен emsdk: source ~/emsdk/emsdk_env.sh (README, шаг 6)" >&2; exit 1; }
	python3 -I tools/web_deps.py
	cmake -S port -B "$dir" "-DCMAKE_TOOLCHAIN_FILE=$PWD/port/cmake/web.cmake" "-DMEDECOMP_VERSION=$LABEL" > /dev/null
	build "$dir"
	[ -f "$dir/medecomp.wasm" ] || { echo "нет $dir/medecomp.wasm — сборка для браузера не прошла" >&2; exit 1; }
	rm -rf "$OUT/web"
	mkdir -p "$OUT/web"
	cp "$dir/medecomp.js" "$dir/medecomp.wasm" "$dir/medecomp.data" "$dir/manifest.webmanifest" "$OUT/web/"
	cp "$dir/medecomp.html" "$OUT/web/index.html"
	cp -r "$dir/icons" "$OUT/web/"
	rm -f "$OUT"/*-web*.zip
	(cd "$OUT/web" && zip -qr "../$FILE-web$SUFFIX.zip" .)
	echo "-> $OUT/web, $OUT/$FILE-web$SUFFIX.zip"
}

check_tools() {
	local target=$1 tool tmp
	local tools=()
	MISSING=()
	case "$target" in
	linux)
		tools=(tar sha256sum)
		command -v podman > /dev/null || command -v docker > /dev/null || MISSING+=(podman/docker)
		;;
	windows|windows-check) tools=(python3 cmake make git pkg-config clang clang++) ;;
	android) tools=(python3 cmake make git pkg-config cc c++ perl uvx) ;;
	mac) tools=(python3 cmake make git pkg-config openssl) ;;
	ios) tools=(python3 cmake make git pkg-config meson ninja gperf xcrun) ;;
	web) tools=(python3 cmake make git pkg-config c++ emcc em++ emar emranlib emmake emconfigure meson ninja zip) ;;
	esac
	if [ "$target" = windows-check ]; then tools+=(wine wineboot wineserver gamescope); fi
	for tool in "${tools[@]}"; do
		command -v "$tool" > /dev/null || MISSING+=("$tool")
	done
	if [ "${#MISSING[@]}" = 0 ]; then
		case "$target" in
		windows|windows-check)
			if ! FLAG=$(gcc_flag); then MISSING+=("clang++ с заголовками и библиотекой C++"); fi
			;;
		android|web)
			tmp=$(mktemp -d)
			printf '#include <string>\nint main() { return std::string("x").size() - 1; }\n' > "$tmp/t.cpp"
			if ! c++ "$tmp/t.cpp" -o "$tmp/t" > /dev/null 2>&1; then
				MISSING+=("c++ с заголовками и библиотекой C++")
			fi
			rm -rf "$tmp"
			;;
		esac
	fi
}

build_target() {
	local target=$1
	local args=()
	check_tools "$target"
	if [ "${#MISSING[@]}" = 0 ] && { [ -z "${MEDECOMP_DISTROBOX:-${PORT_DISTROBOX:-}}" ] || [ "${PORT_BUILD_IN_DISTROBOX:-}" = 1 ] || [ -n "${CONTAINER_ID:-}" ] || [ "$target" = linux ]; }; then
		if [ "$CHECK_ONLY" = 1 ]; then
			echo "$target: базовые инструменты найдены (${CONTAINER_ID:-текущее окружение})"
			return
		fi
		case "$target" in
		windows-check) windows; tools/win_check.sh ;;
		*) "$target" ;;
		esac
		return
	fi
	if [ "${#MISSING[@]}" != 0 ]; then echo "$target: не хватает: ${MISSING[*]}" >&2; fi
	[ "$target" != linux ] || return 1
	args=("$target")
	[ -z "$NUMBER" ] || args+=("$NUMBER")
	PORT_DISTROBOX=${MEDECOMP_DISTROBOX:-${PORT_DISTROBOX:-}} distrobox_build "$CHECK_ONLY" \
		bash ./build.sh --check "$target" -- bash ./build.sh "${args[@]}"
}

if [ "$TARGET" = all ]; then
	for part in linux windows android; do build_target "$part"; done
else
	build_target "$TARGET"
fi
[ "$CHECK_ONLY" = 0 ] || exit 0

[ -f tools/release-notes.md ] || exit 0
sed -e "s/{version}/$LABEL/g" -e "s/{suffix}/$SUFFIX/g" -e "s/{name}/$NAME/g" -e "s/{file}/$FILE/g" tools/release-notes.md \
	> "$OUT/release-notes$SUFFIX.md"
echo "-> $OUT/release-notes$SUFFIX.md"
