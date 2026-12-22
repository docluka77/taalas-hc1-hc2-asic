# External Nangate45 view

Legacy Nangate45 runs expect `NangateOpenCellLibrary_typical.lib` in this folder. Obtain the [original ORFS file](https://github.com/The-OpenROAD-Project/OpenROAD-flow-scripts/blob/67451f6d240b9b2f66367c4e80b6fbc99d8d62b9/flow/platforms/nangate45/lib/NangateOpenCellLibrary_typical.lib) from an external checkout. From the repository root, run the following once, with `ORFS` set to the checkout root.

```bash
src="$ORFS/flow/platforms/nangate45/lib/NangateOpenCellLibrary_typical.lib"
echo "8d540a4d4cf6d09d27c87ad067857a9c0c2eeb023ab7a56e058cd3113db4e9b1  $src" | sha256sum -c - &&
    ln -s "$(realpath "$src")" synth/lib/NangateOpenCellLibrary_typical.lib
```

The local link is ignored. Keep technology collateral outside Git. The Stories260K ASAP7 and IHP tests do not need this view.
