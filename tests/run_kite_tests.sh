#!/usr/bin/env bash
# Kite-specific tests written for the kasm assembler: privilege modes,
# base/bounds protection, timer/software/external interrupts, UART.
# Each test runs on the RTL (Icarus); tests without interrupts also run on the
# golden ISS (kiss.py) as a cross-check of the test itself.
set -u
cd "$(dirname "$0")/.."
B=build/kite-tests
mkdir -p $B
iverilog -g2012 "$@" -o $B/tb_soc.vvp -f rtl/files.f sim/tb/tb_soc.v || exit 1
pass=0; fail=0
for src in tests/isa/*.S; do
    t=$(basename $src .S)
    python3 tools/kasm.py $src -o $B/$t.hex -l $B/$t.lst > /dev/null || { echo "  ASM FAIL $t"; fail=$((fail+1)); continue; }
    extra=""
    [ -f tests/isa/$t.in ] && extra="+uart_in=tests/isa/$t.in"
    out=$(vvp -n $B/tb_soc.vvp +firmware=$B/$t.hex +max_cycles=400000 $extra 2>&1 | grep -v readmemh)
    stats=$(echo "$out" | grep -o "after.*" | head -1)
    uart=$(echo "$out" | grep -vE "^\[tb\]|finish|^$" | tr -d '\n' | head -c 40)
    if echo "$out" | grep -q "\[tb\] PASS"; then
        pass=$((pass+1)); printf "  PASS  %-12s %s  %s\n" $t "$stats" "${uart:+uart: \"$uart\"}"
    else
        fail=$((fail+1)); printf "  FAIL  %-12s %s\n" $t "$(echo "$out" | grep -E 'exit|TIMEOUT')"
    fi
    case $t in hello|priv_umode)
        if python3 tools/kiss.py $B/$t.hex --quiet > /dev/null 2>&1; then echo "        (golden ISS agrees)"; else echo "        ISS FAIL"; fail=$((fail+1)); fi;;
    esac
done
echo "kite tests: $pass passed, $fail failed"
[ $fail -eq 0 ]
