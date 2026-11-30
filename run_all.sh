N_SAMPLES=$(grep N_SAMPLES vectors/params.txt | cut -d= -f2)
mkdir -p vectors/configs

configs=(
  "o19_trunc_wrap 19 0 0"
  "o16_trunc_wrap 16 0 0"
  "o16_trunc_sat  16 0 1"
  "o16_round_wrap 16 1 0"
  "o16_round_sat  16 1 1"
)

fails=0
for c in "${configs[@]}"; do
  read -r name out_w rnd sat <<< "$c"
  rm -f sim_cfg
  if ! iverilog -g2005 -o sim_cfg \
       -Ptb_fir.N_SAMPLES="$N_SAMPLES" -Ptb_fir.OUT_W="$out_w" \
       -Ptb_fir.ROUND="$rnd" -Ptb_fir.SAT="$sat" \
       rtl/fir.v tb/tb_fir.v; then
    echo "[$name] COMPILE FAILED"; fails=$((fails + 1)); continue
  fi
  result=$(vvp sim_cfg +EXP="vectors/configs/exp_$name.txt" \
                       +ACT="vectors/configs/act_$name.txt" | grep -E "PASS|FAIL|Mismatch")
  echo "$result"
  echo "$result" | grep -q PASS || fails=$((fails + 1))
done
rm -f sim_cfg

echo
if [ "$fails" -eq 0 ]; then echo "ALL CONFIGS PASS"; else echo "$fails CONFIG(S) FAILED"; fi