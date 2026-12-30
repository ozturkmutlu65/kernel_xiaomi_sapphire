#!/bin/bash
# sudo olmadan gereken araclari (pahole, depmod, cpio, fakeroot) ~/ubports/tools altina kurar.
#   source ubports/get-tools.sh
_ut_tools() {
	local dir base pkgs=() t
	dir=$(realpath -m "$(dirname "${BASH_SOURCE[0]}")/../../tools")
	export PATH=$dir/bin:$PATH:/sbin:/usr/sbin
	command -v pahole >/dev/null || pkgs+=(pahole dwarves libbpf1 libbpf0 libdw1t64 libdw1 libelf1t64 libelf1)
	command -v depmod >/dev/null || pkgs+=(kmod libkmod2)
	command -v cpio >/dev/null || pkgs+=(cpio)
	command -v fakeroot >/dev/null || pkgs+=(fakeroot libfakeroot)
	if [ ${#pkgs[@]} -gt 0 ]; then
		mkdir -p "$dir/deb" "$dir/root" "$dir/bin"
		# Her dagitimda hepsi yok (libbpf0/libbpf1 gibi): bulunan iner
		for t in "${pkgs[@]}"; do (cd "$dir/deb" && apt-get download "$t" >/dev/null 2>&1); done
		for t in "$dir"/deb/*.deb; do [ -f "$t" ] && dpkg -x "$t" "$dir/root"; done
		for t in pahole depmod cpio; do
			command -v $t >/dev/null && continue
			base=$(find "$dir/root" -name $t \( -type f -o -type l \) -path '*bin/*' | head -1)
			[ -n "$base" ] || continue
			# exec -a: kmod, depmod olarak cagrildigini adindan anlar
			printf '#!/bin/bash\nLD_LIBRARY_PATH=%q:%q exec -a %s %q "$@"\n' \
				"$dir/root/usr/lib/x86_64-linux-gnu" "$dir/root/lib/x86_64-linux-gnu" $t "$(realpath "$base")" >"$dir/bin/$t"
			chmod +x "$dir/bin/$t"
		done
		if ! command -v fakeroot >/dev/null; then
			base=$(find "$dir/root" -name fakeroot-sysv -path '*bin/*' | head -1)
			t=$(find "$dir/root" -name libfakeroot-sysv.so | head -1)
			if [ -n "$base" ] && [ -n "$t" ]; then
				printf '#!/bin/bash\nexec %q --lib %q --faked %q "$@"\n' "$base" "$t" "$dir/root/usr/bin/faked-sysv" >"$dir/bin/fakeroot"
				chmod +x "$dir/bin/fakeroot"
			fi
		fi
	fi
	hash -r
	for t in pahole depmod cpio fakeroot; do
		if command -v $t >/dev/null; then echo "$t: $(command -v $t) $([ $t = pahole ] && pahole --version)"
		else echo "$t: YOK"; fi
	done
}
_ut_tools
unset -f _ut_tools
