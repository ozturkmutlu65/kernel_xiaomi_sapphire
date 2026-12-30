#!/usr/bin/env python3
"""Hazir modullerin istedigi sembol surumlerini (CRC) kernel'inkilerle karsilastirir.

kullanim: check-modules.py vmlinux.symvers MODUL_KLASORU...
Uyusmazlik ya da eksik sembol varsa 1 ile cikar: o kernel telefonda modul yukleyemez.
"""
import glob, os, struct, sys


def read_module(path):
    d = open(path, 'rb').read()
    shoff, = struct.unpack_from('<Q', d, 0x28)
    size, count, names = struct.unpack_from('<HHH', d, 0x3a)
    secs = [struct.unpack_from('<IIQQQQIIQQ', d, shoff + i * size) for i in range(count)]
    text = lambda base, off: d[base + off:d.index(b'\0', base + off)].decode()
    needs, gives = {}, {}
    for s in secs:
        if text(secs[names][4], s[0]) == '__versions':
            for o in range(s[4], s[4] + s[5], 64):
                needs[d[o + 8:o + 64].split(b'\0')[0].decode()] = struct.unpack_from('<Q', d, o)[0] & 0xffffffff
        if s[1] == 2:  # SHT_SYMTAB
            strtab = secs[s[6]][4]
            for o in range(s[4], s[4] + s[5], 24):
                name, _, _, sec, value, _ = struct.unpack_from('<IBBHQQ', d, o)
                name = text(strtab, name)
                if name.startswith('__crc_'):
                    if sec == 0xfff1:  # SHN_ABS
                        gives[name[6:]] = value & 0xffffffff
                    elif 0 < sec < count:
                        gives[name[6:]] = struct.unpack_from('<I', d, secs[sec][4] + value)[0]
    return needs, gives


kernel = {}
for line in open(sys.argv[1]):
    f = line.split('\t')
    kernel[f[1]] = int(f[0], 16)
mods = {}
for folder in sys.argv[2:]:
    for p in glob.glob(folder + '/**/*.ko', recursive=True):
        mods.setdefault(os.path.basename(p), read_module(p))
known = {}
for _, gives in mods.values():
    known.update(gives)
known.update(kernel)
wrong, missing = {}, {}
for mod, (needs, _) in mods.items():
    for sym, crc in needs.items():
        if sym not in known:
            missing.setdefault(sym, []).append(mod)
        elif known[sym] != crc:
            wrong.setdefault(sym, []).append(mod)
if not mods:
    sys.exit('Hic modul bulunamadi')
print(f'{len(mods)} modul: {len(wrong)} uyusmayan, {len(missing)} eksik sembol')
for title, table in (('uyusmayan', wrong), ('eksik', missing)):
    for sym in sorted(table, key=lambda s: -len(table[s]))[:15]:
        print(f'  {title}: {sym} ({len(table[sym])} modul)')
sys.exit(bool(wrong or missing))
