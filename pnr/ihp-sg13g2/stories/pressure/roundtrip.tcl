# Choose exactly one file type. Global segments and guides have distinct
# import paths. Importing segments alone does not populate write_guides.
read_db $::env(PLACED)
set_routing_layers -signal Metal2-TopMetal2 -clock Metal3-TopMetal2
if {$::env(KIND) eq "segments"} {
    read_global_route_segments $::env(FILE)
    write_global_route_segments roundtrip.segments
} elseif {$::env(KIND) eq "guides"} {
    read_guides $::env(FILE)
    write_guides roundtrip.guide
} else {
    error "KIND must be segments or guides"
}
