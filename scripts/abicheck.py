#!/usr/bin/env python3
"""Gate a rebuilt kernel against every stock module of one firmware.

usage: abicheck.py Module.symvers OWN_BUILT_MODULE.ko SIGNING_DER VENDOR_BOOT_DIR VENDOR_DLKM_DIR SYSTEM_DLKM_DIR

Fails (exit 1) on anything that would stop a stock module from loading:
duplicate exports, CRC mismatches, unresolved imports, vermagic mismatch, or a
system_dlkm module not signed by the trusted stock key (MODULE_SIG_PROTECT).
"""
import os
import struct
import sys

SIG_MAGIC = b"~Module signature appended~\n"


def elf_sections(data):
    if data[:4] != b"\x7fELF" or data[4] != 2:
        raise ValueError("not ELF64")
    shoff = struct.unpack_from("<Q", data, 0x28)[0]
    shentsize, shnum, shstrndx = struct.unpack_from("<HHH", data, 0x3A)
    raw = []
    for i in range(shnum):
        o = shoff + i * shentsize
        name, _t, _f, _a, off, size = struct.unpack_from("<IIQQQQ", data, o)
        raw.append((name, off, size))
    strtab = raw[shstrndx][1]
    out = {}
    for name, off, size in raw:
        end = data.index(b"\0", strtab + name)
        out[data[strtab + name:end].decode()] = (off, size)
    return out


def module_info(path):
    data = open(path, "rb").read()
    secs = elf_sections(data)
    exports = set()
    if "__ksymtab_strings" in secs:
        off, size = secs["__ksymtab_strings"]
        exports = {s.decode() for s in data[off:off + size].split(b"\0") if s}
    imports = {}
    if "__versions" in secs:
        off, size = secs["__versions"]
        for i in range(off, off + size, 64):
            crc = struct.unpack_from("<Q", data, i)[0] & 0xFFFFFFFF
            imports[data[i + 8:i + 64].split(b"\0")[0].decode()] = crc
    vermagic = None
    if ".modinfo" in secs:
        off, size = secs[".modinfo"]
        for kv in data[off:off + size].split(b"\0"):
            if kv.startswith(b"vermagic="):
                vermagic = kv[9:].decode()
    sig = None
    if data.endswith(SIG_MAGIC):
        sig_len = struct.unpack_from(">I", data, len(data) - len(SIG_MAGIC) - 4)[0]
        end = len(data) - len(SIG_MAGIC) - 12
        sig = data[end - sig_len:end]
    return exports, imports, vermagic, sig


def der_serial(cert):
    def hdr(b, i):
        length = b[i + 1]
        if length < 0x80:
            return i + 2, length
        n = length & 0x7F
        return i + 2 + n, int.from_bytes(b[i + 2:i + 2 + n], "big")
    i, _ = hdr(cert, 0)          # Certificate SEQUENCE
    i, _ = hdr(cert, i)          # tbsCertificate SEQUENCE
    if cert[i] == 0xA0:          # [0] version
        j, n = hdr(cert, i)
        i = j + n
    assert cert[i] == 0x02
    j, n = hdr(cert, i)
    return cert[i:j + n]          # full INTEGER TLV


def main(symvers, own_module, signing_der, *dirs):
    # With MODVERSIONS the kernel ignores the release word of vermagic and
    # compares only the rest (SMP preempt mod_unload modversions aarch64).
    own_vermagic = module_info(own_module)[2]
    release = own_vermagic.split()[0]
    own_flags = own_vermagic.split()[1:]
    builtin = {}
    for line in open(symvers):
        p = line.rstrip("\n").split("\t")
        if len(p) >= 3 and p[2] == "vmlinux":
            builtin[p[1]] = int(p[0], 16)
    serial = der_serial(open(signing_der, "rb").read())

    mods = {}
    for d in dirs:
        for root, _dirs, files in os.walk(d):
            for f in files:
                if f.endswith(".ko"):
                    mods[os.path.join(root, f)] = (d,) + module_info(os.path.join(root, f))
    exported_by = {}
    for path, (_d, exp, _i, _v, _s) in mods.items():
        for s in exp:
            exported_by.setdefault(s, []).append(path)

    errors = []
    for s, paths in exported_by.items():
        if s in builtin:
            errors.append(f"duplicate export {s}: built-in and {os.path.basename(paths[0])}")
    for path, (d, exp, imp, vermagic, sig) in mods.items():
        name = os.path.relpath(path, d)
        for s, crc in imp.items():
            if s == "module_layout":
                continue
            if s in builtin:
                if builtin[s] != crc:
                    errors.append(f"CRC mismatch {name}: {s}")
            elif s not in exported_by:
                errors.append(f"unresolved {name}: {s}")
        if vermagic is None:
            errors.append(f"no vermagic in {name}")
        elif vermagic.split()[1:] != own_flags:
            errors.append(f"vermagic {name}: '{vermagic}' vs kernel '{own_vermagic}'")
        if d == dirs[-1] and exp:
            if sig is None or serial not in sig:
                errors.append(f"system_dlkm module {name} not signed by the trusted stock key")

    counts = {d: sum(1 for v in mods.values() if v[0] == d) for d in dirs}
    print(f"release={release} builtin_exports={len(builtin)} modules={counts}")
    if errors:
        print(f"ABI CHECK FAILED: {len(errors)} problems")
        for e in sorted(set(errors))[:200]:
            print("  " + e)
        sys.exit(1)
    if min(counts.values()) == 0:
        print("ABI CHECK FAILED: a module set is empty")
        sys.exit(1)
    print("ABI CHECK PASSED")


if __name__ == "__main__":
    main(*sys.argv[1:])
