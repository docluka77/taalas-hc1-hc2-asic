// Independent black-box model for HC1. Count service opportunities, not
// wall-clock cycles: an occupied pipeline can defer every slot indefinitely.
module check(input logic clk, rst_n, idle, csr, host,
             input logic [2:0] a, b, output logic bad, hit);
    logic busy, grant;
    logic [2:0] id;
    taalas_kv_clear_fence #(.SLOTS(8)) dut(
        .clk(clk), .rst_n(rst_n), .pipeline_idle_i(idle), .csr_clear_i(csr),
        .csr_slot_i(a), .user_clear_i(host), .user_slot_i(b), .busy_o(busy),
        .clear_o(grant), .slot_o(id));
    logic [7:0] pending;
    logic [3:0] wait7;
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            pending <= 0;
            wait7 <= 0;
        end else begin
            if (grant) pending[id] <= 0;
            if (csr) pending[a] <= 1;
            if (host) pending[b] <= 1;
            if (!pending[7] || (grant && id==7)) wait7 <= 0;
            else if (idle) wait7 <= wait7+1'b1;
        end
    end
    assign hit = rst_n && wait7==7 && grant && id==7;
    assign bad = rst_n && (busy != (|pending || csr || host) ||
        grant != (idle && |pending) || (grant && !pending[id]) || wait7>=8);
endmodule
