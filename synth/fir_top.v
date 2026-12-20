// Synthesis wrapper: registers the inputs so every timing path starts and ends at a flip-flop.
// Pick the structure with -DTRANSPOSED (default is the direct form).
module fir_top (
    input  wire               clk,
    input  wire               rst,
    input  wire               in_valid,
    input  wire signed [15:0] x_in,
    output wire               out_valid,
    output wire signed [18:0] y_out
);
    reg               rst_r = 1'b1, valid_r = 1'b0;
    reg signed [15:0] x_r = 16'sd0;
    always @(posedge clk) begin
        rst_r   <= rst;
        valid_r <= in_valid;
        x_r     <= x_in;
    end

`ifdef TRANSPOSED
    fir_transposed #(.OUT_W(19)) u_fir (
`else
    fir            #(.OUT_W(19)) u_fir (
`endif
        .clk(clk), .rst(rst_r), .in_valid(valid_r), .x_in(x_r),
        .out_valid(out_valid), .y_out(y_out));
endmodule
