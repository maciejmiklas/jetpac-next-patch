#!/usr/bin/env python3
"""Makes the readable source of the template (src/game/) from the jetpac-next project, so the
patch can be read and rebuilt without any original game bytes.

    python3 tools/make_source.py JETPAC_NEXT_DIR

It builds jetpac-next (tape edition, needs sjasmplus) into a temporary folder and writes:
  src/game/template.asm   jetpac-next's main.asm with the game replaced by the files below
  src/game/labels.asm     addresses of the original game that the Next code uses (EQU)
  src/game/hooks.asm      the changes in the original game code: the Next port
  src/game/holes.asm      the original game code: zeros, the patch fills them from the file
  src/game/nx_*.asm       the Next code, copied unchanged

Build the template: cd src/game && sjasmplus template.asm --zxnext=cspect --outprefix=OUT/
"""
import glob
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, '..')
OUT = os.path.join(ROOT, 'src', 'game')
GAME_FILE = 'jetpac_tape.asm'
SRC_COL = 24                                    # Source text in the sjasmplus listing.

GAME_INCLUDE = '''    IFDEF NX_TAPE
    INCLUDE "jetpac_tape.asm"                   ; Tape edition (the patch is made from it).
    ELSE
    INCLUDE "jetpac.asm"                        ; Cartridge edition.
    ENDIF
'''
NEW_INCLUDE = '''    INCLUDE "labels.asm"                        ; Addresses of the original game.
    INCLUDE "hooks.asm"                         ; The changes in the original game code.
'''
LINE = re.compile(r'^\s*\d+[+ ]?\s([0-9A-F]{4}) ((?:[0-9A-F]{2} ?)*)')
DEF = re.compile(r'^([A-Za-z_]\w*)(?::|\s+(?:EQU|equ)\b)')
TOKEN = re.compile(r'[A-Za-z_][A-Za-z0-9_]*')


def build(src_dir, tmp):
    r = subprocess.run(['sjasmplus', 'main.asm', '-DNX_TAPE', '--zxnext=cspect', f'--outprefix={tmp}/',
                    f'--lst={tmp}/Jetpac.lst', f'--sym={tmp}/Jetpac.sym'],
                   cwd=src_dir, capture_output=True, text=True)
    if r.returncode:
        sys.exit(r.stdout + r.stderr)
    sym = {}
    for l in open(f'{tmp}/Jetpac.sym'):
        if ': EQU ' in l:
            name, val = l.split(': EQU ')
            sym[name.strip()] = int(val, 16)
    return f'{tmp}/Jetpac.lst', sym


