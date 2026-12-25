# In the JasperGold GUI, from zeta/: source run_band_cover.tcl
# Generate the SVA separately on a machine with python-flint. This checks
# the partition in that file. No Euler-Maclaurin RTL or ROMs are needed.
apply {{root} {
    set sv [file join $root sim_build zeta_compositional band_cover.sv]
    if {![file isfile $sv] || [file size $sv] == 0} {
        error "Missing $sv. Run python3 formal/em_compositional/adaptive_band.py --write-sva in zeta/ and copy the generated file here."
    }
    puts "Checking cell coverage and overlap in $sv. Arb leaf bounds are external."
    clear -all
    analyze -sv12 $sv
    elaborate -top band_cover -disable_auto_bbox
    clock clk
    reset -none
    if {[info exists ::env(ZETA_PROOFGRID_TCL)] && $::env(ZETA_PROOFGRID_TCL) ne ""} {
        uplevel #0 [list source $::env(ZETA_PROOFGRID_TCL)]
    }
    prove -all
    report
}} [file normalize [file dirname [info script]]]
