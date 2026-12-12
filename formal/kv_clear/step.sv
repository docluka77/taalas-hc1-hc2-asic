// Universal transition check. No reset or reachable-state assumption on
// pending_q/start_q. For powers of two the W-bit difference is circular rank.
module step #(parameter integer N=64, localparam W=$clog2(N)) (
    input logic clk, rst_n, idle, csr, host,
    input logic [W-1:0] a,b,watch_slot, output logic bad);
    logic busy, grant;
    logic [W-1:0] id, next_start;
    logic [N-1:0] next_pending;
    logic [W-1:0] old_start;
    logic [N-1:0] pending;
    taalas_kv_clear_fence #(.SLOTS(N)) dut(
        .clk(clk), .rst_n(rst_n), .pipeline_idle_i(idle), .csr_clear_i(csr),
        .csr_slot_i(a), .user_clear_i(host), .user_slot_i(b), .busy_o(busy),
        .clear_o(grant), .slot_o(id));
    assign old_start = dut.start_q;
    assign pending = dut.pending_q;
    wire [W-1:0] distance_to_watch = watch_slot - old_start;
    wire [W-1:0] distance_to_grant = id - old_start;
    // For every pending watch_slot, the selected grant cannot skip it.
    // Unless selected, it stays pending and loses at least one unit of
    // distance at each idle opportunity. With no grant the pointer holds.
    always_ff @(posedge clk) begin
        next_start <= grant ? id + 1'b1 : old_start;
        for (int i=0;i<N;i++)
            next_pending[i] <= (pending[i] && !(grant && id==W'(i))) ||
                               (csr && a==W'(i)) || (host && b==W'(i));
    end
    assign bad = (busy != (|pending || csr || host)) ||
                 (grant != (idle && |pending)) || (grant && !pending[id]) ||
                 (grant && pending[watch_slot] && distance_to_grant > distance_to_watch) ||
                 (pending != next_pending) || (old_start != next_start);
endmodule
