# vivado -mode batch -source scripts/build.tcl -tclargs <firmware.mem> <CLK_MHZ> <out dir>
# Exits non-zero (and writes no bitstream) if timing is not met.
lassign $argv mem mhz out
set root [file normalize [file join [file dirname [info script]] ..]]
set rtl  [file normalize $root/../../rtl]
set cells [file normalize $root/../../shared/three_sipp_esr/rtl]
file mkdir $out
file copy -force [file normalize $mem] $out/firmware.mem
cd $out
read_verilog -sv [list $cells/three_sipp_esr_pkg.sv $cells/three_sipp_esr_csr.sv $cells/three_sipp_esr_rvc.sv]
read_verilog -sv [list $rtl/ss2w_pkg.sv $rtl/ss2w_alu.sv $rtl/ss2w_div.sv $rtl/ss2w_regfile.sv $rtl/ss2w_fetch.sv $rtl/ss2w_core.sv $root/rtl/arty_soc.sv $root/rtl/arty_top.sv]
read_xdc $root/rtl/arty_a7_100t.xdc
# even and odd words go to separate block RAM banks (rtl/arty_soc.sv)
set f [open firmware.mem]; set words [split [string trim [read $f]] "\n"]; close $f
set e [open firmware.mem.even w]; set o [open firmware.mem.odd w]
foreach {a b} $words { puts $e $a; puts $o $b }
close $e; close $o
read_mem [list firmware.mem.even firmware.mem.odd]
synth_design -top arty_top -part xc7a100tcsg324-1 -include_dirs [list $cells $rtl] -generic CLK_MHZ=$mhz
# Placement, optimisation and routing work against 0.4 ns of extra margin; the final reports do not.
set ck [get_clocks -of_objects [get_pins -hier -filter {NAME =~ *u_bufg/O}]]
set_clock_uncertainty -setup 0.4 $ck
opt_design -directive Explore
place_design -directive ExtraTimingOpt
phys_opt_design -directive AggressiveExplore
route_design -directive AggressiveExplore
phys_opt_design -directive AggressiveExplore
route_design -directive Explore          ;# the optimisation can leave nets unrouted
set_clock_uncertainty -setup 0 $ck
report_utilization     -file util.rpt
report_utilization     -hierarchical -file util_hier.rpt
report_timing_summary  -file timing.rpt
report_timing -max_paths 30 -nworst 1 -unique_pins -file paths.rpt
write_checkpoint -force routed.dcp      ;# polish.tcl can go on from here
set wns [get_property SLACK [get_timing_paths -max_paths 1 -setup]]
set whs [get_property SLACK [get_timing_paths -max_paths 1 -hold]]
puts "RESULT clk=${mhz}MHz WNS=$wns WHS=$whs"
if {$wns < 0 || $whs < 0} { puts "ERROR: timing not met, do not use this bitstream"; exit 1 }
write_bitstream -force core.bit
