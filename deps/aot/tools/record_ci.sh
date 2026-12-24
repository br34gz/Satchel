#!/bin/bash
# [Satchel] Record the AOJIT images on a build machine.
#
# The images (the ARM64 JIT's translations of the programs the Linux system
# runs most, recorded ahead of time) are too large for git, so a fresh clone
# builds an app with none and everything in it is emulated instruction by
# instruction. This script makes them again from what is in the repository:
#
#   1. builds the recorder, a command-line ish with the JIT, from deps/ish
#      (the same commit the app's libish is built from, so the abi matches);
#   2. unpacks the app's own rootfs and installs what the workloads need;
#   3. runs each training workload once per image and turns the recording
#      into aot_<name>.S, then assembles it for iOS;
#   4. leaves deps/aot-prebuilt/libish_aot.a for the app build to pick up.
#
# One image failing is not an error: it is left out and reported. Usage:
#   deps/aot/tools/record_ci.sh [image...]     (default: all below)
#   WORK=<dir> scratch, JOBS=<n> rootfs copies recording at once (default 3)
set -uo pipefail
# [Satchel] deps/build_ish.sh gates run-time translation on this; the recorder needs it.
export ISH_JIT_LIVE=1

REPO="$(cd "$(dirname "$0")/../../.." && pwd)"
ISH="$REPO/deps/ish"
WORK="${WORK:-${RUNNER_TEMP:-/tmp}/aot-rec}"
case "$WORK" in /*/*) ;; *) echo "WORK must be a folder at least two levels down: $WORK" >&2; exit 1 ;; esac
OUT="$REPO/deps/aot"
OBJ="$OUT/.build"
PREBUILT="$REPO/deps/aot-prebuilt"
JOBS="${JOBS:-3}"
GUEST="$ISH/benchmark/aojit/guest"
MIN_IOS="14.0"

say() { echo; echo "==> $*"; }
fail() { echo "❌ $*" >&2; exit 1; }
# Run a command with a time limit in seconds (macOS has no timeout(1)).
lim() { perl -e 'alarm shift; exec @ARGV' "$@"; }

# name | substring of the module's file | workload under /tmp/aojit
# Image n goes to rootfs copy (n - 1) mod JOBS. crypto (5th) and ssl (8th)
# share a workload that listens on fixed ports, so with 3 copies they must
# stay on the same one and run one after the other.
IMAGES="
musl|ld-musl|shell/musl_train.sh
busybox|/bin/busybox|busybox/busybox_train.sh
python|libpython3.12|py/python_train.sh
zlib|libz.so|zlib/zlib_train.sh
crypto|libcrypto.so|net/tls_train.sh
node|/usr/bin/node|node/node_train.sh
sqlite|libsqlite3.so|net/sqlite_train.sh
ssl|libssl.so|net/tls_train.sh
pcre2|libpcre2-8.so|minis/pcre_train.sh
numpy|_multiarray_umath|doc/numpy_train.sh
imaging|PIL/_imaging.cpython|pil/pil_train.sh
jpeg|libjpeg.so|pil/pil_train.sh
webp|libwebp.so|pil/pil_train.sh
pyjson|lib-dynload/_json.cpython-312|pyext/pyext_train.sh
pyhashlib|lib-dynload/_hashlib.cpython-312|pyext/pyext_train.sh
pystruct|lib-dynload/_struct.cpython-312|pyext/pyext_train.sh
pydatetime|lib-dynload/_datetime.cpython-312|pyext/pyext_train.sh
pybinascii|lib-dynload/binascii.cpython-312|pyext/pyext_train.sh
pymath|lib-dynload/math.cpython-312|pyext/pyext_train.sh
pyzlib|lib-dynload/zlib.cpython-312|pyext/pyext_train.sh
pysocket|lib-dynload/_socket.cpython-312|pyext/pyext_train.sh
pyselect|lib-dynload/select.cpython-312|pyext/pyext_train.sh
pyblake2|lib-dynload/_blake2.cpython-312|pyext/pyext_train.sh
"
WANT="$*"

mkdir -p "$WORK" "$OBJ" "$PREBUILT"
REC="$WORK/ish-rec"
MASTER="$WORK/master"
ROOT="$MASTER/alpine-rootfs"
I="$REC/ish"
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
SUMMARY="$PREBUILT/summary.txt"
: > "$SUMMARY"

say "🔧 recorder: command-line ish from deps/ish $(git -C "$ISH" rev-parse --short HEAD)"
if [ ! -x "$I" ]; then
    # deps/ish uses a call that only the macOS 26 SDK names without "_np".
    # On an older Mac, point it at the name that SDK has.
    EXTRA=()
    if [ "$(sw_vers -productVersion | cut -d. -f1)" -lt 26 ]; then
        EXTRA=(-Dc_args=-Dposix_spawn_file_actions_addchdir=posix_spawn_file_actions_addchdir_np)
    fi
    meson setup "$REC" "$ISH" -Dguest_arch=arm64 -Dengine=asbestos -Dkernel=ish -Djit=true \
        -Db_ndebug=true --buildtype=release ${EXTRA[@]+"${EXTRA[@]}"} > "$WORK/meson.log" 2>&1 || { tail -40 "$WORK/meson.log"; fail "meson setup"; }
    ninja -C "$REC" > "$WORK/ninja.log" 2>&1 || ninja -C "$REC" >> "$WORK/ninja.log" 2>&1 \
        || { grep -n "error" "$WORK/ninja.log" | head -30; tail -40 "$WORK/ninja.log"; fail "recorder build"; }
fi
ls -la "$I"

say "📦 the app's rootfs + what the workloads need"
[ -f "$REPO/deps/resources/alpine-rootfs.zip" ] || fail "deps/resources/alpine-rootfs.zip is missing (build the app once first)"
[ ! -e "$MASTER" ] || fail "$MASTER already exists: start from an empty WORK folder"
mkdir -p "$MASTER"
unzip -q "$REPO/deps/resources/alpine-rootfs.zip" -d "$MASTER"
[ -d "$ROOT/data" ] || fail "unexpected rootfs layout: $(ls "$MASTER")"
# Run a shell command in the guest of rootfs $1, without ish's network notes.
g() { "$I" -f "$1" /bin/sh -c "$2" 2>&1 | { grep -v '^NETDIAG' || true; }; }

lim 120 "$I" -f "$ROOT" /bin/sh -c 'uname -m; cat /etc/alpine-release' 2>&1 | grep -v '^NETDIAG' || fail "the recorder cannot run the rootfs"
ABI=$(ISH_JIT_PIC=1 lim 120 "$I" -f "$ROOT" /bin/sh -c 'grep -o "abi [0-9a-f]*" /proc/ish/jit' 2>/dev/null | awk '{print $2}')
[ -n "$ABI" ] || { ISH_JIT_PIC=1 lim 120 "$I" -f "$ROOT" /bin/sh -c 'cat /proc/ish/jit' 2>&1 | head -20; fail "could not read the recorder's abi"; }
echo "recorder abi $ABI"
echo "abi $ABI, ish $(git -C "$ISH" rev-parse --short HEAD), recorded $(date -u +%Y-%m-%dT%H:%MZ)" >> "$SUMMARY"

core() { g "$ROOT" 'sha256sum /lib/ld-musl-aarch64.so.1 /bin/busybox /usr/lib/libz.so.1 /usr/lib/libcrypto.so.3 /usr/lib/libssl.so.3 2>/dev/null'; }
core > "$WORK/core_before.txt"
# Never the openssl command-line package: it upgrades libcrypto, and the
# image must match the library the app ships.
PKGS="python3 py3-pip nodejs bzip2 sqlite-libs git py3-numpy py3-pandas py3-matplotlib py3-pillow py3-requests py3-httpx py3-lxml py3-beautifulsoup4 py3-cryptography py3-jwt"
lim 3000 "$I" -f "$ROOT" /bin/sh -c "echo nameserver 8.8.8.8 > /etc/resolv.conf; apk update 2>&1 | tail -2; for p in $PKGS; do apk add \$p > /tmp/apk.log 2>&1 && echo \"ok \$p\" || { echo \"FAILED \$p\"; tail -3 /tmp/apk.log; }; done" 2>&1 | grep -v '^NETDIAG'
core > "$WORK/core_after.txt"
if diff -q "$WORK/core_before.txt" "$WORK/core_after.txt" > /dev/null; then
    echo "core libraries unchanged by the installs ✅" | tee -a "$SUMMARY"
else
    echo "⚠️  installing packages changed a core library, so its image will only partly match the app's rootfs:" | tee -a "$SUMMARY"
    diff "$WORK/core_before.txt" "$WORK/core_after.txt" | tee -a "$SUMMARY" || true
fi
g "$ROOT" 'apk info -v 2>/dev/null | grep -E "^(musl|busybox|zlib|libcrypto3|libssl3|python3|nodejs|sqlite-libs|pcre2|py3-numpy|py3-pillow|git)-[0-9]" | sort | tr "\n" " "' | tee -a "$SUMMARY"
echo >> "$SUMMARY"

say "📂 workloads, their inputs and host-made certificates"
S="$WORK/stage"
mkdir -p "$S/minis"
cp -R "$GUEST/." "$S/"
cp "$ISH/benchmark/aojit/images.json" "$S/"
cp "$REPO"/deps/aot/workloads/* "$S/minis/"
OPENSSL="$(brew --prefix openssl@3 2>/dev/null)/bin/openssl"; [ -x "$OPENSSL" ] || OPENSSL=openssl
( cd "$S/net" 2>/dev/null && {
  "$OPENSSL" req -x509 -newkey rsa:2048 -nodes -keyout rsa.key -out rsa.crt -days 365 -subj /CN=localhost \
      -addext subjectAltName=DNS:localhost,IP:127.0.0.1 2>/dev/null
  "$OPENSSL" req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -keyout ec.key -out ec.crt -days 365 \
      -subj /CN=localhost -addext subjectAltName=DNS:localhost,IP:127.0.0.1 2>/dev/null
  ls rsa.crt ec.crt; } ) || echo "⚠️  certificates not made: the TLS images will be thin"
( cd "$S" && tar cf "$WORK/stage.tar" . )
"$I" -f "$ROOT" /bin/sh -c 'mkdir -p /tmp/aojit && tar xf - -C /tmp/aojit && chown -R root:root /tmp/aojit &&
    cd /tmp/aojit/net && cat /etc/ssl/certs/ca-certificates.crt rsa.crt ec.crt > ca_bundle.pem; ls /tmp/aojit | tr "\n" " "' \
    < "$WORK/stage.tar" 2>&1 | { grep -v '^NETDIAG' || true; }
lim 2400 "$I" -f "$ROOT" /bin/sh /tmp/aojit/setup.sh 2>&1 | { grep -v '^NETDIAG' || true; } | tail -15

say "📼 recording ($JOBS at a time, each on its own copy of the rootfs)"
record_one() {   # name module workload rootfs
    local name=$1 module=$2 workload=$3 root=$4
    local rec="$WORK/rec_$name.jsonl" started=$SECONDS n=0
    ISH_JIT_PIC=1 ISH_JIT_RECORD="$rec" ISH_JIT_RECORD_MOD="$module" \
        lim 2700 "$I" -f "$root" /bin/sh "/tmp/aojit/$workload" > "$WORK/run_$name.log" 2>&1
    [ -f "$rec" ] && n=$(wc -l < "$rec" | tr -d ' ')
    if [ "$n" -lt 20 ]; then
        echo "⚠️  $name: $n translations after $((SECONDS - started))s, left out"; grep -v '^NETDIAG' "$WORK/run_$name.log" | tail -4
        echo "left out: $name ($n translations)" >> "$SUMMARY"
        return 0
    fi
    if ! python3 "$ISH/tools/jit_aot/gen.py" "$rec" "$I" "$root/data" "$OUT/aot_$name.S" --name "$name" > "$WORK/gen_$name.log" 2>&1; then
        echo "⚠️  $name: could not make the image, left out"; tail -6 "$WORK/gen_$name.log"
        echo "left out: $name (image step failed)" >> "$SUMMARY"
        : > "$OUT/aot_$name.S"
        return 0
    fi
    : > "$rec"
    if ! xcrun --sdk iphoneos clang -c -arch arm64 -isysroot "$SDK" "-miphoneos-version-min=$MIN_IOS" \
            -o "$OBJ/aot_$name.o" "$OUT/aot_$name.S" 2> "$WORK/as_$name.log"; then
        echo "⚠️  $name: did not assemble, left out"; head -5 "$WORK/as_$name.log"
        echo "left out: $name (did not assemble)" >> "$SUMMARY"
        mv "$OBJ/aot_$name.o" "$WORK/bad_$name.o" 2>/dev/null
        : > "$OUT/aot_$name.S"
        return 0
    fi
    local line="✅ $name: $n translations, $(du -h "$OUT/aot_$name.S" | cut -f1) source, $(du -h "$OBJ/aot_$name.o" | cut -f1) code, $((SECONDS - started))s"
    echo "$line"; echo "$line" >> "$SUMMARY"
    # The source is not needed once assembled; give the disk back.
    : > "$OUT/aot_$name.S"
}

worker() {   # index
    local k=$1 copy="$WORK/copy$1" i=0
    cp -Rc "$MASTER" "$copy" 2>/dev/null || cp -R "$MASTER" "$copy"
    while IFS='|' read -r name module workload; do
        [ -n "$name" ] || continue
        if [ -n "$WANT" ] && ! echo " $WANT " | grep -q " $name "; then continue; fi
        i=$((i + 1))
        [ $(((i - 1) % JOBS)) -eq "$k" ] || continue
        record_one "$name" "$module" "$workload" "$copy/alpine-rootfs"
    done <<LIST
$IMAGES
LIST
}
k=0
while [ "$k" -lt "$JOBS" ]; do worker "$k" & k=$((k + 1)); done
wait

say "📚 archive"
count=$(ls "$OBJ"/aot_*.o 2>/dev/null | wc -l | tr -d ' ')
[ "$count" -gt 0 ] || fail "no image was recorded"
xcrun libtool -static -o "$PREBUILT/libish_aot.a.new" "$OBJ"/aot_*.o || fail "libtool"
mv -f "$PREBUILT/libish_aot.a.new" "$PREBUILT/libish_aot.a"
echo "$count images, libish_aot.a $(du -h "$PREBUILT/libish_aot.a" | cut -f1)" | tee -a "$SUMMARY"
echo
cat "$SUMMARY"
