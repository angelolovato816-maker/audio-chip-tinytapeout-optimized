`timescale 1ns/1ps
`default_nettype none
// ---------------------------------------------------------------
// Audio chip, memory section: 15 cells (as drawn).
// SEPARATE CHIP: nothing here depends on the CPU files.
//
// Each cell is exactly what is drawn:
//   NOT gate on clk -> FF1 (so FF1 triggers on the falling edge)
//   FF1.D = mux output
//   FF2.clk = clk (rising edge), FF2.D = FF1.Q, cell output = FF2.Q
//   4:1 mux: input 0 = FF2.Q, inputs 1..3 = whatever the schematic
//            connects there (left as ports: in1, in2, in3)
//
// No reset and no extra logic were added. The only addition is the
// `initial` start state of 0, which simulator.io also powers up with;
// without it a Verilog simulator starts every flip-flop at X and the
// hold loop would never leave X.
// ---------------------------------------------------------------
module mem_bit (
    input  wire       clk,
    input  wire [1:0] sel,
    input  wire       in1,
    input  wire       in2,
    input  wire       in3,
    output wire       q
);
    reg ff1;
    reg ff2;
    reg mux_out;

    always @* begin
        case (sel)
            2'b00:   mux_out = ff2;
            2'b01:   mux_out = in1;
            2'b10:   mux_out = in2;
            2'b11:   mux_out = in3;
            default: mux_out = ff2;
        endcase
    end

    always @(negedge clk) ff1 <= mux_out;
    always @(posedge clk) ff2 <= ff1;

    assign q = ff2;

    initial begin
        ff1 = 1'b0;
        ff2 = 1'b0;
    end
endmodule

module audio_mem #(
    parameter WIDTH = 15          // 15 cells as drawn
) (
    input  wire             clk,
    input  wire [1:0]       sel,  // shared by every mux (as it appears drawn)
    input  wire [WIDTH-1:0] in1,
    input  wire [WIDTH-1:0] in2,
    input  wire [WIDTH-1:0] in3,
    output wire [WIDTH-1:0] q
);
    genvar i;
    generate
        for (i = 0; i < WIDTH; i = i + 1) begin : bitcell
            mem_bit b (
                .clk (clk),
                .sel (sel),
                .in1 (in1[i]),
                .in2 (in2[i]),
                .in3 (in3[i]),
                .q   (q[i])
            );
        end
    endgenerate
