# Only change routing order and iteration budget. Leave all capacities unchanged.
set_global_routing_random -seed 1701 -capacities_perturbation_percentage 0
puts "KV_ORDER_SEED 1701 CAPACITY_PERTURBATION 0"
# Preserve exactly the baseline grid. Subtracting capacity in additional
# GCells across the SRAM edge triggered 16-bit underflow in GRT-0114.
set iterations 110
set export_options {-allow_congestion}
puts "STORIES_STRICT_INT10 1"
