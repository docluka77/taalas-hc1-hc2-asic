# ORFS 67451f6d240b9b2f66367c4e80b6fbc99d8d62b9. An exported
# platform need not include Git metadata. Check the actual inputs.
A=$(realpath -e "${ASAP7:?ORFS flow/platforms/asap7}")
ram_views=("$A/verilog/fakeram7_256x32.v" "$A/verilog/fakeram7_2048x39.v"
           "$R/uvm_tb/vcs/stories_rtl/asap7_fakeram_sim.sv")
check_model() {
    local digest
    digest=$(sed 's/\r$//' "$1" | sha256sum)
    if [[ "${digest%% *}" != "$2" ]]; then
        echo "Unexpected ASAP7 model: $1" >&2
        return 1
    fi
}
check_model "${ram_views[0]}" e0f5ec0a2cc07e01a37ccc37c3b4556cea3a432da62c04db8b3b359652c38a34
check_model "${ram_views[1]}" 4e6d14e0268f32652182bf459514055a88af46494ab5c81561d9e45000cec793
