# Source this file in an empty JasperGold GUI project.
# Keep zeta_grid_zero_theorem.sv in the same directory.
set theorem_source [file join [file dirname [file normalize [info script]]] zeta_grid_zero_theorem.sv]
analyze -sv12 $theorem_source
elaborate -top zeta_grid_zero_theorem -disable_auto_bbox
clock clk
reset -none
prove -all
