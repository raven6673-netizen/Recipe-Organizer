#!/usr/bin/env python3
"""Fail if an APK's 64-bit native libraries are not 16 KB page-size ready.

Android 15+ devices with 16 KB pages (and Google Play) require, for every
lib/arm64-v8a and lib/x86_64 .so:
  * each ELF PT_LOAD segment aligned to at least 16 KB (p_align >= 0x4000)
  * if stored uncompressed in the APK, its data starting at a 16 KB offset

Usage: python3 tool/check_16kb_alignment.py build/app/outputs/flutter-apk/app-debug.apk
"""
import struct
import sys
import zipfile

PAGE = 16 * 1024
ABIS = ('lib/arm64-v8a/', 'lib/x86_64/')


def load_alignments(elf):
    if elf[:4] != b'\x7fELF' or elf[4] != 2:  # ELFCLASS64 only
        return None
    phoff, = struct.unpack_from('<Q', elf, 0x20)
    phentsize, phnum = struct.unpack_from('<HH', elf, 0x36)
    aligns = []
    for i in range(phnum):
        entry = phoff + i * phentsize
        if struct.unpack_from('<I', elf, entry)[0] == 1:  # PT_LOAD
            aligns.append(struct.unpack_from('<Q', elf, entry + 0x30)[0])
    return aligns


def check(apk_path):
    failures = 0
    with zipfile.ZipFile(apk_path) as apk, open(apk_path, 'rb') as raw:
        libs = [i for i in apk.infolist() if i.filename.startswith(ABIS) and i.filename.endswith('.so')]
        if not libs:
            print('No 64-bit native libraries found.')
            return 1
        for info in libs:
            problems = []
            aligns = load_alignments(apk.read(info.filename))
            if not aligns:
                problems.append('not a 64-bit ELF with LOAD segments')
            elif min(aligns) < PAGE:
                problems.append(f'LOAD segment aligned to 0x{min(aligns):x}, needs 0x{PAGE:x}')
            if info.compress_type == zipfile.ZIP_STORED:
                raw.seek(info.header_offset + 26)
                name_len, extra_len = struct.unpack('<HH', raw.read(4))
                start = info.header_offset + 30 + name_len + extra_len
                if start % PAGE:
                    problems.append(f'stored at offset {start}, not a multiple of {PAGE}')
            print(f"{'FAIL' if problems else 'ok  '} {info.filename}" + (f": {'; '.join(problems)}" if problems else ''))
            failures += bool(problems)
    print(f'{len(libs) - failures} of {len(libs)} libraries are 16 KB ready.')
    return 1 if failures else 0


if __name__ == '__main__':
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    sys.exit(check(sys.argv[1]))
