#!/usr/bin/env bash
# Gate-level simulation: the synthesized netlist of kite_core (yosys generic
# gates + flip-flops, out/kite_core_netlist.v) is dropped into the SoC in place
# of the RTL core and must pass the same programs.
set -u
cd "$(dirname "$0")/.."
[ -f synth/out/kite_core_netlist.v ] || { echo "run synth/run_synth.sh first"; exit 1; }
B=build/gatesim
mkdir -p $B
SOC="rtl/soc/kite_fifo.v rtl/soc/kite_ram.v rtl/soc/kite_clint.v rtl/soc/kite_uart.v rtl/soc/kite_soc.v"
SIMCELLS=$( (yosys-config --datdir 2>/dev/null || echo /usr/share/yosys) | tail -1)/simcells.v
iverilog -g2012 -DKITE_GATE_NETLIST -Irtl/core -o $B/tb.vvp synth/out/kite_core_netlist.v $SIMCELLS $SOC sim/tb/tb_soc.v || exit 1
pass=0; fail=0
progs="build/kite-tests/hello build/kite-tests/priv_umode build/kite-tests/irq_timer"
for t in add addi and beq bge bltu jal jalr lb lh lw sb sh sw sll sra srl slt sltu sub xor lui auipc fence_i; do
    progs="$progs build/riscv-tests/rv32ui-$t"
done
for t in mul mulh mulhsu mulhu div divu rem remu; do progs="$progs build/riscv-tests/rv32um-$t"; done
for p in $progs; do
    [ -f $p.hex ] || { echo "  SKIP $(basename $p) (build the RTL tests first)"; continue; }
    out=$(vvp -n $B/tb.vvp +firmware=$p.hex +max_cycles=60000 +quiet 2>&1)
    if echo "$out" | grep -q "\[tb\] PASS"; then
        pass=$((pass+1)); printf "  PASS  %-22s %s\n" $(basename $p) "$(echo "$out" | grep -o 'after.*')"
    else
        fail=$((fail+1)); printf "  FAIL  %-22s %s\n" $(basename $p) "$(echo "$out" | grep -E 'exit|TIMEOUT' | head -1)"
    fi
done
echo "gate-level netlist simulation: $pass passed, $fail failed"
[ $fail -eq 0 ]
