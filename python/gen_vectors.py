import os
import numpy as np
from fixed_point import quantize, fir_fixed, export_mem

fs = 48000
B_COEF = 16   
B_X = 16     

h = np.load("h_float.npy")
h_int, F = quantize(h, B_COEF)

rng = np.random.default_rng(0)
n = np.arange(500)
impulse = np.zeros(100); impulse[0] = 0.5                                  
tones = 0.45*np.sin(2*np.pi*1000*n/fs) + 0.45*np.sin(2*np.pi*10000*n/fs)    
noise = rng.uniform(-0.9, 0.9, 500)                                         

top_x = 2**(B_X - 1) - 1
step = np.full(100, 0.5)                                                    # DC step: settles to DC gain x 0.5
x_int = np.clip(np.round(np.concatenate([impulse, tones, noise, step]) * 2**(B_X - 1)),
                -top_x - 1, top_x).astype(np.int64)

worst_pos = np.where(h_int >= 0, top_x, -top_x - 1)   
worst_neg = np.where(h_int >= 0, -top_x - 1, top_x)   
pad = np.zeros(len(h_int), dtype=np.int64)
x_int = np.concatenate([x_int, pad, worst_pos, worst_neg, pad])
assert x_int.min() >= -top_x - 1 and x_int.max() <= top_x, "input out of 16-bit range"

# (name, coefficient bits, output bits, round, saturate)
configs = [
    ("o19_trunc_wrap",     16, 19, False, False),   # full range, never overflows
    ("o19_round_wrap",     16, 19, True,  False),
    ("o17_trunc_wrap",     16, 17, False, False),   # narrowest output that still holds the worst case
    ("o17_round_sat",      16, 17, True,  True),
    ("o16_trunc_wrap",     16, 16, False, False),   # 16-bit output: overflows on the worst-case pattern
    ("o16_trunc_sat",      16, 16, False, True),
    ("o16_round_wrap",     16, 16, True,  False),
    ("o16_round_sat",      16, 16, True,  True),
    ("c10_o19_trunc_wrap", 10, 19, False, False),   # 10-bit coefficients, the narrowest that meets the spec
]

os.makedirs("../vectors/configs", exist_ok=True)
export_mem(h_int, B_COEF, "../vectors/coeffs.mem")
export_mem(x_int, B_X, "../vectors/input.mem")

coef_sets = {}
for b in sorted({c[1] for c in configs}):
    hb, Fb = quantize(h, b)
    coef_sets[b] = (hb, Fb)
    if b != B_COEF:
        export_mem(hb, b, f"../vectors/coeffs_b{b}.mem")

with open("../vectors/configs/list.txt", "w") as cfg:
    for name, b, out_bits, rnd, sat in configs:
        hb, Fb = coef_sets[b]
        y = fir_fixed(x_int, hb, Fb, out_bits=out_bits, rnd=rnd, sat=sat)
        np.savetxt(f"../vectors/configs/exp_{name}.txt", y, fmt="%d")
        coef_file = "vectors/coeffs.mem" if b == B_COEF else f"vectors/coeffs_b{b}.mem"
        # name B_COEF F OUT_W ROUND SAT COEF_FILE, read by run_all.sh
        cfg.write(f"{name} {b} {Fb} {out_bits} {int(rnd)} {int(sat)} {coef_file}\n")
        print(f"{name:20s} F={Fb:2d}  peak |y| = {np.abs(y).max():6d}")

y0 = fir_fixed(x_int, h_int, F, out_bits=19)
np.savetxt("../vectors/expected.txt", y0, fmt="%d")

base = len(impulse) + len(tones) + len(noise) + len(step)   # start of the padding before the worst-case patterns
peak = base + len(h_int) + len(h_int) - 1
y_true = fir_fixed(x_int, h_int, F, out_bits=19)[peak]
y_wrap = fir_fixed(x_int, h_int, F, out_bits=16)[peak]
y_sat = fir_fixed(x_int, h_int, F, out_bits=16, sat=True)[peak]
print(f"At sample {peak}: true {y_true}, 16-bit wrap {y_wrap}, 16-bit saturate {y_sat}")

with open("../vectors/params.txt", "w") as f:
    f.write(f"B_COEF={B_COEF}\nB_X={B_X}\nF={F}\nN={len(h_int)}\nN_SAMPLES={len(x_int)}\n")
print(f"Wrote {len(x_int)} samples (F={F})")