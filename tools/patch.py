#!/usr/bin/env python3
"""Jetpac Next patch, PC version: reads an original ZX Spectrum Jetpac tape or snapshot
(.tzx, .tap, .z80, .sna), checks that it is the supported edition and writes Jetpac.nex for the
ZX Spectrum Next. It does the same as the patcher on the Next (src/main.asm) and uses the same
data (data/template.nex, data/patch_info.json).

    python3 tools/patch.py ORIGINAL_FILE [OUTPUT.nex]
"""
import json
import os
import struct
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
DATA = os.path.join(HERE, '..', 'data')

IMAGE_BASE = 0x4000                             # The image keeps $4000-$7FFF of the file.
IMAGE_SIZE = 0x4000
SCREEN_SIZE = 6912


class FormatError(Exception):
    pass


class Image:
    """$4000-$7FFF of a Spectrum's memory, filled like loading the file would."""

    def __init__(self):
        self.mem = bytearray(IMAGE_SIZE)
        self.screen = False                     # A tape block loaded the screen.

    def load(self, addr, data):
        for i, b in enumerate(data):
            a = addr + i
            if IMAGE_BASE <= a < IMAGE_BASE + IMAGE_SIZE:
                self.mem[a - IMAGE_BASE] = b

    def byte(self, addr):
        return self.mem[addr - IMAGE_BASE]


def tape_block(img, state, block):
    """A standard tape block (flag byte, data, checksum)."""
    if len(block) < 2:
        return
    if block[0] == 0x00 and len(block) == 19:  # Header: remember where the data goes.
        state['type'] = block[1]
        state['length'], state['start'] = struct.unpack('<HH', block[12:16])
    elif block[0] == 0xFF and state.get('type') == 3:
        data = block[1:-1]
        img.load(state['start'], data)
        if state['start'] == 0x4000 and len(data) == SCREEN_SIZE:
            img.screen = True
        state['type'] = None


def load_tap(d):
    img, state, i = Image(), {}, 0
    while i + 2 <= len(d):
        n = struct.unpack('<H', d[i:i + 2])[0]
        tape_block(img, state, d[i + 2:i + 2 + n])
        i += 2 + n
    return img


def load_tzx(d):
    if d[:8] != b'ZXTape!\x1a':
        raise FormatError('not a TZX file')
    img, state, i = Image(), {}, 10

    def u16(o): return d[o] | d[o + 1] << 8
    def u24(o): return d[o] | d[o + 1] << 8 | d[o + 2] << 16
    def u32(o): return u16(o) | u16(o + 2) << 16
    while i < len(d):
        bid = d[i]
        i += 1
        if bid == 0x10:                         # Standard speed data.
            n = u16(i + 2); tape_block(img, state, d[i + 4:i + 4 + n]); i += 4 + n
        elif bid == 0x11:                       # Turbo speed data.
            n = u24(i + 15); tape_block(img, state, d[i + 18:i + 18 + n]); i += 18 + n
        elif bid == 0x14:                       # Pure data.
            n = u24(i + 7); tape_block(img, state, d[i + 10:i + 10 + n]); i += 10 + n
        elif bid == 0x12: i += 4
        elif bid == 0x13: i += 1 + 2 * d[i]
        elif bid == 0x15: i += 8 + u24(i + 5)
        elif bid in (0x18, 0x19): i += 4 + u32(i)
        elif bid in (0x20, 0x23, 0x24): i += 2
        elif bid in (0x21, 0x30): i += 1 + d[i]
        elif bid in (0x22, 0x25, 0x27): pass
        elif bid == 0x26: i += 2 + 2 * u16(i)
        elif bid in (0x28, 0x32): i += 2 + u16(i)
        elif bid == 0x2A: i += 4
        elif bid == 0x2B: i += 5
        elif bid == 0x31: i += 2 + d[i + 1]
        elif bid == 0x33: i += 1 + 3 * d[i]
        elif bid == 0x35: i += 20 + u32(i + 16)
        elif bid == 0x5A: i += 9
        else:
            raise FormatError(f'TZX block ${bid:02X} is not supported')
    return img


