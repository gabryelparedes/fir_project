#!/usr/bin/env bash
# Runs every config on both filter structures, with and without gaps in in_valid,
# plus a mid-stream reset on each structure, and checks each run against the Python golden model.
# Run from the repo root:  bash run_all.sh
# Configs come from vectors/configs/list.txt (written by python/gen_vectors.py).

N_SAMPLES=$(grep N_SAMPLES vectors/params.txt | cut -d= -f2 | tr -d '\r')
if [ -z "$N_SAMPLES" ] || [ ! -f vectors/configs/list.txt ]; then
  echo "Test vectors missing -- run python/gen_vectors.py first (from the python/ folder)"
  exit 1
fi

structures=(
  "direct     -DDIRECT     rtl/fir.v"
  "transposed -DTRANSPOSED rtl/fir_transposed.v"
)
modes=(
  "plain    "
  "gaps     +GAPS=1"
)

runs=0; fails=0; outputs=0
run_one() {   # label, sflag, sfile, name, b_coef, f, out_w, rnd, sat, coef_file, act, extra plusargs
  local label=$1 sflag=$2 sfile=$3 name=$4 b=$5 f=$6 out_w=$7 rnd=$8 sat=$9 coef=${10} act=${11} extra=${12}
  rm -f sim_cfg
  if ! iverilog -g2005 -o sim_cfg "$sflag" \
       -Ptb_fir.N_SAMPLES="$N_SAMPLES" -Ptb_fir.OUT_W="$out_w" \
       -Ptb_fir.ROUND="$rnd" -Ptb_fir.SAT="$sat" \
       -Ptb_fir.B_COEF="$b" -Ptb_fir.F="$f" -Ptb_fir.COEF_FILE="\"$coef\"" \
       "$sfile" tb/tb_fir.v; then
    echo "[$label] COMPILE FAILED"; fails=$((fails + 1)); runs=$((runs + 1)); return
  fi
  result=$(vvp -n sim_cfg +EXP="vectors/configs/exp_$name.txt" +ACT="$act" $extra | grep -E "PASS|FAIL|Mismatch|Timing")
  echo "$result"
  runs=$((runs + 1))
  if echo "$result" | grep -q PASS; then
    outputs=$((outputs + $(echo "$result" | grep -oE 'all [0-9]+' | grep -oE '[0-9]+')))
  else
    fails=$((fails + 1))
  fi
}

for st in "${structures[@]}"; do
  read -r sname sflag sfile <<< "$st"
  echo "== $sname form =="
  while read -r name b f out_w rnd sat coef; do
    [ -z "$name" ] && continue
    for m in "${modes[@]}"; do
      read -r mname mflag <<< "$m"
      act="vectors/configs/act_${sname}_${name}.txt"
      [ "$mname" != plain ] && act="vectors/configs/act_${sname}_${name}_${mname}.txt"
      run_one "$sname $name $mname" "$sflag" "$sfile" "$name" "$b" "$f" "$out_w" "$rnd" "$sat" "$coef" "$act" "$mflag"
    done
  done < vectors/configs/list.txt
  # Reset in the middle of the stream (after 700 samples), default config, with gaps
  read -r name b f out_w rnd sat coef < vectors/configs/list.txt
  run_one "$sname $name midreset" "$sflag" "$sfile" "$name" "$b" "$f" "$out_w" "$rnd" "$sat" "$coef" \
          "vectors/configs/act_${sname}_${name}_midreset.txt" "+GAPS=2 +MIDRESET=700"
done
rm -f sim_cfg

echo
echo "$runs runs, $outputs outputs checked"
if [ "$fails" -eq 0 ]; then echo "ALL RUNS PASS (both structures)"; else echo "$fails RUN(S) FAILED"; exit 1; fi
