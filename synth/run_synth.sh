#!/usr/bin/env bash
# Synthesizes both filter structures for a Lattice ECP5 FPGA with the open-source flow
# (Yosys for synthesis, nextpnr-ecp5 for place and route) and prints the post-route fmax.
# Target: LFE5U-45F, CABGA381 package (the 41 multipliers need more than the 28 DSPs on a 25F).
# Run from the repo root:  bash synth/run_synth.sh [seed]
# Results vary a little with the placement seed and the tool versions.

set -e
SEED=${1:-1}
mkdir -p build

for st in direct transposed; do
  if [ "$st" = direct ]; then flag=-DDIRECT; src=rtl/fir.v; else flag=-DTRANSPOSED; src=rtl/fir_transposed.v; fi

  yosys -q -l "build/yosys_$st.log" \
        -p "read_verilog $flag $src synth/fir_top.v; synth_ecp5 -top fir_top -json build/fir_$st.json; tee -o build/util_$st.txt stat"

  nextpnr-ecp5 --45k --package CABGA381 --json "build/fir_$st.json" \
               --lpf-allow-unconstrained --freq 100 --seed "$SEED" --timing-allow-fail \
               > "build/pnr_$st.log" 2>&1

  fmax=$(grep -E "Max frequency for clock" "build/pnr_$st.log" | tail -1 | grep -oE "[0-9.]+ MHz" | head -1)
  echo "== $st form: post-route fmax $fmax (seed $SEED) =="
  grep -E "LUT4|CCU2C|MULT18X18D|TRELLIS_FF" "build/util_$st.txt"
done
