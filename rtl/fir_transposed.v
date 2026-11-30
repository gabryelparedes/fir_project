module fir_transposed #(
    parameter N         = 41,
    parameter B_X       = 16,
    parameter B_COEF    = 16,
    parameter F         = 17,              
    parameter ACC_W     = 36,
    parameter OUT_W     = ACC_W - F,       
    parameter ROUND     = 0,               
    parameter SAT       = 0,               
    parameter COEF_FILE = "vectors/coeffs.mem"
)(
    input  wire                     clk,
    input  wire                     rst,       
    input  wire                     in_valid,
    input  wire signed [B_X-1:0]    x_in,
    output reg                      out_valid,
    output reg  signed [OUT_W-1:0]  y_out
);

    localparam SH_W = ACC_W - F;

    reg signed [B_COEF-1:0] coef [0:N-1];
    initial $readmemh(COEF_FILE, coef);

    reg signed [ACC_W-1:0] s [0:N-2];

    reg signed [ACC_W-1:0] p [0:N-1];
    integer k;
    always @* begin
        for (k = 0; k < N; k = k + 1)
            p[k] = x_in * coef[k];
    end

    // Full-precision result for the current sample
    wire signed [ACC_W-1:0] acc = p[0] + s[0];

    localparam [ACC_W-1:0] HALF = ROUND ? ({{(ACC_W-1){1'b0}}, 1'b1} << (F-1))
                                        : {ACC_W{1'b0}};
    wire signed [ACC_W-1:0] acc_r = acc + $signed(HALF);
    wire signed [SH_W-1:0]  sh    = acc_r >>> F;

    wire [SH_W-OUT_W:0] top  = sh[SH_W-1:OUT_W-1];
    wire                fits = (&top) | ~(|top);

    localparam signed [OUT_W-1:0] MAX_OUT = {1'b0, {(OUT_W-1){1'b1}}};
    localparam signed [OUT_W-1:0] MIN_OUT = {1'b1, {(OUT_W-1){1'b0}}};

    wire signed [OUT_W-1:0] y_next =
        (!SAT || fits) ? sh[OUT_W-1:0]
                       : (sh[SH_W-1] ? MIN_OUT : MAX_OUT);

    integer i;
    always @(posedge clk) begin
        if (rst) begin
            out_valid <= 1'b0;
            y_out     <= {OUT_W{1'b0}};
            for (i = 0; i < N-1; i = i + 1)
                s[i] <= {ACC_W{1'b0}};                
        end else begin
            out_valid <= in_valid;
            if (in_valid) begin
                y_out <= y_next;
                for (i = 0; i < N-2; i = i + 1)
                    s[i] <= p[i+1] + s[i+1];          
                s[N-2] <= p[N-1];                     
            end
        end
    end

endmodule