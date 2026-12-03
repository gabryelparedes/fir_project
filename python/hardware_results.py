#!/usr/bin/env python3
"""Run from the FIR repository root: python3 hardware_results.py."""
import csv
import json
import shutil
import subprocess
import sys
from collections import Counter
from pathlib import Path

import numpy as np
import matplotlib
matplotlib.use('Agg')
import matplotlib.pyplot as plt

ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT / 'python'))
from fixed_point import quantize, export_mem

WIDTHS = [16, 12, 10, 8]
BX = 16
TARGET = 100  # MHz, same target for every run
OUT = ROOT / 'results'
BUILD = ROOT / 'synth'
METRICS = ['LUT4', 'TRELLIS_FF', 'CCU2C', 'MULT18X18D', 'PFUMX', 'L6MUX21']
FIELDS = ['architecture', 'B_X', 'B_COEF', 'F', 'ACC_W', 'OUT_W', *METRICS,
          'Fmax_MHz', 'status']


def run(cmd, log):
    print('Running:', ' '.join(map(str, cmd)), flush=True)
    with log.open('w') as f:
        subprocess.run(cmd, cwd=ROOT, stdout=f, stderr=subprocess.STDOUT, check=True)


def save(rows):
    with (OUT / 'synth_results.csv').open('w', newline='') as f:
        writer = csv.DictWriter(f, fieldnames=FIELDS)
        writer.writeheader()
        writer.writerows(rows)


def plot(rows, metric, ylabel, filename):
    fig, ax = plt.subplots(figsize=(7, 4))
    for form in ['direct', 'transposed']:
        values = {r['B_COEF']: r.get(metric) for r in rows if r['architecture'] == form}
        if any(values.get(w) is not None for w in WIDTHS):
            ax.plot(WIDTHS, [values.get(w, np.nan) if values.get(w) is not None else np.nan for w in WIDTHS], 'o-', label=form)
    ax.set(xlabel='Coefficient width (bits)', ylabel=ylabel, xticks=WIDTHS)
    ax.invert_xaxis()
    ax.grid(alpha=.25)
    if ax.lines:
        ax.legend()
    fig.tight_layout()
    fig.savefig(OUT / filename, dpi=200)
    plt.close(fig)


def main():
    for tool in ['yosys', 'nextpnr-ecp5']:
        if not shutil.which(tool):
            raise SystemExit(f'Missing executable: {tool}')
    OUT.mkdir(exist_ok=True)
    BUILD.mkdir(exist_ok=True)
    h = np.load(ROOT / 'python/h_float.npy')
    assert len(h) == 41
    versions = []
    for tool, flag in [('yosys', '-V'), ('nextpnr-ecp5', '--version')]:
        versions.append(subprocess.check_output([tool, flag], stderr=subprocess.STDOUT, text=True).strip())
    (OUT / 'hardware_tools.txt').write_text('\n'.join(versions) + '\nECP5-45k, CABGA381, speed 6, seed 1, target 100 MHz; unconstrained IO\n')
    rows = []
    for width in WIDTHS:
        coeff, frac = quantize(h, width)
        frac = int(frac)
        # Conservative absolute bound, including the most negative input.
        bound = (1 << (BX - 1)) * sum(abs(int(c)) for c in coeff)
        acc = bound.bit_length() + 1 + 2  # signed width plus two guard bits
        out = acc - frac
        assert bound <= (1 << (acc - 1)) - 1 and out > 0
        mem = f'synth/coeffs_{width}.mem'
        export_mem(coeff, width, ROOT / mem)
        for form, top in [('direct', 'fir'), ('transposed', 'fir_transposed')]:
            stem = f'synth/{form}_{width}'
            row = dict(architecture=form, B_X=BX, B_COEF=width, F=frac, ACC_W=acc, OUT_W=out)
            try:
                command = (f'read_verilog rtl/{top}.v; '
                           f'chparam -set N 41 -set B_X {BX} -set B_COEF {width} '
                           f'-set F {frac} -set ACC_W {acc} -set OUT_W {out} '
                           f'-set ROUND 0 -set SAT 0 -set COEF_FILE "{mem}" {top}; '
                           f'synth_ecp5 -top {top} -json {stem}.json; stat')
                run(['yosys', '-p', command], ROOT / f'{stem}_yosys.log')
                netlist = json.loads((ROOT / f'{stem}.json').read_text())
                counts = Counter(c['type'] for c in netlist['modules'][top]['cells'].values())
                row.update({m: counts[m] for m in METRICS})
                row['status'] = 'synthesis_ok'
                run(['nextpnr-ecp5', '--45k', '--package', 'CABGA381', '--speed', '6',
                     '--seed', '1', '--freq', str(TARGET), '--json', f'{stem}.json',
                     '--lpf-allow-unconstrained', '--timing-allow-fail',
                     '--report', f'{stem}_timing.json'], ROOT / f'{stem}_nextpnr.log')
                timing = json.loads((ROOT / f'{stem}_timing.json').read_text())
                clocks = timing.get('fmax', {})
                if len(clocks) != 1:
                    raise ValueError(f'Expected one clock, got {list(clocks)}')
                row['Fmax_MHz'] = float(next(iter(clocks.values()))['achieved'])
                row['status'] = 'ok'
            except (subprocess.CalledProcessError, OSError, ValueError, KeyError) as exc:
                row['status'] = f'failed: {exc}'
                print(row['status'], file=sys.stderr)
            rows.append(row)
            save(rows)
            print(row, flush=True)
    for metric, label, name in [('LUT4', 'LUT4 count', 'lut4_vs_width.png'),
                                 ('TRELLIS_FF', 'Flip-flop count', 'ff_vs_width.png'),
                                 ('CCU2C', 'Carry-cell count', 'carry_vs_width.png'),
                                 ('MULT18X18D', 'DSP multiplier count', 'dsp_vs_width.png'),
                                 ('Fmax_MHz', 'Maximum clock frequency (MHz)', 'fmax_vs_width.png')]:
        if any(r.get(metric) is not None for r in rows):
            plot(rows, metric, label, name)
    if any(r['status'] != 'ok' for r in rows):
        raise SystemExit('Some builds failed; see CSV status and synth logs.')


if __name__ == '__main__':
    main()