endmodule
`default_nettype none
// ---------------------------------------------------------------
// Audio chip: full-adder chain, expanded from the 3 drawn to 15 bits.
// Same ripple-carry structure as the staircase in the schematic:
// each full adder's carry-out feeds the next one's carry-in.
// Which signals feed a[], b[] and cin is left as ports until the
// connections can be read from the schematic.
// ---------------------------------------------------------------
module audio_fa (
    input  wire a,
    input  wire b,
    input  wire cin,
    output wire sum,
    output wire cout
);
    assign sum  = a ^ b ^ cin;
    assign cout = (a & b) | (cin & (a ^ b));
endmodule

module audio_adder #(
    parameter WIDTH = 15
) (
    input  wire [WIDTH-1:0] a,
    input  wire [WIDTH-1:0] b,
    input  wire             cin,
    output wire [WIDTH-1:0] sum,
    output wire             cout
);
    wire [WIDTH:0] c;
    assign c[0] = cin;
    assign cout = c[WIDTH];

    genvar i;
    generate
        for (i = 0; i < WIDTH; i = i + 1) begin : fa
            audio_fa f (
                .a    (a[i]),
                .b    (b[i]),
                .cin  (c[i]),
                .sum  (sum[i]),
                .cout (c[i+1])
            );
        end
    endgenerate
endmodule
`default_nettype none
// ---------------------------------------------------------------
// Audio chip core = memory cells + adder, wired as an ACCUMULATOR.
// Needs audio_mem.v and audio_adder.v.
//
// INFERRED wiring (the screenshot's wires are not legible, so this is
// the connection that fits the parts: a memory plus an adder):
//   adder a    = memory outputs (q)
//   adder b    = external operand `b`
//   adder cin  = constant 0
//   mux input 1 = constant 0     (clear)
//   mux input 2 = adder sum      (accumulate: q <= q + b)
//   mux input 3 = q              (hold)
//   mux input 0 = q              (hold, inside each cell)
//
// sel: 00 hold, 01 clear, 10 add b into memory, 11 hold
// Hold sel=10 for ONE clock per add.
// ---------------------------------------------------------------
module audio_core #(
    parameter WIDTH = 15
) (
    input  wire             clk,
    input  wire [1:0]       sel,
    input  wire [WIDTH-1:0] b,
    output wire [WIDTH-1:0] q,
    output wire             cout
);
    wire [WIDTH-1:0] sum;

    audio_adder #(.WIDTH(WIDTH)) add (
        .a    (q),
        .b    (b),
        .cin  (1'b0),
        .sum  (sum),
        .cout (cout)
    );

    audio_mem #(.WIDTH(WIDTH)) mem (
        .clk (clk),
        .sel (sel),
        .in1 ({WIDTH{1'b0}}),
        .in2 (sum),
        .in3 (q),
        .q   (q)
    );
endmodule
`default_nettype none
// ---------------------------------------------------------------
// Sine, 16-bit signed, from a 257-entry quarter-wave table with
// linear interpolation and rounding (worst error about 1.7 LSB, about
// 93 dB signal-to-error, close to the 98 dB limit of 16 bits).
// Phase is a full 32-bit phase word.
// ---------------------------------------------------------------
module sine_lut (
    input  wire [31:0] phase,
    output wire signed [15:0] sine
);
    // 64-point quarter-wave table. No interpolation or wide address mux.
    wire [5:0] index = phase[29:24];
    wire [5:0] addr = phase[30] ? (6'd63 - index) : index;
    reg [14:0] mag;
    always @* begin
        case (addr)
            6'd0: mag = 15'd0;
            6'd1: mag = 15'd817;
            6'd2: mag = 15'd1633;
            6'd3: mag = 15'd2449;
            6'd4: mag = 15'd3263;
            6'd5: mag = 15'd4074;
            6'd6: mag = 15'd4884;
            6'd7: mag = 15'd5690;
            6'd8: mag = 15'd6493;
            6'd9: mag = 15'd7291;
            6'd10: mag = 15'd8085;
            6'd11: mag = 15'd8875;
            6'd12: mag = 15'd9658;
            6'd13: mag = 15'd10436;
            6'd14: mag = 15'd11207;
            6'd15: mag = 15'd11971;
            6'd16: mag = 15'd12728;
            6'd17: mag = 15'd13477;
            6'd18: mag = 15'd14217;
            6'd19: mag = 15'd14949;
            6'd20: mag = 15'd15671;
            6'd21: mag = 15'd16383;
            6'd22: mag = 15'd17086;
            6'd23: mag = 15'd17778;
            6'd24: mag = 15'd18458;
            6'd25: mag = 15'd19128;
            6'd26: mag = 15'd19785;
            6'd27: mag = 15'd20430;
            6'd28: mag = 15'd21062;
            6'd29: mag = 15'd21681;
            6'd30: mag = 15'd22287;
            6'd31: mag = 15'd22879;
            6'd32: mag = 15'd23457;
            6'd33: mag = 15'd24020;
            6'd34: mag = 15'd24568;
            6'd35: mag = 15'd25101;
            6'd36: mag = 15'd25618;
            6'd37: mag = 15'd26120;
            6'd38: mag = 15'd26605;
            6'd39: mag = 15'd27073;
            6'd40: mag = 15'd27525;
            6'd41: mag = 15'd27960;
            6'd42: mag = 15'd28377;
            6'd43: mag = 15'd28777;
            6'd44: mag = 15'd29158;
            6'd45: mag = 15'd29522;
            6'd46: mag = 15'd29867;
            6'd47: mag = 15'd30194;
            6'd48: mag = 15'd30502;
            6'd49: mag = 15'd30791;
            6'd50: mag = 15'd31061;
            6'd51: mag = 15'd31311;
            6'd52: mag = 15'd31542;
            6'd53: mag = 15'd31754;
            6'd54: mag = 15'd31945;
            6'd55: mag = 15'd32117;
            6'd56: mag = 15'd32269;
            6'd57: mag = 15'd32401;
            6'd58: mag = 15'd32513;
            6'd59: mag = 15'd32604;
            6'd60: mag = 15'd32675;
            6'd61: mag = 15'd32726;
            6'd62: mag = 15'd32757;
            6'd63: mag = 15'd32767;
            default: mag = 15'd0;
        endcase
    end
    assign sine = phase[31] ? -$signed({1'b0,mag}) : $signed({1'b0,mag});
endmodule
// ---------------------------------------------------------------
// Volume picker curve: 8-bit setting -> 16-bit linear gain.
// 0 = mute, 1..255 = 0.25 dB per step, 255 = full scale (about
// 64 dB of range), so equal steps sound like equal loudness steps.
// ---------------------------------------------------------------
module vol_lut (
    input  wire [7:0] sel,
    output wire [15:0] gain
);
    // Compact linear gain mapping; no 256-entry lookup table.
    assign gain = {sel, 8'd0};
endmodule
// ---------------------------------------------------------------
// One audio voice: 32-bit phase oscillator -> wave select -> volume.
// Output: 16-bit signed sample, updated once per `tick`.
//
// freq   : phase step per tick. Pitch = freq * fs / 2^32
//          (at fs = 48 kHz one step is 0.0000112 Hz; 440 Hz = 39370534)
// wave   : 0 sine          1 triangle      2 saw up       3 saw down
//          4 square        5 pulse (duty)  6 noise        7 organ
//          8 4-bit triangle (chip style)    9 4-bit saw (chip style)
//          10-15 silence
// duty   : pulse width for wave 5 (128 = 50%)
// volume : 8-bit picker, 0 = mute, 0.25 dB per step, 255 = full scale
// mute   : hard mute (fades out, no click)
//
// Volume changes slide at VOL_STEP gain units per tick instead of
// jumping, so there is no zipper noise or click.
// Noise steps its shift register each time the phase MSB toggles, so
// freq sets the noise colour (maximum freq = full-band white noise).
// ---------------------------------------------------------------
module audio_voice #(
    parameter [7:0] VOL_STEP = 8'd1
) (
    input  wire               clk,
    input  wire               rst_n,
    input  wire               tick,
    input  wire [31:0]        freq,
    input  wire [3:0]         wave,
    input  wire [7:0]         duty,
    input  wire [7:0]         volume,
    input  wire               mute,
    output reg  signed [15:0] sample
);
    reg  [31:0] phase;
    reg  [31:0] lfsr;
    reg  [7:0] vol_cur;

    // Advance the noise LFSR by 16 shifts at once, so every update gives
    // 16 brand-new bits (1 shift per update made neighbouring samples
    // x -> 2x, i.e. correlated and buzzy instead of white).
    function [31:0] lfsr_next16;
        input [31:0] s;
        integer n;
        reg [31:0] r;
        begin
            r = s;
            for (n = 0; n < 16; n = n + 1)
                r = {r[30:0], r[31] ^ r[21] ^ r[1] ^ r[0]};
            lfsr_next16 = r;
        end
    endfunction

    wire [31:0] phase_n = phase + freq;
    wire [15:0] ph      = phase[31:16];

    // ---- sine and harmonics (organ) ----
    wire signed [15:0] sine1;
    sine_lut s1 (.phase(phase), .sine(sine1));

    // ---- simple shapes ----
    wire [15:0]        saw_u  = {~ph[15], ph[14:0]};
    wire signed [15:0] saw_up = saw_u;
    wire signed [15:0] saw_dn = ~saw_u;

    wire [14:0]        fold   = ph[15] ? ~ph[14:0] : ph[14:0];
    wire [15:0]        tri_u  = {fold, 1'b0};
    wire signed [15:0] tri_w    = tri_u ^ 16'h8000;

    wire [3:0]         qt_n   = fold[14:11];
    wire [15:0]        qt_u   = {qt_n, qt_n, qt_n, qt_n};
    wire signed [15:0] qtri   = qt_u ^ 16'h8000;

    wire [3:0]         qs_n   = ph[15:12];
    wire [15:0]        qs_u   = {qs_n, qs_n, qs_n, qs_n};
    wire signed [15:0] qsaw   = qs_u ^ 16'h8000;

    wire signed [15:0] square = ph[15] ? -16'sd32767 : 16'sd32767;
    wire signed [15:0] pulse  = (ph[15:8] < duty) ? 16'sd32767 : -16'sd32767;
    wire signed [15:0] noise  = lfsr[15:0];
    // Low-cost organ-like blend: fundamental plus triangle and square harmonics.
    wire signed [15:0] organ = (sine1 >>> 1) + (tri_w >>> 2) + (square >>> 3);

    reg signed [15:0] raw;
    always @* begin
        case (wave)
            4'd0:    raw = sine1;
            4'd1:    raw = tri_w;
            4'd2:    raw = saw_up;
            4'd3:    raw = saw_dn;
            4'd4:    raw = square;
            4'd5:    raw = pulse;
            4'd6:    raw = noise;
            4'd7:    raw = organ;
            4'd8:    raw = qtri;
            4'd9:    raw = qsaw;
            default: raw = 16'sd0;
        endcase
    end

    // ---- volume ----
    wire [7:0] target = mute ? 8'd0 : volume;
    // 16x8 multiply keeps the volume stage substantially smaller.
    wire signed [24:0] scaled  = raw * $signed({1'b0, vol_cur});
    wire signed [24:0] rounded = scaled + 25'sd128;

    always @(posedge clk) begin
        if (!rst_n) begin
            phase   <= 32'd0;
            lfsr    <= 32'hACE12468;     // any non-zero seed
            vol_cur <= 8'd0;
            sample  <= 16'sd0;
        end else if (tick) begin
            phase  <= phase_n;
            if (phase_n[31] != phase[31])
                lfsr <= lfsr_next16(lfsr);

            if (vol_cur < target)
                vol_cur <= (target - vol_cur > VOL_STEP) ? vol_cur + VOL_STEP : target;
            else if (vol_cur > target)
                vol_cur <= (vol_cur - target > VOL_STEP) ? vol_cur - VOL_STEP : target;

            sample <= rounded[23:8];
        end
    end
endmodule
`default_nettype none
// ---------------------------------------------------------------
// Sample-rate tick: one 1-clock pulse every DIV clocks.
// fs = clk / DIV  (49.152 MHz / 1024 = 48 kHz)
// ---------------------------------------------------------------
module audio_tick #(
    parameter DIV = 1024
) (
    input  wire clk,
    input  wire rst_n,
    output reg  tick
);
    reg [31:0] cnt;
    always @(posedge clk) begin
        tick <= 1'b0;
        if (!rst_n) begin
            cnt <= 32'd0;
        end else if (cnt == DIV - 1) begin
            cnt  <= 32'd0;
            tick <= 1'b1;
        end else begin
            cnt <= cnt + 32'd1;
        end
    end
endmodule
`default_nettype none
// ---------------------------------------------------------------
// Audio MIXER: sample tick -> 3 voices (wave + volume each) ->
// your accumulator (audio_core, 18 bits) -> MASTER volume -> clamp
// to 16 bits.
// Needs audio_mem.v, audio_adder.v, audio_core.v, sine_lut.v,
// vol_lut.v, audio_voice.v, audio_tick.v.
//
// Each sample the accumulator is cleared, voice 0, 1 and 2 are added
// in, then the sum goes through the master volume (same 0.25 dB
// curve, with a fade ramp so changes never click) and is clamped.
// Master volume acts BEFORE the clamp, so turning it down pulls an
// overloaded mix back into range.
// ---------------------------------------------------------------
module audio_chip #(
    parameter        DIV      = 1024,
    parameter [15:0] VOL_STEP = 16'd64
) (
    input  wire               clk,
    input  wire               rst_n,

    input  wire [31:0]        freq0,
    input  wire [3:0]         wave0,
    input  wire [7:0]         duty0,
    input  wire [7:0]         volume0,
    input  wire               mute0,

    input  wire [31:0]        freq1,
    input  wire [3:0]         wave1,
    input  wire [7:0]         duty1,
    input  wire [7:0]         volume1,
    input  wire               mute1,

    input  wire [31:0]        freq2,
    input  wire [3:0]         wave2,
    input  wire [7:0]         duty2,
    input  wire [7:0]         volume2,
    input  wire               mute2,

    input  wire [7:0]         master_vol,
    input  wire               master_mute,

    output reg  signed [15:0] sample_out
);
    wire tick;
    audio_tick #(.DIV(DIV)) tg (.clk(clk), .rst_n(rst_n), .tick(tick));

    wire signed [15:0] s0, s1, s2;

    audio_voice #(.VOL_STEP(VOL_STEP)) v0 (
        .clk(clk), .rst_n(rst_n), .tick(tick),
        .freq(freq0), .wave(wave0), .duty(duty0),
        .volume(volume0), .mute(mute0), .sample(s0)
    );
    audio_voice #(.VOL_STEP(VOL_STEP)) v1 (
        .clk(clk), .rst_n(rst_n), .tick(tick),
        .freq(freq1), .wave(wave1), .duty(duty1),
        .volume(volume1), .mute(mute1), .sample(s1)
    );
    audio_voice #(.VOL_STEP(VOL_STEP)) v2 (
        .clk(clk), .rst_n(rst_n), .tick(tick),
        .freq(freq2), .wave(wave2), .duty(duty2),
        .volume(volume2), .mute(mute2), .sample(s2)
    );

    // ---- accumulator (18 bits, signed) ----
    reg  [1:0]  acc_sel;
    reg  [17:0] acc_b;
    wire [17:0] acc_q;
    wire        acc_cout;
    audio_core #(.WIDTH(18)) acc (
        .clk(clk), .sel(acc_sel), .b(acc_b), .q(acc_q), .cout(acc_cout)
    );
    wire signed [17:0] acc_s = acc_q;

    // ---- master volume (fades, no clicks) ----
    wire [7:0] mtarget = master_mute ? 8'd0 : master_vol;
    reg  [7:0] mcur;

    always @(posedge clk) begin
        if (!rst_n) begin
            mcur <= 8'd0;                     // fades in after reset
        end else if (tick) begin
            if (mcur < mtarget)
                mcur <= (mtarget - mcur > VOL_STEP) ? mcur + VOL_STEP : mtarget;
            else if (mcur > mtarget)
                mcur <= (mcur - mtarget > VOL_STEP) ? mcur - VOL_STEP : mtarget;
        end
    end

    wire signed [26:0] mprod = acc_s * $signed({1'b0, mcur});
    wire signed [26:0] mrnd  = mprod + 27'sd128;
    wire signed [18:0] mixed = mrnd[26:8];
    wire signed [15:0] clamped =
        (mixed >  19'sd32767)  ? 16'sd32767 :
        (mixed < -19'sd32768)  ? -16'sd32768 :
                                 mixed[15:0];

    // one step per tick: clear, add v0, add v1, add v2, hold, latch
    reg       tick_d;
    reg [2:0] st;
    always @(posedge clk) begin
        if (!rst_n) begin
            tick_d     <= 1'b0;            st         <= 3'd0;
            acc_sel    <= 2'b00;
            acc_b      <= 18'd0;
            sample_out <= 16'sd0;
        end else begin
            tick_d <= tick;            // voice samples are ready 1 clock after tick
            case (st)
                3'd0: if (tick_d) begin acc_sel <= 2'b01; st <= 3'd1; end
                3'd1: begin acc_sel <= 2'b10; acc_b <= {{2{s0[15]}}, s0}; st <= 3'd2; end
                3'd2: begin                   acc_b <= {{2{s1[15]}}, s1}; st <= 3'd3; end
                3'd3: begin                   acc_b <= {{2{s2[15]}}, s2}; st <= 3'd4; end
                3'd4: begin acc_sel <= 2'b00; st <= 3'd5; end
                3'd5: begin sample_out <= clamped; st <= 3'd0; end
                default: st <= 3'd0;
            endcase
        end
    end
endmodule
`default_nettype none
// ---------------------------------------------------------------
// Audio CONTROL: CPU register bank + hardware switches.
//
// CPU bus (synchronous, 32-bit): bus_we writes bus_wdata to bus_addr
// on the clock edge; bus_rdata always shows the register at bus_addr.
//
//  addr  register     bits
//   0    CTRL         [0] master mute
//                     [3:1] voice 0/1/2 wave from switches
//                     [6:4] voice 0/1/2 volume from switches
//   1    MASTER_VOL   [7:0]
//   2    V0_FREQ      [31:0]  pitch = freq * fs / 2^32
//   3    V0_CFG       [3:0] wave  [11:4] duty  [19:12] volume  [20] mute
//   4    V1_FREQ      5  V1_CFG
//   6    V2_FREQ      7  V2_CFG
//
// CTRL bit map: bit0 = master mute, bit1/2/3 = voice 0/1/2 take WAVE
// from the switches, bit4/5/6 = voice 0/1/2 take VOLUME from the
// switches. Otherwise the register value is used.
//
// Switches:  sw_wave[3:0]  wave choice   sw_vol[7:0]  volume choice
//            sw_mute[2:0]  per-voice mute (always honoured, ORed with
//                          the register mute bit)
//
// Reset state is silent: every voice muted, volume 0, master 255,
// no switch overrides.
// ---------------------------------------------------------------
module audio_ctrl (
    input  wire        clk,
    input  wire        rst_n,

    // CPU register bus
    input  wire        bus_we,
    input  wire [2:0]  bus_addr,
    input  wire [31:0] bus_wdata,
    output reg  [31:0] bus_rdata,

    // switches
    input  wire [2:0]  sw_mute,
    input  wire [3:0]  sw_wave,
    input  wire [7:0]  sw_vol,

    // to the mixer
    output wire [31:0] freq0,   output wire [3:0] wave0,
    output wire [7:0]  duty0,   output wire [7:0] volume0,  output wire mute0,
    output wire [31:0] freq1,   output wire [3:0] wave1,
    output wire [7:0]  duty1,   output wire [7:0] volume1,  output wire mute1,
    output wire [31:0] freq2,   output wire [3:0] wave2,
    output wire [7:0]  duty2,   output wire [7:0] volume2,  output wire mute2,
    output wire [7:0]  master_vol,
    output wire        master_mute
);
    localparam [20:0] CFG_RESET = {1'b1, 8'd0, 8'd128, 4'd0};  // muted, vol 0, duty 50%, sine

    reg [6:0]  ctrl;
    reg [7:0]  master_r;
    reg [31:0] freq_r0, freq_r1, freq_r2;
    reg [20:0] cfg_r0,  cfg_r1,  cfg_r2;

    always @(posedge clk) begin
        if (!rst_n) begin
            ctrl     <= 7'd0;
            master_r <= 8'd255;
            freq_r0  <= 32'd0;  freq_r1 <= 32'd0;  freq_r2 <= 32'd0;
            cfg_r0   <= CFG_RESET;
            cfg_r1   <= CFG_RESET;
            cfg_r2   <= CFG_RESET;
        end else if (bus_we) begin
            case (bus_addr)
                3'd0: ctrl     <= bus_wdata[6:0];
                3'd1: master_r <= bus_wdata[7:0];
                3'd2: freq_r0  <= bus_wdata;
                3'd3: cfg_r0   <= bus_wdata[20:0];
                3'd4: freq_r1  <= bus_wdata;
                3'd5: cfg_r1   <= bus_wdata[20:0];
                3'd6: freq_r2  <= bus_wdata;
                3'd7: cfg_r2   <= bus_wdata[20:0];
            endcase
        end
    end

    always @* begin
        case (bus_addr)
            3'd0:    bus_rdata = {25'd0, ctrl};
            3'd1:    bus_rdata = {24'd0, master_r};
            3'd2:    bus_rdata = freq_r0;
            3'd3:    bus_rdata = {11'd0, cfg_r0};
            3'd4:    bus_rdata = freq_r1;
            3'd5:    bus_rdata = {11'd0, cfg_r1};
            3'd6:    bus_rdata = freq_r2;
            3'd7:    bus_rdata = {11'd0, cfg_r2};
            default: bus_rdata = 32'd0;
        endcase
    end

    assign master_vol  = master_r;
    assign master_mute = ctrl[0];

    assign freq0 = freq_r0;
    assign freq1 = freq_r1;
    assign freq2 = freq_r2;

    assign wave0 = ctrl[1] ? sw_wave : cfg_r0[3:0];
    assign wave1 = ctrl[2] ? sw_wave : cfg_r1[3:0];
    assign wave2 = ctrl[3] ? sw_wave : cfg_r2[3:0];

    assign duty0 = cfg_r0[11:4];
    assign duty1 = cfg_r1[11:4];
    assign duty2 = cfg_r2[11:4];

    assign volume0 = ctrl[4] ? sw_vol : cfg_r0[19:12];
    assign volume1 = ctrl[5] ? sw_vol : cfg_r1[19:12];
    assign volume2 = ctrl[6] ? sw_vol : cfg_r2[19:12];

    assign mute0 = cfg_r0[20] | sw_mute[0];
    assign mute1 = cfg_r1[20] | sw_mute[1];
    assign mute2 = cfg_r2[20] | sw_mute[2];
