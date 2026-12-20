# Fixed-Point FIR Low-Pass Filter in Verilog

A 41-tap linear-phase low-pass FIR filter, designed in Python and built in Verilog two ways (direct form and transposed form). A bit-exact Python golden model and a self-checking testbench show that the hardware matches the model on every output: 38 simulation runs, 53,232 outputs, zero mismatches. Both forms are synthesized for a Lattice ECP5 FPGA with Yosys and nextpnr.

Built for EECS 50 (Signals and Systems) at UC Irvine, Fall 2026.

![Ideal response](results/ideal_response.png)

## The spec

| | Value |
|---|---|
| Sample rate | 48 kHz |
| Passband | 0 to 4 kHz, ripple under 1 dB |
| Stopband | 6 kHz and up, at least 40 dB down |
| Design method | Parks-McClellan (`scipy.signal.remez`), stopband weighted 10x |
| Taps | 41 (linear phase, symmetric coefficients) |

## Results

**The float design meets the spec with room to spare.**

| Design | Taps | Passband ripple | Stopband attenuation |
|---|---|---|---|
| Parks-McClellan (this design) | 41 | 0.87 dB | 46.0 dB |
| Hamming window (smallest that passes) | 73 | 0.11 dB | 40.0 dB |

The windowed design needs 32 more taps (78% more multipliers) to meet the same spec.

![Windowed vs Parks-McClellan](results/firwin_vs_remez.png)

**Coefficient width.** Quantizing the coefficients and re-checking the spec:

| Coefficient bits | Ripple | Attenuation | Meets spec |
|---|---|---|---|
| 16 | 0.866 dB | 46.0 dB | Yes |
| 12 | 0.872 dB | 45.4 dB | Yes |
| 10 | 0.865 dB | 43.3 dB | Yes |
| 8 | 0.881 dB | 38.0 dB | No |
| 6 | 0.943 dB | 29.9 dB | No |

10 bits is the narrowest coefficient width that still meets the spec. The hardware uses 16.

![Quantized responses](results/quantized_responses.png)

**Data width and SNR.** With 16-bit coefficients and a full-scale 997 Hz tone, output SNR grows about 6 dB per input bit, matching the $6.02B + 1.76$ dB rule. Rounding lands within about 0.6 dB of the rule; truncation costs about 6 dB (one bit).

| Input bits | Rule | Truncate | Round |
|---|---|---|---|
| 8 | 49.9 dB | 43.8 dB | 49.7 dB |
| 12 | 74.0 dB | 68.1 dB | 73.7 dB |
| 16 | 98.1 dB | 92.1 dB | 97.5 dB |

![SNR vs bits](results/snr_vs_bits.png)

