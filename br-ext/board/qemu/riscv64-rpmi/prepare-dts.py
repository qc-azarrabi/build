#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) Qualcomm Technologies, Inc. and/or its subsidiaries.
"""Derive board and secure-hart descriptions from QEMU's generated DT."""
import argparse
from pathlib import Path
import re
import subprocess

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--dtc', required=True)
parser.add_argument('--fdtget', required=True)
parser.add_argument('--fdtput', required=True)
parser.add_argument('dtb', type=Path)
parser.add_argument('output', type=Path)
args = parser.parse_args()

# Seeds are regenerated at boot; they are not part of the static policy.
for prop in ('rng-seed', 'kaslr-seed'):
    subprocess.run([args.fdtput, '-d', str(args.dtb), '/chosen', prop],
                   check=False, stderr=subprocess.DEVNULL)
board = subprocess.check_output([args.dtc, '-I', 'dtb', '-O', 'dts',
                                 str(args.dtb)], text=True)
board = board.replace('/dts-v1/;', '', 1)

# Restore references so dtc can type-check phandle properties on recompilation.
refs = {}
for path in ('/cpus/cpu@0/interrupt-controller',
             '/soc/interrupt-controller@28000000',
             '/soc/interrupt-controller@24000000'):
    phandle = subprocess.check_output([args.fdtget, '-t', 'x', str(args.dtb),
                                       path, 'phandle'], text=True)
    refs[int(phandle, 16)] = '&{' + path + '}'


def restore_refs(match):
    words = match[2].split()
    stride = 2 if match[1] == 'interrupts-extended' else 1
    for index in range(0, len(words), stride):
        words[index] = refs[int(words[index], 0)]
    return match[1] + ' = <' + ' '.join(words) + '>;'


board = re.sub(r'(msi-parent|interrupts-extended)\s*=\s*<([^>]+)>;',
               restore_refs, board)
args.output.mkdir(parents=True, exist_ok=True)
(args.output / 'qemu-virt.dtsi').write_text(board)
isa = re.findall(r'^\s*(?:riscv,isa(?:-base|-extensions)?|mmu-type)'
                 r'\s*=\s*[^;]+;', board, re.M)
if len(isa) != 4:
    raise SystemExit('Expected one QEMU hart with four ISA/MMU properties')
(args.output / 'qemu-cpu-isa.dtsi').write_text(
    '\n'.join(value.strip() for value in isa) + '\n')
