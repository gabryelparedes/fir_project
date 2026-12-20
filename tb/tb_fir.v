`timescale 1ns/1ps

// Self-checking testbench for fir (direct form) or fir_transposed (compile with -DTRANSPOSED).
//
// Plusargs:
//   +EXP=<file>       expected outputs from the Python golden model
//   +ACT=<file>       where to write the Verilog outputs
//   +GAPS=<seed>      randomly drop in_valid (about 1 clock in 3) and put junk on x_in while it's low
//   +MIDRESET=<n>     after n samples, pulse rst, then stream the whole input again from sample 0
//
// Checks on every clock:
//   - y_out matches the golden model whenever out_valid is high (and has no X or Z)
//   - out_valid is high exactly one clock after each accepted input, and at no other time
//   - the number of outputs equals the number of inputs sent

module tb_fir;
    parameter N_SAMPLES = 1364;      // from params.txt
    parameter OUT_W     = 19;
    parameter ROUND     = 0;         // 0 = truncate, 1 = round half up
    parameter SAT       = 0;         // 0 = wrap around, 1 = saturate
    parameter B_COEF    = 16;        // coefficient width
    parameter F         = 17;        // coefficient scale exponent (must match the coefficient file)
    parameter COEF_FILE = "vectors/coeffs.mem";

    // Filter setup
    reg                     clk = 0, rst = 1, in_valid = 0;
    reg  signed [15:0]      x_in = 0;
    wire                    out_valid;
    wire signed [OUT_W-1:0] y_out;

    // Setup filter to spec
`ifdef TRANSPOSED
    fir_transposed #(.OUT_W(OUT_W), .ROUND(ROUND), .SAT(SAT),
                     .B_COEF(B_COEF), .F(F), .COEF_FILE(COEF_FILE)) dut (
`else
    fir            #(.OUT_W(OUT_W), .ROUND(ROUND), .SAT(SAT),
                     .B_COEF(B_COEF), .F(F), .COEF_FILE(COEF_FILE)) dut (
`endif
        .clk(clk), .rst(rst), .in_valid(in_valid), .x_in(x_in),
        .out_valid(out_valid), .y_out(y_out));

    always #5 clk = ~clk; // flip ev 5 ns

    // Declare storage
    reg signed [15:0] x_mem [0:N_SAMPLES-1];
    integer expected [0:N_SAMPLES-1]; // golden-model outputs
    integer fd, fout, n, r, errors, checked, idx, sent, timing_errors;
    integer gap_seed, mid_reset;
    reg     use_gaps;
    reg [8*256-1:0] exp_file, act_file;

    // Send samples first..last-1, with optional random gaps
    task send_samples(input integer first, input integer last);
        integer k;
        begin
            k = first;
            while (k < last) begin
                @(posedge clk);
                if (use_gaps && ($random(gap_seed) % 3 == 0)) begin
                    in_valid <= 0;
                    x_in     <= $random(gap_seed); // junk: must be ignored
                end else begin
                    in_valid <= 1;
                    x_in     <= x_mem[k];
                    k = k + 1;
                    sent = sent + 1;
                end
            end
        end
    endtask

    initial begin // runs once @ t = 0
        if (!$value$plusargs("EXP=%s", exp_file)) exp_file = "vectors/expected.txt";
        if (!$value$plusargs("ACT=%s", act_file)) act_file = "vectors/actual.txt";
        use_gaps = $value$plusargs("GAPS=%d", gap_seed);
        if (!$value$plusargs("MIDRESET=%d", mid_reset)) mid_reset = 0;

        $readmemh("vectors/input.mem", x_mem); // load input samples
        fd = $fopen(exp_file, "r");
        if (fd == 0) begin $display("Can't open %0s", exp_file); $finish; end // error: missing file
        for (n = 0; n < N_SAMPLES; n = n + 1)
            r = $fscanf(fd, "%d\n", expected[n]);
        $fclose(fd);

        fout = $fopen(act_file, "w");

        $dumpfile("fir.vcd"); // waveform file for GTKwave
        $dumpvars(0, tb_fir); // record all signals

        sent = 0;
        repeat (2) @(posedge clk); // wait 2 rising edges
        rst <= 0; // release reset

        if (mid_reset > 0) begin
            send_samples(0, mid_reset);    // part of the stream...
            @(posedge clk);
            in_valid <= 0;
            rst      <= 1;                 // ...then reset mid-stream
            repeat (2) @(posedge clk);
            rst      <= 0;
        end
        send_samples(0, N_SAMPLES);        // the whole stream, from a clean state

        @(posedge clk);
        in_valid <= 0;
        repeat (3) @(posedge clk); // wait for stragglers
        $fclose(fout);

        // The report
        $write("[OUT_W=%0d ROUND=%0d SAT=%0d B_COEF=%0d%0s%0s] ", OUT_W, ROUND, SAT, B_COEF,
               use_gaps ? " gaps" : "", mid_reset > 0 ? " midreset" : "");
        if (checked != sent)
            $display("FAIL: got %0d outputs for %0d inputs", checked, sent);
        else if (timing_errors != 0)
            $display("FAIL: %0d out_valid timing errors", timing_errors);
        else if (errors == 0)
            $display("PASS: all %0d outputs match Python", checked);
        else
            $display("FAIL: %0d mismatches out of %0d", errors, checked);
        $finish;
    end

    // Expected out_valid: in_valid delayed one clock, cleared by reset
    // (outputs are X until the first reset clock, so checking starts after it)
    reg exp_valid = 0, seen_reset = 0;
    always @(posedge clk) begin
        exp_valid  <= rst ? 1'b0 : in_valid;
        seen_reset <= seen_reset | rst;
    end

    // Errors
    initial begin errors = 0; checked = 0; idx = 0; timing_errors = 0; end
    always @(posedge clk) begin
        if (seen_reset && out_valid !== exp_valid) begin
            timing_errors = timing_errors + 1;
            if (timing_errors <= 10)
                $display("Timing error at t=%0t: out_valid=%b, expected %b", $time, out_valid, exp_valid);
        end
        if (out_valid === 1'b1) begin
            $fdisplay(fout, "%0d", y_out);
            if (y_out !== expected[idx]) begin // !== also catches X or Z
                errors = errors + 1;
                if (errors <= 10)
                    $display("Mismatch at n=%0d: got %0d, expected %0d", idx, y_out, expected[idx]);
            end
            idx     = idx + 1;
            checked = checked + 1;
        end
        if (rst) idx = 0; // after a reset the golden model starts over
    end
endmodule
