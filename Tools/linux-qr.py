#!/usr/bin/env python3
"""Display a Linux Air Gestures identity on a trusted local terminal only."""
import base64
import ctypes as C
import json
import os
from pathlib import Path
import select
import shutil
import subprocess
import sys
import tempfile

class Code(C.Structure):
    _fields_ = [('version', C.c_int), ('width', C.c_int), ('data', C.POINTER(C.c_ubyte))]

def render(payload):
    lib = C.CDLL('libqrencode.so.4')
    lib.QRcode_encodeString8bit.argtypes = [C.c_char_p, C.c_int, C.c_int]
    lib.QRcode_encodeString8bit.restype = C.POINTER(Code)
    code = lib.QRcode_encodeString8bit(payload, 0, 1)
    if not code:
        raise SystemExit('Could not generate a QR code.')
    try:
        n = code.contents.width
        def dark(x, y):
            return int(0 <= x < n and 0 <= y < n and code.contents.data[y*n+x] & 1)
        return [''.join(' ▀▄█'[dark(x,y)+2*dark(x,y+1)] for x in range(-4,n+4))
                for y in range(-4,n+4,2)]
    finally:
        lib.QRcode_free(code)

def main():
    if len(sys.argv) != 3 or sys.argv[2] not in ('left', 'right'):
        raise SystemExit('Usage: linux-qr.py /path/to/band left|right')
    if not sys.stdout.isatty() or not sys.stdin.isatty():
        raise SystemExit('Run in a private interactive terminal.')
    os.umask(0o077)
    with tempfile.TemporaryDirectory(dir='/dev/shm') as directory:
        dest = Path(directory) / 'transfer.json'
        subprocess.run([str(Path(sys.argv[1]).resolve()),sys.argv[2],'export',str(dest)],
                       check=True,stdout=subprocess.DEVNULL)
        bundle = json.loads(dest.read_bytes())
    if bundle.get('format') != 'air-gestures-band' or bundle.get('version') != 1:
        raise SystemExit('Unknown export format.')
    key = base64.b64decode(bundle['owner_key'], validate=True)
    if len(key) not in (32,97):
        raise SystemExit('Unsupported identity length.')
    payload = {k:bundle[k] for k in ('format','version','owner_key')}
    lines = render(json.dumps(payload,separators=(',',':')).encode())
    width,height = shutil.get_terminal_size()
    if width < len(lines[0])+1 or height < len(lines)+4:
        raise SystemExit(f'Enlarge terminal to {len(lines[0])+1} columns by {len(lines)+4} lines.')
    try:
        print('\033[?1049h\033[2J\033[HPrivate owner credential. Scan only in Runes.')
        print('\033[30;107m'+'\n'.join(lines)+'\033[0m')
        print('Enter to close. Clears in 60 seconds.',flush=True)
        if select.select([sys.stdin],[],[],60)[0]:
            sys.stdin.readline()
    finally:
        print('\033[0m\033[2J\033[?1049l',end='',flush=True)
if __name__ == '__main__':
    main()
