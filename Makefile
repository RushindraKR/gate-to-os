# =============================================================================
# Kite gate-to-OS stack -- top-level flows
# -----------------------------------------------------------------------------
#   make all          everything below that is fast (tests + OS boot)
#   make test         unit + riscv-tests + priv/irq tests + co-simulation
#   make test-unit    gate-level adder / ALU equivalence (Icarus)
#   make test-riscv   official riscv-tests rv32ui + rv32um (Icarus)
#   make test-priv    Kite privilege / interrupt / UART tests (kasm + Icarus)
#   make cosim        constrained-random RTL vs golden ISS (SEEDS=1-150) + gate-ALU run
#   make sw           build KiteOS (kernel + user image)
#   make verilator    build the Verilator "virtual board"
#   make os           boot KiteOS and run the scripted demo session
#   make os-gate      same, with the gate-level ALU (KITE_GATE_ALU)
#   make os-netlist   same, on the synthesized gate-level netlist of the core
#   make os-nobp      same, with the branch predictor disabled (for comparison)
#   make shell        interactive KiteOS shell on the virtual board
#   make synth        Yosys: generic gates, NAND-cell mapping, iCE40 + ECP5
#   make pnr          nextpnr-ecp5 place & route -> Fmax
#   make gatesim      run riscv-tests on the synthesized gate-level netlist
#   make waves        VCD waveforms + rendered PNGs for the docs
#   make report       regenerate figures and the PDF report
# =============================================================================
SHELL   := /bin/bash
B       := build
SEEDS   ?= 1-150
VFLAGS  := --cc --exe --build -j 4 -O3 --trace -Wno-fatal -Wno-lint -Wno-style \
           --top-module kite_soc -GUART_DIV=8 -CFLAGS "-O2 -DUART_DIV=8" -Irtl/core
RTL     := $(shell grep -v incdir rtl/files.f)

.PHONY: all test test-unit test-riscv test-priv cosim sw verilator os os-gate os-nobp os-netlist shell \
        synth pnr gatesim waves report clean

all: test os

test: test-unit test-riscv test-priv cosim

test-unit:
	@mkdir -p $(B) results
	iverilog -g2012 -Irtl/core -o $(B)/tb_gate_alu.vvp rtl/gates/*.v rtl/core/kite_alu.v tests/unit/tb_gate_alu.v
	vvp -n $(B)/tb_gate_alu.vvp | tee results/unit_gate_alu.log | grep -E "equivalence"

test-riscv:
	@mkdir -p results
	tests/run_riscv_tests.sh 2>&1 | tee results/riscv_tests.log | tail -1
	tests/run_riscv_tests.sh -DKITE_GATE_ALU 2>&1 | tee results/riscv_tests_gate_alu.log | tail -1

test-priv:
	@mkdir -p results
	tests/run_kite_tests.sh 2>&1 | tee results/kite_tests.log | tail -1

cosim:
	@mkdir -p results
	python3 tools/cosim.py --seeds $(SEEDS) 2>&1 | tee results/cosim.log | tail -1
	python3 tools/cosim.py --seeds 1001-1020 --defines=-DKITE_GATE_ALU --out build/cosim-gate 2>&1 \
	    | tee results/cosim_gate_alu.log | tail -1

sw:
	$(MAKE) -C sw

verilator: $(B)/verilator/Vkite_soc

$(B)/verilator/Vkite_soc: $(RTL) sim/verilator/sim_main.cpp
	verilator $(VFLAGS) $(RTL) $(CURDIR)/sim/verilator/sim_main.cpp --Mdir $(B)/verilator -o Vkite_soc

$(B)/verilator-gate/Vkite_soc: $(RTL) sim/verilator/sim_main.cpp
	verilator $(VFLAGS) -DKITE_GATE_ALU $(RTL) $(CURDIR)/sim/verilator/sim_main.cpp --Mdir $(B)/verilator-gate -o Vkite_soc

$(B)/verilator-nobp/Vkite_soc: $(RTL) sim/verilator/sim_main.cpp
	verilator $(VFLAGS) -GBP_ENABLE=0 $(RTL) $(CURDIR)/sim/verilator/sim_main.cpp --Mdir $(B)/verilator-nobp -o Vkite_soc

os: sw verilator
	@mkdir -p results
	$(B)/verilator/Vkite_soc +firmware=$(B)/sw/kiteos.hex --script sim/scripts/demo.txt \
	    --prompt 'kite$$ ' --log results/kiteos_demo.log

os-gate: sw $(B)/verilator-gate/Vkite_soc
	@mkdir -p results
	$(B)/verilator-gate/Vkite_soc +firmware=$(B)/sw/kiteos.hex --script sim/scripts/demo.txt \
	    --prompt 'kite$$ ' --log results/kiteos_demo_gate_alu.log

os-nobp: sw $(B)/verilator-nobp/Vkite_soc
	@mkdir -p results
	$(B)/verilator-nobp/Vkite_soc +firmware=$(B)/sw/kiteos.hex --script sim/scripts/demo.txt \
	    --prompt 'kite$$ ' --log results/kiteos_demo_nobp.log

NETLIST_SRC := synth/out/kite_core_netlist.v /usr/share/yosys/simcells.v rtl/soc/kite_fifo.v \
               rtl/soc/kite_ram.v rtl/soc/kite_clint.v rtl/soc/kite_uart.v rtl/soc/kite_soc.v

$(B)/verilator-netlist/Vkite_soc: synth/out/kite_core_netlist.v sim/verilator/sim_main.cpp
	verilator --cc --exe --build -j 4 -O1 -Wno-fatal -Wno-lint -Wno-style --top-module kite_soc \
	    -GUART_DIV=8 -CFLAGS "-O1 -DUART_DIV=8" -DKITE_GATE_NETLIST -Irtl/core $(NETLIST_SRC) \
	    $(CURDIR)/sim/verilator/sim_main.cpp --Mdir $(B)/verilator-netlist -o Vkite_soc

os-netlist: sw $(B)/verilator-netlist/Vkite_soc
	@mkdir -p results
	$(B)/verilator-netlist/Vkite_soc +firmware=$(B)/sw/kiteos.hex --script sim/scripts/demo.txt \
	    --prompt 'kite$$ ' --log results/kiteos_demo_gate_netlist.log

shell: sw verilator
	$(B)/verilator/Vkite_soc +firmware=$(B)/sw/kiteos.hex --interactive --max-cycles 100000000000

synth:
	@mkdir -p results
	cd synth && ./run_synth.sh 2>&1 | tee ../results/synth.log | grep -E "^\[synth\]"

pnr:
	cd synth && ./run_pnr.sh 2>&1 | tee ../results/pnr.log | grep -E "^\[pnr\]|Max frequency"

gatesim:
	cd synth && ./run_gatesim.sh 2>&1 | tee ../results/gatesim.log | tail -3

waves:
	python3 tools/make_waves.py

report:
	python3 report/make_figures.py
	python3 report/build_report.py

clean:
	rm -rf build/riscv-tests build/cosim build/cosim-gate build/waves build/kite-tests build/gatesim build/verilator build/verilator-gate build/verilator-nobp build/verilator-netlist build/sw
