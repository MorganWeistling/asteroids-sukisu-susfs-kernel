#!/usr/bin/env python3
"""Replace the kernel in a stock boot v4 image, mirroring magiskboot repack.

usage: mkboot.py STOCK_BOOT KERNEL_GZ OUT
The stock AVB vbmeta blob is kept verbatim after the new payload and the footer
is rewritten to point at it, exactly as magiskboot does.
"""
import struct
import sys

PAGE = 4096


def align(n):
    return (n + PAGE - 1) // PAGE * PAGE


def main(stock_path, kernel_path, out_path):
    stock = open(stock_path, "rb").read()
    kernel = open(kernel_path, "rb").read()
    if stock[:8] != b"ANDROID!":
        raise SystemExit("not an Android boot image")
    if struct.unpack_from("<I", stock, 40)[0] != 4:
        raise SystemExit("expected boot header v4")
    old_ksz, ramdisk_sz = struct.unpack_from("<II", stock, 8)
    sig_sz = struct.unpack_from("<I", stock, 1580)[0]
    if ramdisk_sz or sig_sz:
        raise SystemExit("stock boot has ramdisk/signature sections; unsupported")
    if stock[PAGE:PAGE + 2] != b"\x1f\x8b" or kernel[:2] != b"\x1f\x8b":
        raise SystemExit("stock and new kernel must both be gzip")

    footer = stock[-64:]
    if footer[:4] != b"AVBf":
        raise SystemExit("stock boot has no AVB footer")
    major, minor, _orig, vb_off, vb_sz = struct.unpack_from(">IIQQQ", footer, 4)
    vbmeta = stock[vb_off:vb_off + vb_sz]

    header = bytearray(stock[:PAGE])
    struct.pack_into("<I", header, 8, len(kernel))
    payload = bytes(header) + kernel + b"\0" * (align(len(kernel)) - len(kernel))
    size = len(stock)
    if len(payload) + vb_sz + 64 > size:
        raise SystemExit("new kernel does not fit the boot partition")
    new_footer = b"AVBf" + struct.pack(">IIQQQ", major, minor, len(payload), len(payload), vb_sz)
    new_footer += b"\0" * (64 - len(new_footer))
    out = payload + vbmeta
    out += b"\0" * (size - 64 - len(out)) + new_footer
    open(out_path, "wb").write(out)


if __name__ == "__main__":
    main(*sys.argv[1:4])
