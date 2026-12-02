TERMUX_PKG_HOMEPAGE=https://ladybird.org
TERMUX_PKG_DESCRIPTION="Independent web browser"
TERMUX_PKG_LICENSE="BSD-2-Clause"
TERMUX_PKG_MAINTAINER="@termux-pacman"
_COMMIT=2fef738fe2be1aece3cc07042aba02d6ab1f5265
TERMUX_PKG_VERSION="0.0.0-git${_COMMIT:0:8}"
TERMUX_PKG_SRCURL=https://github.com/LadybirdBrowser/ladybird/archive/${_COMMIT}.tar.gz
TERMUX_PKG_SHA256=552bdc038a9d783422b16eafe58cd3e44b399aebf1608f18ffb63ab433b2a382
TERMUX_PKG_DEPENDS="brotli, fontconfig, freetype, harfbuzz, libevent, libglvnd, libjpeg-turbo, libnghttp2, libngtcp2, libpsl, libunistring, mesa, openssl, qt6-qtbase, qt6-qtmultimedia, sdl3, sqlite, vulkan-icd-loader, zlib"
TERMUX_PKG_BUILD_DEPENDS="clang, lld, patchelf, rust"
TERMUX_PKG_NO_STRIP=true

termux_step_configure() {
	export VCPKG_FORCE_SYSTEM_BINARIES=1
	export CC=clang CXX=clang++
	export CARGO_TARGET_AARCH64_LINUX_ANDROID_RUSTFLAGS="-C target-cpu=generic"
	export CC_aarch64_linux_android=clang
	export CXX_aarch64_linux_android=clang++
	export CFLAGS_aarch64_linux_android="--target=aarch64-linux-android35 -march=armv8-a"
	export CXXFLAGS_aarch64_linux_android="--target=aarch64-linux-android35 -march=armv8-a"

	cmake -S "$TERMUX_PKG_SRCDIR" -B "$TERMUX_PKG_BUILDDIR" \
		-G Ninja \
		-DCMAKE_BUILD_TYPE=Release \
		-DCMAKE_INSTALL_PREFIX="$TERMUX_PREFIX" \
		-DCMAKE_C_FLAGS="--target=aarch64-linux-android35 -march=armv8-a" \
		-DCMAKE_CXX_FLAGS="--target=aarch64-linux-android35 -march=armv8-a" \
		-DCMAKE_EXE_LINKER_FLAGS="-Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=4096 -Wl,-z,separate-loadable-segments" \
		-DCMAKE_SHARED_LINKER_FLAGS="-Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=4096 -Wl,-z,separate-loadable-segments"
}

termux_step_make() {
	ninja -C "$TERMUX_PKG_BUILDDIR" -j "$TERMUX_PKG_MAKE_PROCESSES"
}

termux_step_make_install() {
	local bld="$TERMUX_PKG_BUILDDIR"
	local f cmd cmd2

	# Bionic PT_TLS: relink executables with misaligned TLS vaddr.
	cat > "$TERMUX_PKG_TMPDIR/tls_pad.S" << 'ASM'
.section .tbss,"awT",@nobits
.balign 64
.globl __tls_align_pad
__tls_align_pad:
.zero 1
ASM
	clang --target=aarch64-linux-android35 -march=armv8-a -c "$TERMUX_PKG_TMPDIR/tls_pad.S" -o "$TERMUX_PKG_TMPDIR/tls_pad.o"
	for f in "$bld"/bin/ladybird "$bld"/libexec/ladybird-*; do
		[ -f "$f" ] || continue
		python - "$f" <<'PY' || continue
import sys,struct
p=sys.argv[1]; d=open(p,'rb').read()
e_phoff=struct.unpack_from('<Q',d,0x20)[0]; e_phentsize=struct.unpack_from('<H',d,0x36)[0]; e_phnum=struct.unpack_from('<H',d,0x38)[0]
for i in range(e_phnum):
 off=e_phoff+i*e_phentsize
 t,fl,po,va,pa,fs,ms,al=struct.unpack_from('<IIQQQQQQ',d,off)
 if t==7:
  raise SystemExit(0 if va%64==0 else 1)
raise SystemExit(0)
PY
		cmd=$(ninja -C "$bld" -t commands "${f#$bld/}" 2>/dev/null | tail -1)
		[ -n "$cmd" ] || continue
		cmd2="${cmd% && :} -Wl,-u,__tls_align_pad $TERMUX_PKG_TMPDIR/tls_pad.o && :"
		(cd "$bld" && eval "$cmd2")
	done

	DESTDIR="$TERMUX_PKG_MASSAGEDIR" cmake --install "$bld" --prefix "$TERMUX_PREFIX"

	# Bundle vcpkg runtime libs not provided by Termux packages.
	install -dm755 "$TERMUX_PKG_MASSAGEDIR$TERMUX_PREFIX/lib/ladybird"
	for lib in "$bld"/vcpkg_installed/arm64-linux-dynamic/lib/*.so*; do
		[ -e "$lib" ] || continue
		case "$(basename "$lib")" in
			libcpptrace.so*|libsimdutf.so*|libzmij.so*|libmimalloc-secure.so*|libSDL3.so*|libskia.so*|libdav1d.so*|libav*-ladybird.so*|libswresample-ladybird.so*|liblibEGL_angle.so*|liblibGLESv2_angle.so*|libyuv.so*|libfontconfig.so*|libhwy.so*|libfast_float.so*)
				cp -a "$lib" "$TERMUX_PKG_MASSAGEDIR$TERMUX_PREFIX/lib/ladybird/" ;;
		esac
	done

	find "$TERMUX_PKG_MASSAGEDIR$TERMUX_PREFIX/bin" "$TERMUX_PKG_MASSAGEDIR$TERMUX_PREFIX/libexec" -type f 2>/dev/null | while read -r f; do
		patchelf --set-rpath '$ORIGIN:$ORIGIN/../lib:$ORIGIN/../lib/ladybird' "$f" 2>/dev/null || true
		command -v termux-elf-cleaner >/dev/null 2>&1 && termux-elf-cleaner "$f" >/dev/null 2>&1 || true
	done
}
