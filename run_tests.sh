#!/bin/sh
# Runs every test bench with Icarus Verilog. Run from this folder.
# Each bench prints a last line with PASS or FAIL (older unit benches
# print PASSED or FAILED); this script counts them.
#   ./run_tests.sh            all tests
#   ./run_tests.sh RV_UART    only the tests named
mkdir -p build
(cd firmware && make -s all) > build/firmware.log 2>&1 || { echo "firmware build failed, see build/firmware.log"; exit 1; }
ALL=$(grep -v '^//' filelist.f)
R=tb/ref
pass=0; fail=0
for t in tb/*_tb.v; do
    m=$(basename $t .v | sed 's/_tb$//')
    if [ $# -gt 0 ]; then case " $* " in *" $m "*) ;; *) continue ;; esac; fi
    case $m in
        RV_HELLO|RV_TRAPS|RV_JTAG_FLASH|RV_SYSTEM*) src="$ALL" ;;
        RV_DMA)         src="rtl/RV_DMA.v rtl/RV_DMA_CH.v rtl/RV_DMA_FLASH.v rtl/RV_CRC16_BYTE.v rtl/RV_SPI_FLASH.v" ;;
        RV_SPI_LOADER)  src="rtl/RV_SPI_LOADER.v rtl/RV_SPI_FLASH.v" ;;
        RVDB_DTM)       src="rtl/RVDB_JTAG_TAP.v rtl/RVDB_DTM.v" ;;
        RV_DECODE)      src="rtl/RV_DECODE.v $R/REF_RV_DECODER.v $R/REF_RV_IMM_GEN.v $R/REF_RV_CSR_MUX.v" ;;
        RV_EXEC)        src="rtl/RV_EXEC.v rtl/RV_ALU.v $R/REF_RV_OPERAND_MUX.v $R/REF_RV_ALU.v $R/REF_RV_BRANCH_CMP.v $R/REF_RV_CSR_MUX.v" ;;
        RV_MEM)         src="rtl/RV_MEM.v $R/REF_RV_LSU.v $R/REF_RV_ATOMIC.v" ;;
        RV_XICRC)       src="rtl/RV_XICRC.v rtl/RV_CRC16_BYTE.v $R/REF_RV_XICRC.v" ;;
        RV_REGFILE)     src="rtl/RV_REGFILE.v rtl/RV_CLK_GATE.v rtl/RV_LATCH32.v" ;;
        *)              src="rtl/$m.v" ;;
    esac
    r=$(iverilog -g2012 -o build/t.vvp $t $src 2>&1 && vvp -n build/t.vvp | grep -E "^(PASS|FAIL)" | tail -1)
    [ -n "$r" ] || r="FAIL (no result line)"
    echo "$m: $r"
    case "$r" in PASS*) pass=$((pass+1)) ;; *) fail=$((fail+1)) ;; esac
done
echo "$pass passed, $fail failed"
[ $fail -eq 0 ]
