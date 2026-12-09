#!/usr/bin/env bash
# Assemble the FreeBSD package: a relocatable directory + tarball holding
# `quill` and every library it needs from pkg (docs/decisions/freebsd-ci.md).
# A FreeBSD analogue of scripts/linux-package.sh, one slice thinner: the call
# library (tgcalls), FFmpeg/libquillvideo and the web view helper are not
# built on FreeBSD yet, so the package ships the binary and the libraries
# pkg provides (TDLib, ALSA, libxkbcommon and whatever else /usr/local owns).
#
#   quill-freebsd-<arch>/
#     quill                      RUNPATH $ORIGIN/lib
#     lib/libtdjson.so           RUNPATH $ORIGIN  (FreeBSD pkg tdlib, the pinned version)
#     lib/…                      every other /usr/local library the binary or an
#                                already-bundled library needs (alsa-lib,
#                                libxkbcommon, port OpenSSL if linked; base
#                                system libraries are NOT copied — every
#                                FreeBSD install has them)
#     share/applications/org.shinycake.quill.desktop, share/icons/hicolor/<size>/apps/quill.png
#     install.sh, README.txt     (scripts/linux-install.sh is the installer here too:
#                                bash and core utilities only, nothing Linux-specific)
#     LICENSE, THIRD_PARTY.md, THIRD_PARTY_LICENSES.md, licenses/  (scripts/stage-licenses.sh
#                                plus tdlib's pkg license in licenses/tdlib/)
#
# Inputs (env, all optional):
#   QUILL_BIN            release binary     (default target/release/quill)
#   QUILL_TDJSON_PATH    libtdjson.so       (default /usr/local/lib/libtdjson.so, the pkg file)
#   OUT                  output directory   (default dist/freebsd)
# Requires (pkg): bash patchelf tdlib alsa-lib libxkbcommon; base gives readelf, ldd, tar, sha256.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
[[ "$(uname -s)" == FreeBSD ]] || { echo "error: freebsd-package.sh must run on FreeBSD" >&2; exit 2; }
for tool in patchelf readelf ldd tar sha256; do
  command -v "$tool" >/dev/null || { echo "error: missing required tool: $tool" >&2; exit 2; }
done

BIN="${QUILL_BIN:-target/release/quill}"
TDJSON="${QUILL_TDJSON_PATH:-/usr/local/lib/libtdjson.so}"
OUT="${OUT:-dist/freebsd}"
for f in "$BIN" "$TDJSON"; do
  [[ -f "$f" ]] || { echo "error: missing input $f" >&2; exit 2; }
done

# The pkg tdlib must be the version src/pins.rs pins (TDLIB_CMAKE_VERSION).
# A mismatch means this VM read the quarterly repo, whose tdlib lags behind —
# the package would ship a schema Quill did not compile against.
want="$(sed -n 's/^pub const TDLIB_CMAKE_VERSION: &str = "\(.*\)";$/\1/p' src/pins.rs)"
[[ -n "$want" ]] || { echo "error: no TDLIB_CMAKE_VERSION in src/pins.rs" >&2; exit 2; }
got="$(pkg query '%v' tdlib 2>/dev/null || true)"
if [[ -z "$got" ]]; then
  echo "error: tdlib is not installed (pkg install tdlib; the latest repo, not quarterly)" >&2
  exit 2
fi
if [[ "${got%%_*}" != "$want" ]]; then
  echo "error: pkg tdlib is $got, Quill pins $want — point pkg at FreeBSD:15:latest and rerun" >&2
  exit 2
fi

NAME="$("$BIN" --release-asset-name)"
[[ "$NAME" =~ ^quill-freebsd-(x86_64|aarch64)$ ]] || { echo "error: unexpected asset name $NAME" >&2; exit 2; }
PKG="$OUT/$NAME"
TARBALL="$OUT/$NAME-bundle.tar.gz"