def game_lines(lst):
    """The listing lines of the game file: (address, bytes, source)."""
    files, out = [], []
    for l in open(lst):
        l = l.rstrip('\n')
        if l.startswith('# file opened: '):
            files.append(l[15:])
            continue
        if l.startswith('# file closed: '):
            files.pop()
            continue
        if not files or files[-1] != GAME_FILE:
            continue
        m = LINE.match(l)
        if m:
            out.append((int(m.group(1), 16), bytes.fromhex(m.group(2)), l[SRC_COL:]))
    return out


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    src_dir = os.path.join(sys.argv[1], 'src')
    info = json.load(open(os.path.join(ROOT, 'data', 'patch_info.json')))
    template = open(os.path.join(ROOT, 'data', 'template.nex'), 'rb').read()
    bank5 = info['bank_offset']['5']
    code = range(info['code_start'], info['code_end'])
    holes = {a for s, n in info['copy'] for a in range(s, s + n)}
    volatile = set(info['volatile'])
    changed = set(code) - holes - volatile      # The Next port's bytes in the game code.

    with tempfile.TemporaryDirectory() as tmp:
        lst, sym = build(src_dir, tmp)
        lines = game_lines(lst)

    # Labels of the game, in address order (for the comments).
    defs = {}
    for _, _, src in lines:
        m = DEF.match(src)
        if m and m.group(1) in sym:
            defs[m.group(1)] = sym[m.group(1)]
    by_addr = sorted((a, n) for n, a in defs.items() if a in code)

    def label_at(addr):
        """Last game label at or before addr, as "Label+n"."""
        best = None
        for a, n in by_addr:
            if a > addr:
                break
            best = (a, n)
        if best is None:
            return f'${addr:04X}'
        return best[1] + (f'+{addr - best[0]}' if addr > best[0] else '')

    # Hooks: the lines with changed bytes and the comment lines that follow them.
    hooks, covered = [], set()
    for i, (addr, data, src) in enumerate(lines):
        span = set(range(addr, addr + len(data)))
        if not span & changed:
            continue
        covered |= span & changed
        text = [src.strip()]
        for _, d2, s2 in lines[i + 1:]:
            if d2 or not s2.startswith(' ') or not s2.strip().startswith(';'):
                break                           # Not an indented comment: the hook ends.
            text.append(s2.strip())
        if span & volatile:
            sys.exit(f'${addr:04X}: a hook covers a volatile byte')
        if hooks and hooks[-1][0] + hooks[-1][1] == addr:
            hooks[-1][1] += len(data)           # Continues the hook above.
            hooks[-1][2] += text
        else:
            if 'NEXT' not in text[0]:
                print(f'warning: ${addr:04X} is changed but not marked NEXT: {text[0]}')
            hooks.append([addr, len(data), text])
    if covered != changed:
        sys.exit(f'changed bytes not found in the listing: {sorted(changed - covered)}')

    # The Next code, the hooks and the asserts use these labels of the game.
    main_asm = open(os.path.join(src_dir, 'main.asm')).read()
    assert GAME_INCLUDE in main_asm, 'main.asm: the game include changed'
    nx_files = sorted(glob.glob(os.path.join(src_dir, 'nx_*.asm')))
    used = set(TOKEN.findall(main_asm.replace(GAME_INCLUDE, '')))
    for f in nx_files:
        used |= set(TOKEN.findall(open(f).read()))
    for h in hooks:
        used |= set(TOKEN.findall(' '.join(t.split(';')[0] for t in h[2])))
    labels = sorted((defs[n], n) for n in used & set(defs))

    os.makedirs(OUT, exist_ok=True)
    gen = '; Generated by tools/make_source.py from jetpac-next.\n'

    with open(os.path.join(OUT, 'labels.asm'), 'w') as f:
        f.write(gen + '; Addresses of the original game that the Next code and the hooks use. Only the\n'
                '; addresses: the game code itself comes from the user\'s file.\n\n')
        for a, n in labels:
            f.write(f'{n + ":":<32}EQU ${a:04X}\n')

    with open(os.path.join(OUT, 'hooks.asm'), 'w') as f:
        f.write(gen + '; Every change of the Next port in the original game code (the tape edition after the\n'
                '; loader moved it to $6000). Everything else of the game stays as it is: holes.asm.\n'
                '; Most hooks jump to the Next code (Nx..., template.asm and nx_*.asm), which does the\n'
                '; replaced instructions and the Next work, then jumps back.\n'
                '; Bytes of a hook that are the same as in the original are holes too (holes.asm).\n')
        for addr, n, text in hooks:
            f.write(f'\n; {label_at(addr)}\n    ORG ${addr:04X}\n')
            for t in text:
                f.write(f'    {t}\n' if not t.startswith(';') else f'{"":<28}{t}\n')

    with open(os.path.join(OUT, 'holes.asm'), 'w') as f:
        f.write(gen + '; The original game code: zeros here, the patch copies these bytes from the user\'s file\n'
                '; (data/patch_info.json "copy", src/patch_info.asm piCopy). Included last, so that it\n'
                '; also clears the bytes of a hook that are the same as in the original.\n\n')
        for s, n in info['copy']:
            f.write(f'    ORG ${s:04X} : DS {n}, 0{"":<{12 - len(str(n))}}; ${s:04X}-${s + n - 1:04X} {label_at(s)}\n')
        f.write('\n; Bytes the game changes while it runs, so snapshots differ there (the CRC skips them):\n'
                '; the template keeps the values the tape loads.\n')
        for a in info['volatile']:
            f.write(f'    ORG ${a:04X} : DB ${template[bank5 + a - 0x4000]:02X}{"":<12}; {label_at(a)}\n')

    t = main_asm.replace(GAME_INCLUDE, NEW_INCLUDE)
    t = t.replace('    DEVICE ZXSPECTRUMNEXT\n', '    DEVICE ZXSPECTRUMNEXT\n    DEFINE NX_TAPE\n', 1)
    t = re.sub(r'\n\s*CSPECTMAP[^\n]*', '', t)
    t = t.replace('SAVENEX OPEN "Jetpac.nex"', 'SAVENEX OPEN "template.nex"')
    t = t.replace('    SAVENEX OPEN', '    INCLUDE "holes.asm"                         ; Last: the original game code is zeros.\n'
                  '    SAVENEX OPEN', 1)
    with open(os.path.join(OUT, 'template.asm'), 'w') as f:
        f.write(gen + '; The template: the Next version of Jetpac (jetpac-next main.asm) without the original\n'
                '; game code. Build: sjasmplus template.asm --zxnext=cspect --outprefix=OUT/\n\n' + t)
    for nx in nx_files:
        shutil.copy(nx, OUT)
    print(f'{len(hooks)} hooks ({len(changed)} bytes), {len(labels)} labels, {len(info["copy"])} holes, '
          f'{len(nx_files)} Next files')


if __name__ == '__main__':
    main()
