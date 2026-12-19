#!/usr/bin/env bash
# Logic synthesis of the Kite core with Yosys:
#   1. generic gates  (AND/NAND/OR/NOR/XOR/XNOR/MUX/NOT + DFF)  -> logic depth
#   2. kite_cells.lib (NAND2/NOR2/INV/AOI/OAI/XOR/MUX/DFF)      -> area in transistors
#   3. gate-level netlist for simulation (yosys simcells)       -> out/kite_core_netlist.v
#   4. ALU study: behavioural ALU vs hand-built gate ALU, Kogge-Stone vs ripple adder
#   5. FPGA: iCE40 (core only) and ECP5-85F (full SoC)
set -e
cd "$(dirname "$0")"
mkdir -p out
RTL_CORE="../rtl/gates/cells.v ../rtl/gates/adders.v ../rtl/gates/gate_alu.v ../rtl/core/kite_alu.v \
 ../rtl/core/kite_regfile.v ../rtl/core/kite_decode.v ../rtl/core/kite_muldiv.v ../rtl/core/kite_csr.v \
 ../rtl/core/kite_bpu.v ../rtl/core/kite_core.v"
RTL_SOC="$RTL_CORE ../rtl/soc/kite_fifo.v ../rtl/soc/kite_ram.v ../rtl/soc/kite_clint.v ../rtl/soc/kite_uart.v ../rtl/soc/kite_soc.v"

echo "[synth] 1/5 core -> generic gate library"
yosys -q -l out/core_generic.log -p "
  read_verilog -I../rtl/core -DSYNTHESIS $RTL_CORE
  synth -top kite_core -flatten
  abc -g AND,NAND,OR,NOR,XOR,XNOR,MUX
  opt_clean
  tee -o out/core_generic_stat.txt stat
  tee -o out/core_generic_ltp.txt ltp -noff
  write_verilog -noattr out/kite_core_netlist.v
"
grep -E "Number of cells|\\\$_" out/core_generic_stat.txt | sed 's/^/[synth]    /'
grep "Longest topological path" out/core_generic_ltp.txt | sed 's/^/[synth]    /'

echo "[synth] 2/5 core -> kite_cells.lib (transistor-count area)"
yosys -q -l out/core_lib.log -p "
  read_verilog -I../rtl/core -DSYNTHESIS $RTL_CORE
  synth -top kite_core -flatten
  dfflegalize -cell \$_DFF_P_ 01
  dfflibmap -liberty kite_cells.lib
  abc -liberty kite_cells.lib
  opt_clean
  tee -o out/core_lib_stat.txt stat -liberty kite_cells.lib
"
grep -E "Number of cells|Chip area|   [A-Z0-9]+ " out/core_lib_stat.txt | sed 's/^/[synth]    /'

echo "[synth] 3/5 per-module breakdown (hierarchical, generic gates)"
yosys -q -l out/core_hier.log -p "
  read_verilog -I../rtl/core -DSYNTHESIS $RTL_CORE
  hierarchy -top kite_core
  synth -top kite_core
  abc -g AND,NAND,OR,NOR,XOR,XNOR,MUX
  opt_clean
  tee -o out/core_hier_stat.txt stat
"

echo "[synth] 4/5 ALU / adder study"
for top in kite_alu gate_alu ks_adder32 rca32; do
  yosys -q -p "
    read_verilog -I../rtl/core -DSYNTHESIS ../rtl/gates/cells.v ../rtl/gates/adders.v ../rtl/gates/gate_alu.v ../rtl/core/kite_alu.v
    synth -top $top -flatten -noabc
    design -save structural
    tee -o out/study_${top}_ltp.txt ltp
    design -load structural
    abc -liberty kite_cells.lib
    opt_clean
    tee -o out/study_${top}_stat.txt stat -liberty kite_cells.lib
  "
  cells=$(grep "Number of cells" out/study_${top}_stat.txt | tail -1 | awk '{print $4}')
  area=$(grep "Chip area" out/study_${top}_stat.txt | awk '{printf "%d", $NF}')
  depth=$(grep "Longest topological path" out/study_${top}_ltp.txt | sed 's/.*length=\([0-9]*\).*/\1/')
  echo "[synth]    $top: $cells cells, $area transistors, structural logic depth $depth gates"
done

echo "[synth] 5/5 FPGA mapping"
yosys -q -l out/ice40.log -p "
  read_verilog -I../rtl/core -DSYNTHESIS $RTL_CORE
  synth_ice40 -top kite_core -dsp
  tee -o out/ice40_core_stat.txt stat
"
grep -E "^ +SB_" out/ice40_core_stat.txt | awk '{print "[synth]    ice40 core " $1 ": " $2}'
yosys -q -l out/ecp5.log -p "
  read_verilog -I../rtl/core -DSYNTHESIS $RTL_SOC ../rtl/fpga/ulx3s_top.v
  synth_ecp5 -top ulx3s_top -json out/ulx3s_ecp5.json
  tee -o out/ecp5_soc_stat.txt stat
"
grep -E "^ +(LUT4|TRELLIS_FF|DP16KD|MULT18X18D|CCU2C|TRELLIS_DPR16X4|ALU54B)" out/ecp5_soc_stat.txt | awk '{print "[synth]    ecp5 soc " $1 ": " $2}'
echo "[synth] done"