rm -rf "$PKG" "$TARBALL" "$TARBALL.sha256"
mkdir -p "$PKG/lib" "$PKG/share/applications" "$PKG/share/icons/hicolor"

install -m 755 "$BIN" "$PKG/quill"
# cp -L: the pkg file is a symlink chain (libtdjson.so → …so.1.8.71); ship the
# real file under the name the loader opens.
install -m 755 "$(readlink -f "$TDJSON")" "$PKG/lib/libtdjson.so"
patchelf --set-rpath '$ORIGIN/lib' "$PKG/quill"

# Everything the binary (and then each bundled library) needs from /usr/local
# joins the package; base system libraries stay on the system. The loop
# converges: once a dependency is in lib/, the binary's $ORIGIN/lib RUNPATH
# makes ldd resolve it there instead of /usr/local, so no library is walked
# twice.
vendor_local() {
  local changed=1 lib dep path
  while (( changed )); do
    changed=0
    for lib in "$PKG"/quill "$PKG"/lib/*.so*; do
      while read -r dep path; do
        [[ -n "$dep" && -n "$path" ]] || continue
        case "$path" in
          /usr/local/*)
            if [[ ! -e "$PKG/lib/$dep" ]]; then
              install -m 755 "$(readlink -f "$path")" "$PKG/lib/$dep"
              changed=1
            fi ;;
        esac
      done < <(env -u LD_LIBRARY_PATH ldd "$lib" 2>/dev/null | awk '$2 == "=>" {print $1, $3}')
    done
  done
}
vendor_local

# A RUNPATH per library keeps their own dependencies inside the package.
for lib in "$PKG"/lib/*.so*; do
  patchelf --set-rpath '$ORIGIN' "$lib"
done

# The linker must never resolve a /usr/local library outside the package:
# quill's and tdjson's RUNPATHs are what make the tarball relocatable, and a
# machine without alsa-lib or libxkbcommon in /usr/local still runs it.
for f in "$PKG/quill" "$PKG/lib/libtdjson.so"; do
  readelf -d "$f" 2>/dev/null | grep -iq runpath || {
    echo "error: no RUNPATH on ${f#"$PKG"/}" >&2; exit 2;
  }
  readelf -d "$f" 2>/dev/null | grep -i 'runpath' | grep -q '\$ORIGIN' || {
    echo "error: RUNPATH on ${f#"$PKG"/} is not \$ORIGIN-based" >&2; exit 2;
  }
done

install -m 644 assets/org.shinycake.quill.desktop "$PKG/share/applications/org.shinycake.quill.desktop"
for icon in assets/icons/hicolor/*/apps/quill.png; do
  size="$(basename "$(dirname "$(dirname "$icon")")")"
  install -D -m 644 "$icon" "$PKG/share/icons/hicolor/$size/apps/quill.png"
done
install -m 755 scripts/linux-install.sh "$PKG/install.sh"
install -m 644 scripts/freebsd-package-README.txt "$PKG/README.txt"
bash scripts/stage-licenses.sh "$PKG"
# tdjson ships from the pkg; its license text travels with the package.
mkdir -p "$PKG/licenses/tdlib"
cp -R /usr/local/share/licenses/tdlib-"$got"/* "$PKG/licenses/tdlib/" 2>/dev/null \
  || cp -R /usr/local/share/licenses/tdlib*/* "$PKG/licenses/tdlib/"
chmod -R u=rwX,go=rX "$PKG/licenses/tdlib"

tar -C "$OUT" --owner=0 --group=0 --numeric-owner -czf "$TARBALL" "$NAME"
# The .sha256 line matches the Linux package's format (sha256sum output), so
# release tooling reads both the same way; base sha256(1) prints only the hex.
printf '%s  %s\n' "$(sha256 -q "$TARBALL")" "$(basename "$TARBALL")" > "$TARBALL.sha256"
echo "Packaged $TARBALL ($(du -h "$TARBALL" | cut -f1))"
