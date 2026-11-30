import numpy as np

def quantize(h,B):
    top = 2**(B-1) - 1
    F = int(np.floor(np.log2(top / np.max(np.abs(h)))))
    h_int = np.clip(np.round(h * 2**F), -top - 1, top).astype(int)
    return h_int, F

def fir_fixed(x_int, h_int, F, out_bits = 19, rnd = False, sat = False):
    acc = np.convolve(x_int.astype(np.int64), h_int.astype(np.int64))[:len(x_int)]
    if rnd:
        acc = acc + (1 << (F-1))
    y = acc >> F
    lo, hi = -2**(out_bits - 1), 2**(out_bits - 1) - 1
    if sat:
        return np.clip(y, lo, hi)
    return ((y - lo) % 2**out_bits) + lo

def export_mem(vals, B, path):
    digits = (B + 3) // 4
    with open(path, "w") as f:
        for v in vals:
            f.write(f"{int(v) & (2**B - 1):0{digits}x}\n")