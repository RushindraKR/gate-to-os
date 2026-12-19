#!/usr/bin/env bash
# Place & route the full SoC (with KiteOS in block RAM) on an ECP5-85F (ULX3S)
# and report the maximum clock frequency; produce a bitstream if ecppack exists.
set -e
cd "$(dirname "$0")"
[ -f out/ulx3s_ecp5.json ] || { echo "run run_synth.sh first"; exit 1; }
echo "[pnr] nextpnr-ecp5 --85k --package CABGA381"
nextpnr-ecp5 --85k --package CABGA381 --json out/ulx3s_ecp5.json --lpf ../rtl/fpga/ulx3s.lpf \
    --textcfg out/ulx3s.config --freq 20 --seed 1 > out/pnr.log 2>&1
grep -E "Max frequency for clock|Info: Device utilisation" -A32 out/pnr.log | grep -E "Max frequency|TRELLIS_COMB|TRELLIS_FF|DP16KD|MULT18X18D|EHXPLLL" | sed 's/^Info: */[pnr] /' | tail -9
if command -v ecppack > /dev/null; then
    ecppack out/ulx3s.config out/kite_ulx3s.bit && echo "[pnr] bitstream: synth/out/kite_ulx3s.bit"
elif command -v yowasp-ecppack > /dev/null; then          # pip install yowasp-nextpnr-ecp5
    yowasp-ecppack out/ulx3s.config out/kite_ulx3s.bit && echo "[pnr] bitstream: synth/out/kite_ulx3s.bit"
else
    echo "[pnr] ecppack (prjtrellis) not installed: stopping at the routed config out/ulx3s.config"
fi
