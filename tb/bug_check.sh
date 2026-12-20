#!/usr/bin/env bash
# Plants one bug at a time in a copy of the direct form and checks that the testbench fails.
# Run from the repo root after python/gen_vectors.py:  bash tb/bug_check.sh
N=$(grep N_SAMPLES vectors/params.txt | cut -d= -f2 | tr -d '\r')
work=$(mktemp -d)

try() {   # description, sed expression, testbench plusargs, extra iverilog flags
  sed "$2" rtl/fir.v > "$work/fir_bug.v"
  if cmp -s rtl/fir.v "$work/fir_bug.v"; then echo "$1: bug not planted (sed matched nothing)"; return; fi
  iverilog -g2005 -o "$work/sim" -Ptb_fir.N_SAMPLES="$N" $4 "$work/fir_bug.v" tb/tb_fir.v || return
  result=$(vvp -n "$work/sim" +ACT="$work/act.txt" $3 | grep -E "PASS|FAIL")
  if echo "$result" | grep -q FAIL; then echo "CAUGHT   $1"; else echo "MISSED   $1"; fi
}

try "delay line shifts on idle clocks" 's/if (in_valid) begin \/\/ only advance/if (1) begin \/\/ only advance/' \
    "+GAPS=1 +EXP=vectors/configs/exp_o19_trunc_wrap.txt"
try "out_valid stuck high" 's/out_valid <= in_valid;/out_valid <= 1;/' \
    "+EXP=vectors/configs/exp_o19_trunc_wrap.txt"
try "reset doesn't clear the delay line" 's/dly\[i\] <= {B_X{1.b0}};/;/' \
    "+GAPS=2 +MIDRESET=700 +EXP=vectors/configs/exp_o19_trunc_wrap.txt"
try "wrong saturation limit" "s/MAX_OUT = {1'b0, {(OUT_W-1){1'b1}}}/MAX_OUT = {2'b00, {(OUT_W-2){1'b1}}}/" \
    "+EXP=vectors/configs/exp_o16_trunc_sat.txt" "-Ptb_fir.OUT_W=16 -Ptb_fir.SAT=1"
try "last tap dropped" 's/k < N; k = k + 1) \/\/ loops/k < N-1; k = k + 1) \/\/ loops/' \
    "+EXP=vectors/configs/exp_o19_trunc_wrap.txt"
try "logical instead of arithmetic shift" 's/acc_r >>> F/acc_r >> F/' \
    "+EXP=vectors/configs/exp_o19_trunc_wrap.txt"
try "extra 1 added before rounding" 's/<< (F-1))/<< (F-1)) + 1/' \
    "+EXP=vectors/configs/exp_o16_round_wrap.txt" "-Ptb_fir.OUT_W=16 -Ptb_fir.ROUND=1"
rm -rf "$work"