**Verification.** All 38 simulation runs match the Python golden model bit for bit: 53,232 outputs, zero mismatches. See [How it's verified](#how-its-verified).

**FPGA timing.** Post-route on a Lattice ECP5 (LFE5U-45F):

| Structure | fmax | DSP multipliers | LUT4 | Carry cells (CCU2C) | Flip-flops |
|---|---|---|---|---|---|
| Direct form | 40 to 43 MHz | 41 | 5,668 | 18 | 678 |
| Transposed form | 82 to 83 MHz | 41 | 0 | 720 | 1,474 |

The transposed form runs about 2x faster. The range is over placement seeds 1 to 3. See [Synthesis](#synthesis).

## Fixed-point format

| Signal | Width | Scaling |
|---|---|---|
| Input `x_in` | 16-bit signed | $x \cdot 2^{15}$ (Q1.15) |
| Coefficients `h[k]` | 16-bit signed | $h \cdot 2^{17}$ ($F = 17$, the largest shift that keeps the biggest tap in 16 bits) |
| Product | 32-bit | $2^{32}$ |
| Accumulator | 36-bit | worst case needs 34 bits ($\sum \lvert h[k] \rvert \cdot 2^{15}$), plus 2 bits of margin |
| Output `y_out` | `OUT_W` bits, signed | accumulator `>>> F`, so back to $2^{15}$ scaling |

The worst-case input (every sample at full scale with the sign of its tap) drives the output to about 1.6x full scale, so the full-range output needs 17 bits. The default `OUT_W = 19` never overflows. With a 16-bit output, overflow is handled by the `SAT` parameter:

- `SAT = 0`: wrap around (two's complement)
- `SAT = 1`: saturate to the largest or smallest 16-bit value

`ROUND = 1` adds $2^{F-1}$ before the shift (round half up). `ROUND = 0` truncates (rounds toward negative infinity).

## Hardware

Both modules have the same ports and parameters:

```verilog
module fir #(N = 41, B_X = 16, B_COEF = 16, F = 17, ACC_W = 36,
             OUT_W = ACC_W - F, ROUND = 0, SAT = 0,
             COEF_FILE = "vectors/coeffs.mem")
  (input clk, rst, in_valid, input signed [B_X-1:0] x_in,
   output reg out_valid, output reg signed [OUT_W-1:0] y_out);
```

- **`rtl/fir.v` (direct form):** a 40-sample delay line, with all 41 products summed in one combinational block. Simple, but the critical path runs through the whole adder chain.
- **`rtl/fir_transposed.v` (transposed form):** the new sample is multiplied by every tap at once, and partial sums move through a chain of registers. Each stage has one multiply and one add, so the critical path is much shorter.

Both take a new sample when `in_valid` is high and produce its output one clock later with `out_valid` high. `rst` is synchronous and clears the delay line or partial sums. Coefficients load from `vectors/coeffs.mem` with `$readmemh`.

## Synthesis

`synth/run_synth.sh` synthesizes both forms with Yosys (`synth_ecp5`) and places and routes them with nextpnr-ecp5 on an LFE5U-45F in the CABGA381 package. The 45F is the smallest ECP5 with enough DSP blocks for 41 multipliers. `synth/fir_top.v` registers the inputs, so every timing path starts and ends at a flip-flop, with the default 19-bit output.

- **Direct form:** the critical path runs through the whole 41-input sum in one clock, so it tops out around 40 MHz. Yosys builds most of that sum out of LUTs.
- **Transposed form:** each stage is one multiply and one add. The critical path is the input register fanning out to all 41 multipliers, the multiplier itself, and one 36-bit add.

These numbers depend on the FPGA, the tool versions (tested with Yosys 0.33 and nextpnr-ecp5 0.6) and the placement seed, so treat them as a comparison between the two forms, not a guarantee.

## Repo layout

```
rtl/        fir.v (direct form), fir_transposed.v (transposed form)
tb/         tb_fir.v (self-checking testbench, either structure), bug_check.sh (planted-bug check)
synth/      fir_top.v (synthesis wrapper), run_synth.sh (Yosys + nextpnr-ecp5)
python/     design.py          Parks-McClellan design, writes h_float.npy
            firwin_baseline.py windowed design for comparison
            quantize.py        coefficient-width sweep
            fixed_point.py     bit-exact golden model (shared)
            gen_vectors.py     test inputs and expected outputs
            compare.py         compares Verilog output to the golden model
            snr_sweep.py       SNR vs data width
vectors/    coeffs.mem, coeffs_b10.mem, input.mem, expected outputs for each config
results/    plots
run_all.sh  runs every config on both structures
```

## How to run it

You need Python 3 with the packages in `requirements.txt`, and [Icarus Verilog](https://steveicarus.github.io/iverilog/) (tested with 12.0). Synthesis also needs Yosys and nextpnr-ecp5 (both come in the [OSS CAD Suite](https://github.com/YosysHQ/oss-cad-suite-build)).

```bash
pip install -r requirements.txt

# 1. Design, compare and sweep (the Python scripts run from python/)
cd python
python3 design.py
python3 firwin_baseline.py
python3 quantize.py
python3 snr_sweep.py

# 2. Make the test vectors and expected outputs
python3 gen_vectors.py
cd ..

# 3. Simulate both structures in every config and check against Python
bash run_all.sh

# 4. Optional: re-check the saved outputs in Python
cd python && python3 compare.py --all && cd ..

# 5. Synthesize both forms for ECP5 (a couple of minutes)
bash synth/run_synth.sh
```

To simulate one configuration and look at the waveform:

```bash
iverilog -g2005 -o sim rtl/fir.v tb/tb_fir.v      # add -DTRANSPOSED and use rtl/fir_transposed.v for the other form
vvp sim                                           # writes fir.vcd
gtkwave fir.vcd
```

## How it's verified

`gen_vectors.py` builds 1,364 input samples:

1. An impulse at half scale, so the first 41 outputs trace out the coefficients (scaled down by 8)
2. A 1 kHz tone plus a 10 kHz tone (one in the passband, one in the stopband)
3. 500 samples of uniform random noise
4. A DC step at half scale, which settles to the DC gain (0.984) times the input
5. A worst-case positive and a worst-case negative pattern (each sample at full scale with the sign of its tap), which force the largest possible output and test wrap and saturate

The golden model in `fixed_point.py` does the same integer math as the hardware: full-precision convolution, optional rounding, an arithmetic shift by $F$, then wrap or saturate to `OUT_W` bits.

The testbench feeds the inputs and checks on every clock that:

- each output matches the golden model whenever `out_valid` is high, with no X or Z bits
- `out_valid` goes high exactly one clock after each accepted input, and at no other time
- the number of outputs equals the number of inputs

It can also drop `in_valid` at random (about 1 clock in 3, with junk on `x_in`) to prove the filter only moves on real samples, and reset in the middle of a stream to prove the reset clears it.

| Config | Coefficient bits | `OUT_W` | `ROUND` | `SAT` |
|---|---|---|---|---|
| o19_trunc_wrap | 16 | 19 | 0 | 0 |
| o19_round_wrap | 16 | 19 | 1 | 0 |
| o17_trunc_wrap | 16 | 17 | 0 | 0 |
| o17_round_sat | 16 | 17 | 1 | 1 |
| o16_trunc_wrap | 16 | 16 | 0 | 0 |
| o16_trunc_sat | 16 | 16 | 0 | 1 |
| o16_round_wrap | 16 | 16 | 1 | 0 |
| o16_round_sat | 16 | 16 | 1 | 1 |
| c10_o19_trunc_wrap | 10 | 19 | 0 | 0 |

`run_all.sh` runs each of the 9 configs on both structures with `in_valid` held high and with random gaps (36 runs), plus a mid-stream reset with gaps on each structure (2 runs). That's 38 runs and 53,232 checked outputs.

To make sure the testbench really catches bugs, `tb/bug_check.sh` plants 7 bugs in the direct form, one at a time. It catches 5: a delay line that shifts on idle clocks, `out_valid` stuck high, a reset that doesn't clear the delay line, a wrong saturation limit and a dropped tap. The other 2 change no outputs on these vectors: a logical instead of arithmetic shift (the bits that differ are cut off anyway), and an extra 1 added before rounding (it only matters when the low 17 bits land on one exact value).

## Next steps

- Fold the symmetric taps to cut the multipliers from 41 to 21
- Register the multiplier outputs in the transposed form, since the multiply is now the critical path
- Pipeline the direct form's adder tree
- Run it on an FPGA with real audio in and out
