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
x_int = np.clip(np.round(np.concatenate([impulse, tones, noise]) * 2**(B_X - 1)),
                -top_x - 1, top_x).astype(np.int64)

worst_pos = np.where(h_int >= 0, top_x, -top_x - 1)   
worst_neg = np.where(h_int >= 0, -top_x - 1, top_x)   
pad = np.zeros(len(h_int), dtype=np.int64)
x_int = np.concatenate([x_int, pad, worst_pos, worst_neg, pad])
assert x_int.min() >= -top_x - 1 and x_int.max() <= top_x, "input out of 16-bit range"

configs = [
    ("o19_trunc_wrap", 19, False, False),   
    ("o16_trunc_wrap", 16, False, False),
    ("o16_trunc_sat",  16, False, True),
    ("o16_round_wrap", 16, True,  False),
    ("o16_round_sat",  16, True,  True),
]

os.makedirs("../vectors/configs", exist_ok=True)
export_mem(h_int, B_COEF, "../vectors/coeffs.mem")
export_mem(x_int, B_X, "../vectors/input.mem")

for name, out_bits, rnd, sat in configs:
    y = fir_fixed(x_int, h_int, F, out_bits=out_bits, rnd=rnd, sat=sat)
    np.savetxt(f"../vectors/configs/exp_{name}.txt", y, fmt="%d")
    print(f"{name:16s} peak |y| = {np.abs(y).max():6d}")

y0 = fir_fixed(x_int, h_int, F, out_bits=19)
np.savetxt("../vectors/expected.txt", y0, fmt="%d")

peak = 1100 + len(h_int) + len(h_int) - 1
y_true = fir_fixed(x_int, h_int, F, out_bits=19)[peak]
y_wrap = fir_fixed(x_int, h_int, F, out_bits=16)[peak]
y_sat = fir_fixed(x_int, h_int, F, out_bits=16, sat=True)[peak]
print(f"At sample {peak}: true {y_true}, 16-bit wrap {y_wrap}, 16-bit saturate {y_sat}")

with open("../vectors/params.txt", "w") as f:
    f.write(f"B_COEF={B_COEF}\nB_X={B_X}\nF={F}\nN={len(h_int)}\nN_SAMPLES={len(x_int)}\n")
print(f"Wrote {len(x_int)} samples (F={F})")