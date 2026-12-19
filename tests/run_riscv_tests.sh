#!/usr/bin/env bash
# Build and run the official riscv-tests (rv32ui + rv32um) on the Kite RTL.
#   usage: tests/run_riscv_tests.sh [extra iverilog defines, e.g. -DKITE_GATE_ALU]
set -u
cd "$(dirname "$0")/.."
T=tests/riscv-tests
B=build/riscv-tests
mkdir -p $B
VVP=$B/tb_soc.vvp
iverilog -g2012 "$@" -o $VVP -f rtl/files.f sim/tb/tb_soc.v || exit 1
pass=0; fail=0; failed=""
for src in $T/rv32ui/*.S $T/rv32um/*.S; do
    name=$(basename $(dirname $src))-$(basename $src .S)
    case $name in rv32ui-ma_data) continue;; esac   # needs misaligned-access emulation
    clang --target=riscv32 -march=rv32im_zicsr -mabi=ilp32 -nostdlib -fuse-ld=lld \
          -I$T/env -I$T/macros/scalar -T sw/common/link.ld $src -o $B/$name.elf 2>/dev/null || { echo "BUILD FAIL $name"; fail=$((fail+1)); continue; }
    llvm-objcopy -O binary $B/$name.elf $B/$name.bin
    python3 tools/elf2hex.py $B/$name.bin $B/$name.hex
    out=$(vvp -n $VVP +firmware=$B/$name.hex +max_cycles=200000 +quiet)
    res=$(echo "$out" | grep -E "PASS|FAIL|TIMEOUT" | tail -1)
    stats=$(echo "$out" | grep -o "after.*" | head -1)
    if echo "$res" | grep -q PASS; then
        pass=$((pass+1)); printf "  PASS  %-20s %s\n" $name "$stats"
    else
        fail=$((fail+1)); failed="$failed $name"; printf "  FAIL  %-20s %s\n" $name "$(echo "$out" | grep -E 'exit|TIMEOUT')"
    fi
done
echo "riscv-tests: $pass passed, $fail failed$failed"
[ $fail -eq 0 ]
