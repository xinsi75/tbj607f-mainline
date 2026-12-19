#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# Build a minimal aarch64 initramfs (newc cpio, gzip) for the TB-J607F boot.img.
# Usage: ci/mkinitramfs.sh <kernel-src-dir> <cache-dir> <out-dir>
set -euo pipefail

K=${1:?kernel source dir}
CACHE=${2:?cache dir}
OUT=${3:?out dir}
BB_VER=${BUSYBOX_VERSION:-1.36.1}
BB="$CACHE/busybox-$BB_VER"
TARBALL="$CACHE/busybox-$BB_VER.tar.bz2"

echo "=== busybox $BB_VER (static aarch64) ==="
if [ ! -s "$TARBALL" ]; then
    curl -fL --retry 3 --retry-delay 5 \
        -o "$TARBALL" "https://busybox.net/downloads/busybox-$BB_VER.tar.bz2"
fi
rm -rf "$BB"
tar -xjf "$TARBALL" -C "$CACHE"
make -C "$BB" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- defconfig
# Kernel's scripts/config works on any Kconfig-style .config (busybox uses the same one).
"$K/scripts/config" --file "$BB/.config" --enable CONFIG_STATIC
# busybox 1.36.1 networking/tc.c references TCA_CBQ_* constants removed from
# modern linux-libc-dev headers; we do not need the tc applet in the initramfs.
"$K/scripts/config" --file "$BB/.config" --disable CONFIG_TC
for s in CONFIG_BLKID CONFIG_SWITCH_ROOT CONFIG_GETTY CONFIG_MOUNT CONFIG_ASH; do
    "$K/scripts/config" --file "$BB/.config" --enable "$s" >/dev/null 2>&1 || true
done
make -C "$BB" -j"$(nproc)" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu-
file "$BB/busybox"
aarch64-linux-gnu-strip "$BB/busybox" 2>/dev/null || true

echo "=== assemble initramfs tree ==="
ROOT="$OUT/initramfs-root"
rm -rf "$ROOT"
mkdir -p "$ROOT"/{bin,dev,etc,lib/firmware,mnt,newroot,proc,run,sbin,sys,tmp,usr/bin,usr/sbin}
cp "$BB/busybox" "$ROOT/bin/busybox"
chmod 755 "$ROOT/bin/busybox"
# The busybox binary is aarch64; create applet symlinks on the host (do NOT exec it).
for a in sh ash mount umount switch_root getty blkid basename cat echo ls mkdir \
         sleep dmesg grep awk sed cut printf test true false reboot poweroff \
         insmod modprobe find xargs hexdump od; do
    ln -s busybox "$ROOT/bin/$a"
done
cp ci/initramfs/init "$ROOT/init"
chmod 755 "$ROOT/init"
printf '#!/bin/busybox sh\nexec /bin/busybox sh\n' > "$ROOT/etc/profile" 2>/dev/null || true

# Optional vendor firmware bundle (draft-release asset, never committed to git).
if [ -f stock/firmware.tar.gz ]; then
    echo "bundling stock/firmware.tar.gz into /lib/firmware"
    tar -xzf stock/firmware.tar.gz -C "$ROOT/lib/firmware"
fi

echo "=== pack cpio.gz ==="
mkdir -p "$OUT"
(
    cd "$ROOT"
    find . -print0 | cpio --null -ov --format=newc --quiet
) | gzip -9 > "$OUT/initramfs.cpio.gz"

echo "=== verify /init first line (manifest.py requires an init entry) ==="
python3 - "$OUT/initramfs.cpio.gz" <<'PY'
import gzip, sys
sys.path.insert(0, 'tools')
import bootimg_lib as L
b = gzip.decompress(open(sys.argv[1], 'rb').read())
names = [n for n, _, _ in L.iter_newc(b)]
assert 'init' in [n.lstrip('./') for n in names], 'no /init in cpio'
print('/init first line =', L.ramdisk_init_first_line(b).__repr__())
print('cpio entries =', len(names))
PY
ls -lh "$OUT/initramfs.cpio.gz"