def unrle(d, i, out_len=None, end_marker=False):
    """Z80 snapshot compression: ED ED n v = n times v. Returns data and the next index."""
    out = bytearray()
    while i < len(d) and (out_len is None or len(out) < out_len):
        if end_marker and d[i:i + 4] == b'\x00\xed\xed\x00':
            return out, i + 4
        if d[i] == 0xED and i + 1 < len(d) and d[i + 1] == 0xED:
            out += bytes([d[i + 3]]) * d[i + 2]
            i += 4
        else:
            out.append(d[i])
            i += 1
    return out, i


def load_z80(d):
    img = Image()
    pc = struct.unpack('<H', d[6:8])[0]
    if pc != 0:                                 # Version 1: 48K, maybe compressed.
        flags = 1 if d[12] == 255 else d[12]
        if flags & 0x20:
            mem, _ = unrle(d, 30, end_marker=True)
        else:
            mem = d[30:30 + 49152]
        img.load(0x4000, mem)
        return img
    i = 32 + struct.unpack('<H', d[30:32])[0]   # Versions 2 and 3: memory pages.
    while i + 3 <= len(d):
        n, page = struct.unpack('<HB', d[i:i + 3])
        i += 3
        if n == 0xFFFF:
            data = d[i:i + 16384]; i += 16384
        else:
            data, _ = unrle(d[:i + n], i); i += n
        if page == 8:                           # $4000-$7FFF (48K and 128K).
            img.load(0x4000, data)
    return img


def load_sna(d):
    img = Image()
    img.load(0x4000, d[27:27 + 16384])
    return img


LOADERS = {'.tzx': load_tzx, '.tap': load_tap, '.z80': load_z80, '.sna': load_sna}


def load(path):
    ext = os.path.splitext(path)[1].lower()
    if ext not in LOADERS:
        raise FormatError('not a .tzx, .tap, .z80 or .sna file')
    return LOADERS[ext](open(path, 'rb').read())


def crc16(data):
    """CRC-16/CCITT-FALSE."""
    crc = 0xFFFF
    for b in data:
        crc ^= b << 8
        for _ in range(8):
            crc = (crc << 1 ^ 0x1021) if crc & 0x8000 else crc << 1
            crc &= 0xFFFF
    return crc


def code_crc(img, info, shift):
    skip = set(info['volatile'])
    return crc16(img.byte(a + shift) for a in range(info['code_start'], info['code_end'])
                 if a not in skip)


def find_shift(img, info):
    """The code at $6000 (snapshot, or after the loader moved it) or at $6004 (tape block)."""
    for shift in info['shifts']:
        if code_crc(img, info, shift) == info['crc']:
            return shift
    return None


def patch(img, shift, info, template):
    """Jetpac.nex: the template with the game code of the image, and its loading screen."""
    nex = bytearray(template)
    bank = {b: info['bank_offset'][str(b)] for b in (5, 0)}
    for start, length in info['copy']:
        for a in range(start, start + length):
            nex[bank[5] + a - 0x4000] = img.byte(a + shift)
    if img.screen:
        o = bank[0] + info['splash'] - 0xC000
        nex[o:o + SCREEN_SIZE] = img.mem[:SCREEN_SIZE]
        nex[bank[0] + info['splash_on'] - 0xC000] = 1
    return nex


def main():
    if len(sys.argv) not in (2, 3):
        sys.exit(__doc__)
    info = json.load(open(os.path.join(DATA, 'patch_info.json')))
    template = open(os.path.join(DATA, 'template.nex'), 'rb').read()
    try:
        img = load(sys.argv[1])
    except (FormatError, OSError, IndexError, struct.error) as e:
        sys.exit(f'Cannot read {sys.argv[1]}: {e}')
    shift = find_shift(img, info)
    if shift is None:
        sys.exit(f'{sys.argv[1]}: not the supported Jetpac edition, it cannot be patched.')
    out = sys.argv[2] if len(sys.argv) == 3 else 'Jetpac.nex'
    open(out, 'wb').write(patch(img, shift, info, template))
    print(f'{out} written' + (' (with the loading screen).' if img.screen else '.'))


if __name__ == '__main__':
    main()