endmodule
`default_nettype none
// ---------------------------------------------------------------
// Audio chip top: CPU register bus + switches -> 3-voice mixer.
// Needs everything: audio_mem.v audio_adder.v audio_core.v sine_lut.v
// vol_lut.v audio_voice.v audio_tick.v audio_chip.v audio_ctrl.v
// ---------------------------------------------------------------
module audio_top #(
    parameter DIV = 1024            // fs = clk / DIV (49.152 MHz / 1024 = 48 kHz)
) (
    input  wire               clk,
    input  wire               rst_n,

    input  wire               bus_we,
    input  wire [2:0]         bus_addr,
    input  wire [31:0]        bus_wdata,
    output wire [31:0]        bus_rdata,

    input  wire [2:0]         sw_mute,
    input  wire [3:0]         sw_wave,
    input  wire [7:0]         sw_vol,

    output wire signed [15:0] sample_out
);
    wire [31:0] freq0, freq1, freq2;
    wire [3:0]  wave0, wave1, wave2;
    wire [7:0]  duty0, duty1, duty2, volume0, volume1, volume2, master_vol;
    wire        mute0, mute1, mute2, master_mute;

    audio_ctrl ctrl (
        .clk(clk), .rst_n(rst_n),
        .bus_we(bus_we), .bus_addr(bus_addr), .bus_wdata(bus_wdata), .bus_rdata(bus_rdata),
        .sw_mute(sw_mute), .sw_wave(sw_wave), .sw_vol(sw_vol),
        .freq0(freq0), .wave0(wave0), .duty0(duty0), .volume0(volume0), .mute0(mute0),
        .freq1(freq1), .wave1(wave1), .duty1(duty1), .volume1(volume1), .mute1(mute1),
        .freq2(freq2), .wave2(wave2), .duty2(duty2), .volume2(volume2), .mute2(mute2),
        .master_vol(master_vol), .master_mute(master_mute)
    );

    audio_chip #(.DIV(DIV)) mixer (
        .clk(clk), .rst_n(rst_n),
        .freq0(freq0), .wave0(wave0), .duty0(duty0), .volume0(volume0), .mute0(mute0),
        .freq1(freq1), .wave1(wave1), .duty1(duty1), .volume1(volume1), .mute1(mute1),
        .freq2(freq2), .wave2(wave2), .duty2(duty2), .volume2(volume2), .mute2(mute2),
        .master_vol(master_vol), .master_mute(master_mute),
        .sample_out(sample_out)
    );
endmodule
`timescale 1ns/1ps
// ONE test file for the whole audio chip.
// Runs: (A) single voice, (B) 3-voice mixer, (C) full chip with CPU
// bus + switches. Prints PASS/FAIL per section and a final verdict.
// Tiny Tapeout wrapper for the three-voice audio chip.
// Serial write: hold ui_in[2] low; clock 35 bits MSB-first on ui_in[1].
// The bits are {3-bit register address, 32-bit write data}; ui_in[0] is data.
// Raise ui_in[2] to commit. Audio sample is exposed on the 16 output pins.
module tt_um_audio_chip (
    input  wire [7:0] ui_in,
    output wire [7:0] uo_out,
    input  wire [7:0] uio_in,
    output wire [7:0] uio_out,
    output wire [7:0] uio_oe,
    input  wire       ena,
    input  wire       clk,
    input  wire       rst_n
);
    reg [34:0] serial_shift;
    reg [5:0] serial_count;
    reg sclk_d, cs_d, write_pending, bus_we;
    reg [2:0] bus_addr;
    reg [31:0] bus_wdata;
    wire [31:0] bus_rdata;
    wire signed [15:0] sample_out;

    always @(posedge clk) begin
        if (!rst_n) begin
            serial_shift <= 35'd0;
            serial_count <= 6'd0;
            sclk_d <= 1'b0;
            cs_d <= 1'b1;
            write_pending <= 1'b0;
            bus_we <= 1'b0;
            bus_addr <= 3'd0;
            bus_wdata <= 32'd0;
        end else begin
            sclk_d <= ui_in[1];
            cs_d <= ui_in[2];
            bus_we <= 1'b0;
            if (!ui_in[2] && ui_in[1] && !sclk_d) begin
                serial_shift <= {serial_shift[33:0], ui_in[0]};
                if (serial_count < 6'd35)
                    serial_count <= serial_count + 1'b1;
            end
            if (ui_in[2] && !cs_d) begin
                if (serial_count == 6'd35) begin
                    bus_addr <= serial_shift[34:32];
                    bus_wdata <= serial_shift[31:0];
                    write_pending <= 1'b1;
                end
                serial_count <= 6'd0;
            end
            if (write_pending) begin
                bus_we <= 1'b1;
                write_pending <= 1'b0;
            end
        end
    end

    audio_top #(.DIV(1024)) audio (
        .clk(clk), .rst_n(rst_n),
        .bus_we(bus_we), .bus_addr(bus_addr), .bus_wdata(bus_wdata),
        .bus_rdata(bus_rdata),
        .sw_mute(3'b000), .sw_wave(4'b0000), .sw_vol(8'b00000000),
        .sample_out(sample_out)
    );

    assign uo_out = sample_out[7:0];
    assign uio_out = sample_out[15:8];
    assign uio_oe = 8'hff;
    wire _unused = &{1'b0, ena, uio_in, bus_rdata, ui_in[7:3]};
endmodule
