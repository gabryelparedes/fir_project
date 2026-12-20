import os
import numpy as np
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from fixed_point import quantize, fir_fixed

fs = 48000
h = np.load("h_float.npy")
h_int, F = quantize(h, 16)
N = len(h)

L = 2**15
n = np.arange(L)
f0 = 997
x = 0.999 * np.sin(2 * np.pi * f0 * n / fs)

y_ref = np.convolve(x,h)[:L]

def snr_db(y_test, y_ref):
    keep = slice(N, None)
    err = y_test[keep] - y_ref[keep]
    return 10 * np.log10(np.sum(y_ref[keep] ** 2) / np.sum(err ** 2))

bit_widths = np.arange(8, 17)
snr_trunc, snr_round = [], []
for B in bit_widths:
    top = 2**(B - 1) - 1
    x_int = np.clip(np.round(x * 2**(B - 1)), -top - 1, top).astype(np.int64)

    for rnd, out in ((False, snr_trunc), (True, snr_round)):
        y_int = fir_fixed(x_int, h_int, F, out_bits=B + 3, rnd=rnd)
        out.append(snr_db(y_int / 2**(B - 1), y_ref))

rule = 6.02 * bit_widths + 1.76

print(" B   rule   truncate   round")
for B, r, t, rd in zip(bit_widths, rule, snr_trunc, snr_round):
    print(f"{B:2d}  {r:5.1f}   {t:6.1f}   {rd:6.1f}")
slope_t = np.polyfit(bit_widths, snr_trunc, 1)[0]
slope_r = np.polyfit(bit_widths, snr_round, 1)[0]
print(f"Slope: truncate {slope_t:.2f} dB/bit, round {slope_r:.2f} dB/bit (rule: 6.02)")

os.makedirs("../results", exist_ok=True)
plt.figure(figsize=(8, 5))
plt.plot(bit_widths, rule, "k--", label="6.02B + 1.76 dB rule")
plt.plot(bit_widths, snr_round, "o-", label="measured, rounding")
plt.plot(bit_widths, snr_trunc, "s-", label="measured, truncation")
plt.xlabel("Data bit width B")
plt.ylabel("Output SNR (dB)")
plt.title("Output SNR vs. data bit width (16-bit coefficients, 997 Hz tone)")
plt.grid(True)
plt.legend()
plt.tight_layout()
plt.savefig("../results/snr_vs_bits.png")