# Architecture plates

Each figure has a GitHub-ready SVG and a diagrams.net drawing with individual shapes, paths and text. Click the SVG to inspect it at full size. In the [macro view](memory.svg), open the raw SVG and hover over a memory to see its hierarchy, master and orientation.

| View | Editable | Source of the claims |
|---|---|---|
| [SoC interfaces](soc.svg) | [Draw.io](soc.drawio) | [FIFO definitions and packing](../../rtl_v3/taalas_stories260k_soc_top.sv) · [Clock constraints](../../pnr/asap7/soc.sdc) |
| [Layer and token feedback](decoder.svg) | [Draw.io](decoder.drawio) | [Decoder FSM](../../rtl_v3/taalas_stories260k_top.sv) · [Attention](../../rtl_v3/taalas_flash_decode_attention.sv) |
| [Fixed projection](weights.svg) | [Draw.io](weights.drawio) | [Real slice and four routed variants](../../results/taalas_20261218_weight_arch_sg13g2.json) |
| [Macro geometry](memory.svg) | [Draw.io](memory.drawio) | [Coordinates](../../pnr/asap7/soc_macros.tsv) · [Dimension reference](../taalas_soc77_20261223.svg) |
| [Partition and cluster](fabric.svg) | [Draw.io](fabric.drawio) | [HC1 run](../../results/taalas_20261218_multidie4x8_depth1024.json) · [HC2 top](../../rtl_hc2/taalas_hc2_multichip_cluster_top.sv) |
| [Public design concepts](reference.svg) | [Draw.io](reference.drawio) | [Original examples and patent references](../architecture.md#public-design-references) |

## Publishing

The project overview and architecture guide use jsDelivr URLs pinned to an immutable Git commit. Each caption also links to the original repository SVG for offline use. After changing a figure, commit its SVG, drawing and generator first. Verify the new SVG through the CDN, then update the corresponding commit in the embed URL. Run `python3 -B scripts/audit_portability.py` to compare each URL with its local source using the pinned Git object when available.

## Regeneration

Use Node.js 20 or later from the repository root. The [generator](build.mjs) uses built-in modules only.

```sh
node docs/figures/build.mjs --check
node docs/figures/build.mjs
```

The first command compares all twelve outputs byte for byte. The second rewrites them. Edit the generator to keep the two formats aligned. Save manual changes to a separate drawing if you plan to regenerate. Connectors use explicit coordinates for the small bus segments and junctions. Move the corresponding segments when repositioning blocks.

The source reads counts, die areas and cycles from the dated receipts and maps the placement TSV from lower-left nanometres to upper-left SVG coordinates. Macro dimensions are in micrometres, rounded to the precision of the published placement drawing. Logic diagrams are explanatory. They omit reset trees, many status paths and most handshake signals. Filled dots join wires. An unmarked crossing in the selection example does not connect them.

## Design references

All illustrations here were drawn for this project. Three papers informed the visual conventions.

- [EIE, ISCA 2016, Fig. 4](https://arxiv.org/pdf/1602.01528#page=4) shows repeated processing elements and annotates bus widths. The SoC plate places the FIFO dimensions next to each transfer.
- [SpAtten, HPCA 2021, Fig. 8](https://arxiv.org/pdf/2012.09852#page=6) separates major stages from bypasses. The decoder plate routes the residuals and greedy feedback around the main path.
- [Eyeriss v2, IEEE JETCAS 2019, Fig. 6](https://eems.mit.edu/wp-content/uploads/2019/04/2019_jetcas_eyerissv2.pdf#page=4) pairs a system view with a local expansion. The floorplan plate expands the test bank so the byte and depth splits are visible.

[Back to the project](../../README.md)
