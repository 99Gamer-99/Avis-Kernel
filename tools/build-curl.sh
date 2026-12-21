#!/usr/bin/env bash
# Build the guest executable only. No library objects enter the kernel.
set -euo pipefail
export LC_ALL=C
unset CFLAGS CPPFLAGS LDFLAGS CC MAKEFLAGS
out="$PWD/build/net"
mkdir -p "$out"
root=$(mktemp -d "$out/build.XXXXXXXX")
trap 'rm -rf -- "$root"' EXIT
cd "$root"
fetch() {
    local url=$1 digest=$2 file=${1##*/}
    curl --fail --silent --show-error --retry 2 --max-time 90 -o "$file" "$url"
    printf '%s  %s\n' "$digest" "$file" | sha256sum -c -
}
fetch https://deb.debian.org/debian/pool/main/m/musl/musl_1.2.6.orig.tar.gz \
    d585fd3b613c66151fc3249e8ed44f77020cb5e6c1e635a616d3f9f82460512a
fetch https://deb.debian.org/debian/pool/main/m/mbedtls/mbedtls_3.6.7.orig.tar.bz2 \
    a7e8bcbec0e6f761b4af24f25677626b35f762f68eef79c08677a363212d11f6
fetch https://curl.se/download/curl-8.24.0.tar.xz \
    fc2186817a3966cc99567da5d7284bcd5ed0538d654a634f666ebeeeebe4b174
fetch https://curl.se/ca/cacert-2026-12-03.pem \
    e356a5219f234da64b8589947e3a6f1ed9fc0906358c8d354d804bf3c0ff2f12
tar xf musl_1.2.6.orig.tar.gz
tar xf mbedtls_3.6.7.orig.tar.bz2
tar xf curl-8.24.0.tar.xz
prefix=$root/sys
(cd musl-1.2.6 && ./configure --prefix="$prefix" --disable-shared CC=gcc && make -j8 && make install)
export CC=$prefix/bin/musl-gcc
export CFLAGS="-Os -ffunction-sections -fdata-sections -fno-pie"
make -C mbedtls-3.6.7 -j8 lib
cp -r mbedtls-3.6.7/include/{mbedtls,psa} "$prefix/include/"
cp mbedtls-3.6.7/library/*.a "$prefix/lib/"
export LDFLAGS="-static -no-pie -Wl,--gc-sections,--build-id=none,-z,noexecstack"
cd curl-8.24.0
PKG_CONFIG=/bin/false ./configure \
    --prefix="$prefix" \
    --disable-shared \
    --enable-static \
    --with-mbedtls="$prefix" \
    --without-ca-bundle \
    --without-ca-path \
    --with-ca-embed="$root/cacert-2026-12-03.pem" \
    --without-libpsl \
    --without-zlib \
    --without-zstd \
    --without-brotli \
    --without-libidn2 \
    --without-nghttp2 \
    --without-libssh2 \
    --disable-threaded-resolver \
    --disable-ares \
    --disable-ipv6 \
    --disable-unix-sockets \
    --disable-manual \
    --disable-docs \
    --disable-ftp \
    --disable-file \
    --disable-ipfs \
    --disable-ldap \
    --disable-ldaps \
    --disable-rtsp \
    --disable-dict \
    --disable-telnet \
    --disable-tftp \
    --disable-pop3 \
    --disable-imap \
    --disable-smtp \
    --disable-gopher \
    --disable-mqtt \
    --disable-websockets
make -j8
strip -o "$root/curl" src/curl
readelf -h "$root/curl" | grep -q 'Type: *EXEC'
if readelf -l "$root/curl" | grep -w INTERP; then exit 1; fi
mv -fT "$root/curl" "$out/curl"
