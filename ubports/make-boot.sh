#!/bin/bash
# Derlenmis kernel'den Ubuntu Touch boot imajlarini uretir.
#
#   ./make-boot.sh test    ilk deneme: moduller yuklenir, USB'den telnet acilir ve durur.
#                          userdata ve super'e dokunmaz.
#   ./make-boot.sh         normal acilis: rootfs'i system bolumunden baslatir
#
# KERNEL_OUT: kernel derleme klasoru (varsayilan ../../out)
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
KERNEL_OUT=$(realpath "${KERNEL_OUT:-$HERE/../../out}")
WORK=${WORK:-$(realpath -m "$HERE/../../boot-work")}
IMG=${IMG:-$(realpath -m "$HERE/../../images")}
MODE=${1:-normal}
INITRD_URL=https://github.com/halium/initramfs-tools-halium/releases/download/dynparts/initrd.img-touch-arm64
INITRD_SHA=da1073d025e3ffca88b70463841509260e364771ce0733ed76a0b6eaf7eedc8e
die() { echo "HATA: $*" >&2; exit 1; }

source "$HERE/deviceinfo"
case $MODE in
	test) deviceinfo_kernel_vendor_cmdline+=" halium.break=modules" ;;
	normal) ;;
	*) die "bilinmeyen kip: $MODE (test ya da bos)" ;;
esac

for t in python3 git curl cpio gzip patch depmod; do
	command -v $t >/dev/null || [ -x /sbin/$t ] || die "$t yok (apt install python3 git curl cpio gzip patch kmod)"
done
PATH=$PATH:/sbin:/usr/sbin
KERNEL=$KERNEL_OUT/arch/arm64/boot/Image
[ -f "$KERNEL" ] || die "$KERNEL yok, once kernel'i derle"
SYMVERS=$KERNEL_OUT/vmlinux.symvers
[ -f "$SYMVERS" ] || SYMVERS=$KERNEL_OUT/Module.symvers
[ -f "$SYMVERS" ] || die "vmlinux.symvers yok, kernel derlemesi yarim kalmis"

mkdir -p "$WORK" "$IMG"
[ -d "$WORK/prebuilt" ] || git clone -q --depth 1 -b lineage-20 \
	https://github.com/ozturkmutlu65/device_xiaomi_sapphire-kernel "$WORK/prebuilt"
[ -d "$WORK/mkbootimg" ] || git clone -q --depth 1 -b lineage-20.0 \
	https://github.com/LineageOS/android_system_tools_mkbootimg "$WORK/mkbootimg"
if ! echo "$INITRD_SHA  $WORK/initrd.img" | sha256sum -c --status 2>/dev/null; then
	curl -fsSL -o "$WORK/initrd.img" "$INITRD_URL"
	echo "$INITRD_SHA  $WORK/initrd.img" | sha256sum -c --status ||
		die "Halium initrd'si degismis, initrd-sapphire.patch yeniden kontrol edilmeli"
fi

echo "== Modul uyumu"
python3 "$HERE/check-modules.py" "$SYMVERS" "$WORK"/prebuilt/{vendor_ramdisk,vendor_dlkm,system_dlkm} ||
	die "bu kernel hazir modulleri yukleyemez. pahole kurulu mu? (apt install dwarves, sonra kernel'i bastan derle)"

pack() { (cd "$1" && find . | LC_ALL=C sort | cpio -o -H newc -R 0:0 --quiet | gzip -9n) >"$2"; }

echo "== Ramdisk'ler"
rm -rf "$WORK/initrd" "$WORK/vendor"
mkdir -p "$WORK/initrd" "$WORK/vendor/lib/modules/5.15.0"
(cd "$WORK/initrd" && gzip -dc ../initrd.img | cpio -id --quiet --no-absolute-filenames)
patch -s -p1 -d "$WORK/initrd" <"$HERE/initrd-sapphire.patch"
# Modulleri udev degil, sirasiyla modules.load yuklesin
mkdir -p "$WORK/initrd/etc/udev/rules.d"
: >"$WORK/initrd/etc/udev/rules.d/80-drivers.rules"
pack "$WORK/initrd" "$WORK/ramdisk.gz"

# kmod modules.dep.bin ister, Android'de yalniz metin hali var
M=$WORK/vendor/lib/modules
cp "$WORK"/prebuilt/vendor_ramdisk/*.ko "$M/5.15.0/"
depmod -b "$WORK/vendor" 5.15.0 2>/dev/null
[ -s "$M/5.15.0/modules.dep.bin" ] || die "depmod modules.dep.bin uretmedi"
mv "$M"/5.15.0/* "$M/" && rmdir "$M/5.15.0"
# Recovery listesi USB ve ekran modullerini de icerir
awk '!seen[$0]++' "$WORK/prebuilt/vendor_ramdisk/modules.load.recovery" >"$M/modules.load"
cp "$M/modules.load" "$M/modules.load.recovery"
cp "$WORK/prebuilt/vendor_ramdisk/modules.blocklist" "$M/"
pack "$WORK/vendor" "$WORK/vendor-ramdisk.gz"

LC_ALL=C; export LC_ALL
cat "$WORK"/prebuilt/dtbs/*.dtb >"$WORK/dtb"

echo "== Imajlar ($MODE)"
MK="python3 $WORK/mkbootimg/mkbootimg.py --header_version 4"
OS="--os_version $deviceinfo_bootimg_os_version --os_patch_level $deviceinfo_bootimg_os_patch_level"
$MK $OS --kernel "$KERNEL" -o "$IMG/boot.img"
$MK $OS --ramdisk "$WORK/ramdisk.gz" -o "$IMG/init_boot.img"
$MK --base $deviceinfo_flash_offset_base --pagesize $deviceinfo_flash_pagesize \
	--kernel_offset $deviceinfo_flash_offset_kernel --ramdisk_offset $deviceinfo_flash_offset_ramdisk \
	--tags_offset $deviceinfo_flash_offset_tags --dtb_offset $deviceinfo_flash_offset_dtb \
	--dtb "$WORK/dtb" --vendor_cmdline "$deviceinfo_kernel_vendor_cmdline" \
	--vendor_bootconfig "$HERE/bootconfig" \
	--ramdisk_type platform --ramdisk_name '' --vendor_ramdisk_fragment "$WORK/vendor-ramdisk.gz" \
	--vendor_boot "$IMG/vendor_boot.img"
cp "$WORK/prebuilt/dtbs/dtbo.img" "$IMG/dtbo.img"

fits() { [ "$(stat -c %s "$IMG/$1")" -le "$2" ] || die "$1 bolume sigmiyor"; }
fits boot.img $deviceinfo_bootimg_partition_size
fits init_boot.img $deviceinfo_init_boot_partition_size
fits vendor_boot.img $deviceinfo_vendor_boot_partition_size
echo "== Hazir: $IMG"
ls -l "$IMG"
