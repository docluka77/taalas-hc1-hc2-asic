# Preserve exactly the baseline grid. Subtracting capacity in additional
# GCells across the SRAM edge triggered 16-bit underflow in GRT-0114.
set iterations 75
set export_options {-allow_congestion}
puts "STORIES_STRICT_INT10 1"
