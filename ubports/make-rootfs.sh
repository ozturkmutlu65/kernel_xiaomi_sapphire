#!/bin/bash
# UBports parcalarini birlestirip system.img uretir. sudo gerekmez (fakeroot + mke2fs -d).
#
#   ./make-rootfs.sh
#
# ROOTFS_DIR (varsayilan ../../rootfs) icinde su iki dosya olmali:
#   ubuntu-touch-android9plus-rootfs-arm64.tar.gz
#   halium_halium_arm64.tar.xz
# Hata ayiklama icin USB uzerinden root SSH acar; yalnizca burada uretilen anahtar kabul edilir.
# Bu imaji baskasina verme, once anahtari cikar.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
DIR=$(realpath "${ROOTFS_DIR:-$HERE/../../rootfs}")
IMG=${IMG:-$(realpath -m "$HERE/../../images")}
KEY=${KEY:-$(realpath -m "$HERE/../../ssh/sapphire-ut")}
die() { echo "HATA: $*" >&2; exit 1; }
PATH=$PATH:/sbin:/usr/sbin

if [ "$(id -u)" -ne 0 ]; then
	command -v fakeroot >/dev/null || die 'fakeroot yok, once "source ubports/get-tools.sh" calistir'
	exec fakeroot -- "$0" "$@"
fi
for t in mke2fs xz tar ssh-keygen; do command -v $t >/dev/null || die "$t yok"; done
source "$HERE/deviceinfo"
UT=$DIR/ubuntu-touch-android9plus-rootfs-arm64.tar.gz
GSI=$DIR/halium_halium_arm64.tar.xz
[ -f "$UT" ] || die "$UT yok"
[ -f "$GSI" ] || die "$GSI yok"

W=$DIR/work
S=$W/system
rm -rf "$W"
mkdir -p "$S" "$IMG" "$(dirname "$KEY")"

echo "== Ubuntu Touch rootfs aciliyor"
tar -xpzf "$UT" --numeric-owner -C "$S"
[ -d "$S/etc" ] && [ -e "$S/usr/sbin/sshd" ] || die "rootfs beklenen yapida degil: $(ls "$S" | head -5 | tr '\n' ' ')"

echo "== Halium 13 Android katmani ekleniyor"
xz -dc -T0 "$GSI" | tar -xpf - --numeric-owner --exclude='partitions*' -C "$W"
A=$S/var/lib/lxc/android
[ ! -e "$A/system.img" ] || mv "$A/system.img" "$A/android-rootfs.img"
[ -s "$A/android-rootfs.img" ] || die "Halium arsivinde Android imaji yok"

echo "== Sapphire ayarlari"
(cd "$HERE/overlay/system" && find . -type f) | while read -r f; do
	install -D -m 644 -o 0 -g 0 "$HERE/overlay/system/$f" "$S/$f"
done
mkdir -p "$S/etc/system-image/config.d"
cat >"$S/etc/system-image/channel.ini" <<EOT
[service]
base: system-image.ubports.com
http_port: 80
https_port: 443
channel: $deviceinfo_ubuntu_touch_release/arm64/android9plus/daily
device: $deviceinfo_codename
EOT
ln -sf ../client.ini "$S/etc/system-image/config.d/00_default.ini"
ln -sf ../channel.ini "$S/etc/system-image/config.d/01_channel.ini"

echo "== USB uzerinden SSH"
[ -f "$KEY" ] || ssh-keygen -q -t ed25519 -N '' -C sapphire-ut -f "$KEY"
rm -f "$S/etc/ssh/sshd_not_to_be_run"
install -d -m 700 -o 0 -g 0 "$S/root/.ssh"
install -m 600 -o 0 -g 0 "$KEY.pub" "$S/root/.ssh/authorized_keys"
mkdir -p "$S/etc/ssh/sshd_config.d" "$S/etc/systemd/system/ssh.service.d" \
	"$S/etc/systemd/system/multi-user.target.wants" "$S/etc/usb-moded"
echo 'PermitRootLogin prohibit-password' >"$S/etc/ssh/sshd_config.d/99-sapphire-debug.conf"
printf '%s\n' '[Unit]' 'ConditionPathExists=' '[Service]' 'ExecStartPre=' \
	'ExecStartPre=/usr/bin/ssh-keygen -A' 'ExecStartPre=/usr/sbin/sshd -t' \
	>"$S/etc/systemd/system/ssh.service.d/99-sapphire-debug.conf"
ln -sf /lib/systemd/system/ssh.service "$S/etc/systemd/system/multi-user.target.wants/ssh.service"
printf '[usbmode]\nmode=developer_mode\n' >"$S/etc/usb-moded/99-sapphire-debug.ini"
# sshd ilk acilista yazilabilir /etc beklemesin
ls "$S"/etc/ssh/ssh_host_*_key >/dev/null 2>&1 || ssh-keygen -q -A -f "$S"
chmod 755 "$S"

used=$(du -sm --apparent-size "$S" | cut -f1)
size=${deviceinfo_system_partition_size%M}
echo "== Imaj yaziliyor (icerik $used MB, imaj $size MB)"
[ $((used + 250)) -le "$size" ] || die "icerik $size MB'lik imaja sigmiyor"
rm -f "$W/raw.img" "$IMG/system.img"
mke2fs -q -t ext4 -O '^metadata_csum' -b "$deviceinfo_rootfs_image_sector_size" -L ubuntu \
	-d "$S" "$W/raw.img" "${size}M"
SIMG=$(command -v img2simg || ls -d "$HOME"/{rising,evo,arrow}/out/host/linux-x86/bin/img2simg 2>/dev/null | head -1 || true)
if [ -n "$SIMG" ]; then
	"$SIMG" "$W/raw.img" "$IMG/system.img"
else
	mv "$W/raw.img" "$IMG/system.img"
fi
rm -rf "$W"
echo "== Hazir"
ls -lh "$IMG/system.img"
echo "SSH anahtari: $KEY (gizli tut)"
