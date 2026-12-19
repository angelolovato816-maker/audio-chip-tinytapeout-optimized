module tb_all;
    reg clk = 0;
    always #5 clk = ~clk;

    integer errA = 0, errB = 0, errC = 0;
    integer maxv, minv, k, e;
    reg [63:0] ph;
    real exp_s, diff;

    // =========================== A: one voice ===========================
    reg         rstA_n = 0, tickA = 0, muteA = 0;
    reg  [31:0] freqA = 32'd89478485;           // 1 kHz at 48 kHz
    reg  [3:0]  waveA = 0;
    reg  [7:0]  dutyA = 8'd128, volA = 8'd255;
    wire signed [15:0] sampleA;
    audio_voice dutA (.clk(clk), .rst_n(rstA_n), .tick(tickA), .freq(freqA),
                      .wave(waveA), .duty(dutyA), .volume(volA), .mute(muteA),
                      .sample(sampleA));

    task one_tick;
        begin
            @(negedge clk); tickA = 1;
            @(negedge clk); tickA = 0;
            repeat (2) @(negedge clk);
        end
    endtask

    task test_voice;
        begin
            repeat (4) @(negedge clk);
            rstA_n = 1;
            for (k = 0; k < 1500; k = k + 1) one_tick;      // volume ramp

            // sine against a real sine
            for (k = 1500; k < 3000; k = k + 1) begin
                one_tick;
                ph = (k * freqA) & 64'hFFFFFFFF;
                exp_s = 32767.0 * $sin(6.283185307179586 * ph / 4294967296.0);
                diff  = sampleA - exp_s;
                if (diff < 0) diff = -diff;
                if (diff > 12.0) begin
                    errA = errA + 1;
                    if (errA < 6) $display("FAIL voice sine k=%0d got=%0d exp=%0f", k, sampleA, exp_s);
                end
            end

            // other waves reach near full scale both ways
            for (waveA = 1; waveA <= 9; waveA = waveA + 1) begin
                maxv = -40000; minv = 40000;
                for (k = 0; k < (waveA == 6 ? 2000 : 200); k = k + 1) begin  // noise needs more samples
                    one_tick;
                    if (sampleA > maxv) maxv = sampleA;
                    if (sampleA < minv) minv = sampleA;
                end
                if (maxv < 20000 || minv > -20000) begin
                    errA = errA + 1; $display("FAIL voice wave %0d range min=%0d max=%0d", waveA, minv, maxv);
                end
            end

            // mute fades to zero
            waveA = 0; muteA = 1;
            for (k = 0; k < 1500; k = k + 1) one_tick;
            if (sampleA !== 16'sd0) begin
                errA = errA + 1; $display("FAIL voice mute, sample=%0d", sampleA);
            end
            $display("A single voice: %s (%0d errors)", errA == 0 ? "PASS" : "FAIL", errA);
        end
    endtask

    // ============================ B: mixer ==============================
    reg         rstB_n = 0, muteB = 0;
    reg  [31:0] fB0 = 32'd89478485, fB1 = 32'd134217728, fB2 = 32'd35791394;
    reg  [3:0]  wB0 = 0, wB1 = 1, wB2 = 2;
    reg  [7:0]  dutyB = 8'd128, volB = 8'd255;
    integer     clippedB = 0;
    wire signed [15:0] outB;
    audio_chip #(.DIV(64)) dutB (
        .clk(clk), .rst_n(rstB_n),
        .freq0(fB0), .wave0(wB0), .duty0(dutyB), .volume0(volB), .mute0(muteB),
        .freq1(fB1), .wave1(wB1), .duty1(dutyB), .volume1(volB), .mute1(muteB),
        .freq2(fB2), .wave2(wB2), .duty2(dutyB), .volume2(volB), .mute2(muteB),
        .master_vol(8'd255), .master_mute(1'b0), .sample_out(outB));

    task check_mix(input integer count);
        integer j;
        begin
            for (j = 0; j < count; j = j + 1) begin
                @(posedge dutB.tick);
                repeat (40) @(posedge clk);
                e = dutB.s0 + dutB.s1 + dutB.s2;
                if (e >  32767) begin e =  32767; clippedB = clippedB + 1; end
                if (e < -32768) begin e = -32768; clippedB = clippedB + 1; end
                if (outB - e > 2 || e - outB > 2) begin     // master gain 65535/65536
                    errB = errB + 1;
                    if (errB < 6) $display("FAIL mix: out=%0d exp=%0d", outB, e);
                end
            end
        end
    endtask

    task test_mixer;
        begin
            repeat (4) @(negedge clk);
            rstB_n = 1;
            repeat (64 * 1100) @(posedge clk);              // ramps finish
            check_mix(300);                                 // saw + triangle + sine

            wB0 = 4; wB1 = 4; wB2 = 4;                       // overload: must clip
            fB0 = 32'd1000000; fB1 = 32'd1000000; fB2 = 32'd1000000;
            repeat (64 * 20) @(posedge clk);
            check_mix(150);
            if (clippedB == 0) begin
                errB = errB + 1; $display("FAIL mixer: overload never clipped");
            end
            $display("B 3-voice mixer: %s (%0d errors, %0d clipped samples seen)",
                     errB == 0 ? "PASS" : "FAIL", errB, clippedB);
        end
    endtask

    // ================== C: full chip (CPU bus + switches) ==================
    reg         rstC_n = 0, bus_we = 0;
    reg  [2:0]  bus_addr = 0;
    reg  [31:0] bus_wdata = 0;
    wire [31:0] bus_rdata;
    reg  [2:0]  sw_mute = 0;
    reg  [3:0]  sw_wave = 0;
    reg  [7:0]  sw_vol = 0;
    wire signed [15:0] outC;
    audio_top #(.DIV(64)) dutC (
        .clk(clk), .rst_n(rstC_n),
        .bus_we(bus_we), .bus_addr(bus_addr), .bus_wdata(bus_wdata), .bus_rdata(bus_rdata),
        .sw_mute(sw_mute), .sw_wave(sw_wave), .sw_vol(sw_vol), .sample_out(outC));

    task bus_write(input [2:0] a, input [31:0] d);
        begin
            @(negedge clk); bus_we = 1; bus_addr = a; bus_wdata = d;
            @(negedge clk); bus_we = 0;
        end
    endtask

    task ticks(input integer n);
        begin repeat (64 * n) @(posedge clk); end
    endtask

    task measure(input integer n);
        integer j;
        begin
            maxv = -40000; minv = 40000;
            for (j = 0; j < n; j = j + 1) begin
                ticks(1);
                if (outC > maxv) maxv = outC;
                if (outC < minv) minv = outC;
            end
        end
    endtask

    task test_top;
        begin
            repeat (4) @(negedge clk);
            rstC_n = 1;

            ticks(50);                                       // reset state is silent
            if (outC !== 16'sd0) begin errC = errC + 1; $display("FAIL reset not silent: %0d", outC); end

            bus_write(3'd2, 32'd89478485);                   // V0_FREQ
            bus_write(3'd3, {11'd0, 1'b0, 8'd255, 8'd128, 4'd0});   // unmuted, vol 255, sine
            @(negedge clk); bus_addr = 3'd2; #1;
            if (bus_rdata !== 32'd89478485) begin errC = errC + 1; $display("FAIL readback freq %0d", bus_rdata); end
            @(negedge clk); bus_addr = 3'd3; #1;
            if (bus_rdata[19:12] !== 8'd255) begin errC = errC + 1; $display("FAIL readback cfg %h", bus_rdata); end

            ticks(1100);
            measure(200);                                    // sine reaches full scale
            if (maxv < 30000 || minv > -30000) begin errC = errC + 1; $display("FAIL sine level min=%0d max=%0d", minv, maxv); end

            sw_mute = 3'b001;                                // mute switch silences voice 0
            ticks(1100);
            if (outC !== 16'sd0) begin errC = errC + 1; $display("FAIL mute switch: %0d", outC); end
            sw_mute = 3'b000;
            ticks(1100);

            bus_write(3'd0, 32'd1);                          // master mute
            ticks(1100);
            if (outC !== 16'sd0) begin errC = errC + 1; $display("FAIL master mute: %0d", outC); end

            sw_wave = 4'd4;                                  // switch override: square
            bus_write(3'd0, 32'b0000010);
            ticks(1100);
            measure(200);
            if (maxv < 30000 || minv > -30000 || (maxv + minv > 4) || (maxv + minv < -4)) begin
                errC = errC + 1; $display("FAIL switch wave override min=%0d max=%0d", minv, maxv);
            end
            $display("C full chip (bus + switches): %s (%0d errors)", errC == 0 ? "PASS" : "FAIL", errC);
        end
    endtask

    // ============================== main ===============================
    initial begin
        test_voice;
        test_mixer;
        test_top;
        if (errA + errB + errC == 0) $display("ALL TESTS PASSED");
        else                         $display("SOME TESTS FAILED: %0d errors", errA + errB + errC);
        $finish;
    end

    // safety stop so a hang can't run forever
    initial begin
        #50_000_000;
        $display("FAIL: testbench hung");
        $finish;
    end
endmodule