# vivado -mode batch -source polish.tcl -tclargs <MHz>   in the output directory of build.tcl: reopen the routed design and work on the last failing paths
set mhz [lindex $argv 0]; 
open_checkpoint routed.dcp
set ck [get_clocks -of_objects [get_pins -hier -filter {NAME =~ *u_bufg/O}]]
proc wns {} { return [get_property SLACK [get_timing_paths -max_paths 1 -setup]] }
proc whs {} { return [get_property SLACK [get_timing_paths -max_paths 1 -hold]] }
set_clock_uncertainty -setup 0 $ck
proc open_nets {} { set r [report_route_status -return_string]; set n 0; foreach k {"unrouted nets" "with routing errors"} { if {[regexp "$k\\D*(\\d+)" $r - v]} { incr n $v } }; return $n }
puts "POLISH opened WNS=[wns] WHS=[whs] open nets=[open_nets]"
puts [report_route_status -return_string]
route_design -directive Explore
puts "POLISH routed WNS=[wns] WHS=[whs] open nets=[open_nets]"
foreach {po ro} {AggressiveExplore Explore AggressiveFanoutOpt AggressiveExplore AlternateFlowWithRetiming NoTimingRelaxation AddRetime MoreGlobalIterations AggressiveExplore HigherDelayCost} {
  if {[wns] >= 0 && [whs] >= 0 && [open_nets] == 0} break
  set_clock_uncertainty -setup 0.1 $ck
  # unroute the worst paths, optimise, route again
  set n [get_nets -quiet -of_objects [get_timing_paths -max_paths 60 -slack_lesser_than 0.05 -setup] -filter {TYPE == SIGNAL}]
  if {[llength $n]} { catch {route_design -unroute -nets $n} }
  phys_opt_design -directive $po
  route_design -directive $ro
  phys_opt_design -directive AggressiveExplore
  route_design -directive Explore
  set_clock_uncertainty -setup 0 $ck
  puts "POLISH $po $ro WNS=[wns] WHS=[whs] open nets=[open_nets]"
}
report_utilization -file util.rpt; report_utilization -hierarchical -file util_hier.rpt
report_timing_summary -file timing.rpt; report_timing -max_paths 30 -nworst 1 -unique_pins -file paths.rpt
write_checkpoint -force polished.dcp
puts "RESULT clk=${mhz}MHz WNS=[wns] WHS=[whs]"
if {[wns] < 0 || [whs] < 0 || [open_nets] > 0} { puts "ERROR: timing not met, do not use this bitstream"; exit 1 }
write_bitstream -force core.bit

