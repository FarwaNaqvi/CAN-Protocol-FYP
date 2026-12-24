`timescale 1ns/1ps

module tb_can_extensive;

    // ========================================================================
    // Parameters
    // ========================================================================
    localparam CLK_PERIOD   = 20;       // 50 MHz
    localparam PRESCALER    = 6'd2;
    localparam PROP         = 4'd2;
    localparam PS1          = 4'd4;
    localparam PS2          = 4'd4;
    localparam RJW_VAL      = 4'd2;
    localparam TOTAL_TQ     = 1 + PROP + PS1 + PS2; // 11
    localparam BIT_CLOCKS   = PRESCALER * TOTAL_TQ;  // 22
    localparam BIT_NS       = BIT_CLOCKS * CLK_PERIOD; // 440ns
    // Max frame ~130 bits => ~57200ns. Use generous timeout.
    localparam FRAME_TIMEOUT = BIT_NS * 200;

    // ========================================================================
    // DUT Signals
    // ========================================================================
    logic        clock, reset_n;
    logic        can_tx_pin, can_rx_pin;
    logic        enable;
    logic [5:0]  config_prescaler;
    logic [3:0]  config_prop_seg, config_phase_seg1, config_phase_seg2, rjw;
    logic        loopback, listen_only;

    logic        tx_request;
    logic [10:0] tx_identifier;
    logic        tx_rtr;
    logic [3:0]  tx_dlc;
    logic [63:0] tx_data;
    logic        tx_active, tx_done, tx_success, tx_arbitration_lost;

    logic        rx_request;
    logic [10:0] rx_identifier;
    logic        rx_rtr;
    logic [3:0]  rx_dlc;
    logic [63:0] rx_data;
    logic [14:0] rx_crc;
    logic        rx_active, rx_done, rx_success;

    logic        bus_idle, error_active, error_passive, bus_off;
    logic [8:0]  tec, rec;
    logic        error_trigger, error_frame_active;

    // ========================================================================
    // Clock
    // ========================================================================
    initial clock = 0;
    always #(CLK_PERIOD/2) clock = ~clock;

    // ========================================================================
    // DUT
    // ========================================================================
    can_top dut (
        .clock(clock), .reset_n(reset_n),
        .can_tx_pin(can_tx_pin), .can_rx_pin(can_rx_pin),
        .enable(enable),
        .config_prescaler(config_prescaler),
        .config_prop_seg(config_prop_seg),
        .config_phase_seg1(config_phase_seg1),
        .config_phase_seg2(config_phase_seg2),
        .rjw(rjw),
        .loopback(loopback), .listen_only(listen_only),
        .tx_request(tx_request), .tx_identifier(tx_identifier),
        .tx_rtr(tx_rtr), .tx_dlc(tx_dlc), .tx_data(tx_data),
        .tx_active(tx_active), .tx_done(tx_done),
        .tx_success(tx_success), .tx_arbitration_lost(tx_arbitration_lost),
        .rx_request(rx_request),
        .rx_identifier(rx_identifier), .rx_rtr(rx_rtr),
        .rx_dlc(rx_dlc), .rx_data(rx_data), .rx_crc(rx_crc),
        .rx_active(rx_active), .rx_done(rx_done), .rx_success(rx_success),
        .bus_idle(bus_idle),
        .error_active(error_active), .error_passive(error_passive),
        .bus_off(bus_off),
        .tec(tec), .rec(rec),
        .error_trigger(error_trigger),
        .error_frame_active(error_frame_active)
    );

    // ========================================================================
    // Counters
    // ========================================================================
    int tests_passed = 0;
    int tests_failed = 0;
    int test_num     = 0;

    // ========================================================================
    // Helper Tasks
    // ========================================================================

    task automatic check(string name, logic cond);
        if (cond) begin
            $display("  [PASS] %s", name);
            tests_passed++;
        end else begin
            $display("  [FAIL] %s", name);
            tests_failed++;
        end
    endtask

    task automatic wait_clocks(int n);
        repeat(n) @(posedge clock);
    endtask

    task automatic apply_reset();
        reset_n          = 0;
        enable           = 0;
        can_rx_pin       = 1'b1;
        config_prescaler = PRESCALER;
        config_prop_seg  = PROP;
        config_phase_seg1= PS1;
        config_phase_seg2= PS2;
        rjw              = RJW_VAL;
        loopback         = 1'b1;
        listen_only      = 1'b0;
        tx_request       = 0;
        tx_identifier    = 11'h0;
        tx_rtr           = 0;
        tx_dlc           = 4'h0;
        tx_data          = 64'h0;
        rx_request       = 0;
        #200;
        reset_n = 1;
        #100;
        enable = 1;
        rx_request = 1;
    endtask

    task automatic wait_bus_idle(int timeout_ns);
        fork
            @(posedge bus_idle);
            begin #(timeout_ns); end
        join_any
        disable fork;
        if (!bus_idle) $display("  [WARN] Bus idle timeout");
    endtask

    // Send a frame and wait for both TX done and RX done with timeout
    task automatic send_and_verify(
        input  logic [10:0] id,
        input  logic        rtr_val,
        input  logic [3:0]  dlc_val,
        input  logic [63:0] data_val,
        output logic        tx_ok,
        output logic        rx_ok,
        output logic        id_match,
        output logic        dlc_match,
        output logic        data_match,
        output logic        rtr_match
    );
        logic tx_completed, rx_completed;
        tx_completed = 0;
        rx_completed = 0;
        tx_ok = 0; rx_ok = 0;
        id_match = 0; dlc_match = 0; data_match = 0; rtr_match = 0;

        // Setup frame
        tx_identifier = id;
        tx_rtr        = rtr_val;
        tx_dlc        = dlc_val;
        tx_data       = data_val;

        // Wait for bus idle
        wait_bus_idle(FRAME_TIMEOUT);

        // Pulse tx_request
        @(posedge clock);
        tx_request = 1;
        @(posedge clock);

        // Wait for tx_active then deassert request
        fork
            begin
                @(posedge tx_active);
                tx_request = 0;
            end
            begin
                #(FRAME_TIMEOUT);
                tx_request = 0;
            end
        join_any
        disable fork;

        // Wait for BOTH TX and RX completion (with timeout)
        fork
            begin
                // Inner fork: wait for both TX and RX
                fork
                    begin
                        @(posedge tx_done);
                        tx_completed = 1;
                        tx_ok = tx_success;
                    end
                    begin
                        @(posedge rx_done);
                        rx_completed = 1;
                        rx_ok = rx_success;
                        if (rx_success) begin
                            id_match   = (rx_identifier == id);
                            rtr_match  = (rx_rtr == rtr_val);
                            dlc_match  = (rx_dlc == dlc_val);
                            if (rtr_val || dlc_val == 0) begin
                                data_match = 1;
                            end else begin
                                logic [63:0] mask;
                                int bits;
                                bits = (dlc_val <= 8) ? dlc_val * 8 : 64;
                                mask = (~64'h0) << (64 - bits);
                                data_match = ((rx_data & mask) == (data_val & mask));
                            end
                        end
                    end
                join // Wait for BOTH
            end
            begin
                #(FRAME_TIMEOUT);
                $display("  [WARN] Frame timeout!");
            end
        join_any
        disable fork;

        // Small settle time
        wait_clocks(10);
    endtask

    task automatic send_invalid_and_verify(
        input  logic [10:0] id,
        input  logic        rtr_val,
        input  logic [3:0]  dlc_val,
        input  logic [63:0] data_val,
        output logic        tx_rejected,
        output logic        no_rx_activity
    );
        tx_rejected    = 1'b0;
        no_rx_activity = 1'b1;

        tx_identifier = id;
        tx_rtr        = rtr_val;
        tx_dlc        = dlc_val;
        tx_data       = data_val;

        wait_bus_idle(FRAME_TIMEOUT);

        @(posedge clock);
        tx_request = 1'b1;

        fork
            begin
                @(posedge tx_done);
                tx_rejected = !tx_success;
            end
            begin
                @(posedge rx_done);
                no_rx_activity = 1'b0;
            end
            begin
                #(FRAME_TIMEOUT);
            end
        join_any
        disable fork;

        @(posedge clock);
        tx_request = 1'b0;
        wait_clocks(10);

        no_rx_activity = no_rx_activity && !rx_active && !rx_done;
    endtask

    // ========================================================================
    // Main Test Sequence
    // ========================================================================
    initial begin
        logic tx_ok, rx_ok, id_m, dlc_m, data_m, rtr_m;

        $display("================================================================");
        $display(" CAN 2.0A EXTENSIVE TESTBENCH - Industry Grade");
        $display("================================================================");

        apply_reset();

        // ==============================================================
        // TEST 1: Initial State Verification
        // ==============================================================
        test_num++;
        $display("\n--- TEST %0d: Initial State ---", test_num);
        check("error_active on reset", error_active === 1'b1);
        check("error_passive off",     error_passive === 1'b0);
        check("bus_off off",           bus_off === 1'b0);
        check("TEC = 0",              tec === 9'd0);
        check("REC = 0",              rec === 9'd0);
        check("tx_active off",        tx_active === 1'b0);
        check("error_frame off",      error_frame_active === 1'b0);

        // Wait for bus idle
        wait_bus_idle(FRAME_TIMEOUT);
        check("bus_idle achieved",     bus_idle === 1'b1);

        // ==============================================================
        // TEST 2: Standard Data Frame (DLC=2, ID=0x1A5)
        // ==============================================================
        test_num++;
        $display("\n--- TEST %0d: Standard Frame (ID=0x1A5, DLC=2, Data=0xDEAD) ---", test_num);
        send_and_verify(11'h1A5, 1'b0, 4'd2, 64'hDEAD_0000_0000_0000,
                        tx_ok, rx_ok, id_m, dlc_m, data_m, rtr_m);
        check("TX success",    tx_ok);
        check("RX success",    rx_ok);
        check("ID match",      id_m);
        check("DLC match",     dlc_m);
        check("Data match",    data_m);
        check("TEC still 0",   tec === 9'd0);
        check("REC still 0",   rec === 9'd0);

        // ==============================================================
        // TEST 3: Zero Data Length (DLC=0)
        // ==============================================================
        test_num++;
        $display("\n--- TEST %0d: Zero Data Frame (ID=0x000, DLC=0) ---", test_num);
        send_and_verify(11'h000, 1'b0, 4'd0, 64'h0,
                        tx_ok, rx_ok, id_m, dlc_m, data_m, rtr_m);
        check("TX success",    tx_ok);
        check("RX success",    rx_ok);
        check("ID match",      id_m);
        check("DLC match",     dlc_m);

        // ==============================================================
        // TEST 4: Max Data Length (DLC=8, full 64 bits)
        // ==============================================================
        test_num++;
        $display("\n--- TEST %0d: Max Data Frame (ID=0x7EF, DLC=8) ---", test_num);
        send_and_verify(11'h7EF, 1'b0, 4'd8, 64'h0123_4567_89AB_CDEF,
                        tx_ok, rx_ok, id_m, dlc_m, data_m, rtr_m);
        check("TX success",    tx_ok);
        check("RX success",    rx_ok);
        check("ID match",      id_m);
        check("DLC match",     dlc_m);
        check("Data match",    data_m);

        // ==============================================================
        // TEST 5: RTR Frame (Remote Request)
        // ==============================================================
        test_num++;
        $display("\n--- TEST %0d: RTR Frame (ID=0x100) ---", test_num);
        send_and_verify(11'h100, 1'b1, 4'd4, 64'h0,
                        tx_ok, rx_ok, id_m, dlc_m, data_m, rtr_m);
        check("TX success",    tx_ok);
        check("RX success",    rx_ok);
        check("ID match",      id_m);
        check("RTR match",     rtr_m);
        check("DLC match",     dlc_m);

        // ==============================================================
        // TEST 6: All-Ones Data (Heavy Bit Stuffing)
        // ==============================================================
        test_num++;
        $display("\n--- TEST %0d: All-Ones Data (ID=0x555, DLC=4) ---", test_num);
        send_and_verify(11'h555, 1'b0, 4'd4, 64'hFFFF_FFFF_0000_0000,
                        tx_ok, rx_ok, id_m, dlc_m, data_m, rtr_m);
        check("TX success",    tx_ok);
        check("RX success",    rx_ok);
        check("Data match",    data_m);

        // ==============================================================
        // TEST 7: All-Zeros Data (Heavy Bit Stuffing)
        // ==============================================================
        test_num++;
        $display("\n--- TEST %0d: All-Zeros Data (ID=0x2AA, DLC=4) ---", test_num);
        send_and_verify(11'h2AA, 1'b0, 4'd4, 64'h0000_0000_0000_0000,
                        tx_ok, rx_ok, id_m, dlc_m, data_m, rtr_m);
        check("TX success",    tx_ok);
        check("RX success",    rx_ok);
        check("Data match",    data_m);

        // ==============================================================
        // TEST 8: Alternating Pattern (0x55AA55AA)
        // ==============================================================
        test_num++;
        $display("\n--- TEST %0d: Alternating Pattern (DLC=8) ---", test_num);
        send_and_verify(11'h3C0, 1'b0, 4'd8, 64'h55AA_55AA_55AA_55AA,
                        tx_ok, rx_ok, id_m, dlc_m, data_m, rtr_m);
        check("TX success",    tx_ok);
        check("RX success",    rx_ok);
        check("Data match",    data_m);

        // ==============================================================
        // TEST 9: Single Byte (DLC=1)
        // ==============================================================
        test_num++;
        $display("\n--- TEST %0d: Single Byte (ID=0x001, DLC=1, Data=0xAB) ---", test_num);
        send_and_verify(11'h001, 1'b0, 4'd1, 64'hAB00_0000_0000_0000,
                        tx_ok, rx_ok, id_m, dlc_m, data_m, rtr_m);
        check("TX success",    tx_ok);
        check("RX success",    rx_ok);
        check("ID match",      id_m);
        check("DLC match",     dlc_m);
        check("Data match",    data_m);

        // ==============================================================
        // TEST 10: Back-to-Back Frames (3 rapid frames)
        // ==============================================================
        test_num++;
        $display("\n--- TEST %0d: Back-to-Back Frames (3 frames) ---", test_num);
        begin
            automatic int success_count = 0;
            for (int i = 0; i < 3; i++) begin
                send_and_verify(11'h200 + i[10:0], 1'b0, 4'd2,
                                {8'(i+1), 8'(i+2), 48'h0},
                                tx_ok, rx_ok, id_m, dlc_m, data_m, rtr_m);
                if (tx_ok && rx_ok && id_m && data_m) success_count++;
            end
            check("All 3 frames passed", success_count == 3);
        end

        // ==============================================================
        // TEST 11: DLC=3, 5, 6, 7 (Odd sizes)
        // ==============================================================
        test_num++;
        $display("\n--- TEST %0d: Various DLC Sizes (3,5,6,7) ---", test_num);
        begin
            automatic int pass_count = 0;
            automatic logic [3:0] dlcs [4] = '{4'd3, 4'd5, 4'd6, 4'd7};
            for (int i = 0; i < 4; i++) begin
                send_and_verify(11'h300 + i[10:0], 1'b0, dlcs[i],
                                64'hCAFE_BABE_DEAD_BEEF,
                                tx_ok, rx_ok, id_m, dlc_m, data_m, rtr_m);
                if (tx_ok && rx_ok && dlc_m && data_m) pass_count++;
                else $display("    DLC=%0d failed: tx=%b rx=%b dlc=%b data=%b",
                              dlcs[i], tx_ok, rx_ok, dlc_m, data_m);
            end
            check("All 4 DLC sizes passed", pass_count == 4);
        end

        // ==============================================================
        // TEST 12: Extreme Legal IDs (0x000, 0x7EF, 0x555, 0x2AA)
        // ==============================================================
        test_num++;
        $display("\n--- TEST %0d: Extreme Identifier Values ---", test_num);
        begin
            automatic int pass_count = 0;
            automatic logic [10:0] ids [4] = '{11'h000, 11'h7EF, 11'h555, 11'h2AA};
            for (int i = 0; i < 4; i++) begin
                send_and_verify(ids[i], 1'b0, 4'd1, 64'hFF00_0000_0000_0000,
                                tx_ok, rx_ok, id_m, dlc_m, data_m, rtr_m);
                if (tx_ok && rx_ok && id_m) pass_count++;
                else $display("    ID=0x%03h failed", ids[i]);
            end
            check("All 4 IDs passed", pass_count == 4);
        end

        // ==============================================================
        // TEST 13: Error Counters Stay Zero After Good Frames
        // ==============================================================
        test_num++;
        $display("\n--- TEST %0d: Error Counters After Good Traffic ---", test_num);
        check("TEC = 0 after all good frames", tec === 9'd0);
        check("REC = 0 after all good frames", rec === 9'd0);
        check("Still error_active",           error_active === 1'b1);
        check("Not error_passive",            error_passive === 1'b0);
        check("Not bus_off",                  bus_off === 1'b0);

        // ==============================================================
        // TEST 14: Stress Test (10 rapid frames)
        // ==============================================================
        test_num++;
        $display("\n--- TEST %0d: Stress Test (10 Rapid Frames) ---", test_num);
        begin
            automatic int pass_count = 0;
            for (int i = 0; i < 10; i++) begin
                send_and_verify(11'h400 + i[10:0], 1'b0, 4'd4,
                                {16'(i*256 + i), 16'(~i), 32'hA5A5_5A5A},
                                tx_ok, rx_ok, id_m, dlc_m, data_m, rtr_m);
                if (tx_ok && rx_ok && id_m && dlc_m && data_m)
                    pass_count++;
                else
                    $display("    Frame %0d failed: tx=%b rx=%b id=%b dlc=%b data=%b",
                             i, tx_ok, rx_ok, id_m, dlc_m, data_m);
            end
            check($sformatf("All 10 stress frames passed (%0d/10)", pass_count),
                  pass_count == 10);
        end

        // ==============================================================
        // TEST 15: Verify No Spurious Errors
        // ==============================================================
        test_num++;
        $display("\n--- TEST %0d: Final Error State Check ---", test_num);
        check("TEC = 0 after stress",  tec === 9'd0);
        check("REC = 0 after stress",  rec === 9'd0);
        check("error_active",          error_active === 1'b1);
        check("No bus_off",            bus_off === 1'b0);

        // ==============================================================
        // TEST 16: RTR with different DLCs
        // ==============================================================
        test_num++;
        $display("\n--- TEST %0d: RTR Frames with DLC 0,2,8 ---", test_num);
        begin
            automatic int pass_count = 0;
            automatic logic [3:0] dlcs [3] = '{4'd0, 4'd2, 4'd8};
            for (int i = 0; i < 3; i++) begin
                send_and_verify(11'h500 + i[10:0], 1'b1, dlcs[i], 64'h0,
                                tx_ok, rx_ok, id_m, dlc_m, data_m, rtr_m);
                if (tx_ok && rx_ok && rtr_m && dlc_m) pass_count++;
            end
            check("All 3 RTR frames passed", pass_count == 3);
        end

        // ==============================================================
        // TEST 17: Walking-1 Data Pattern (DLC=8)
        // ==============================================================
        test_num++;
        $display("\n--- TEST %0d: Walking-1 Pattern ---", test_num);
        begin
            automatic int pass_count = 0;
            for (int i = 0; i < 8; i++) begin
                logic [63:0] pattern;
                pattern = 64'h0;
                pattern[63 - i*8 +: 8] = 8'h01 << (i % 8);
                send_and_verify(11'h600 + i[10:0], 1'b0, 4'd8, pattern,
                                tx_ok, rx_ok, id_m, dlc_m, data_m, rtr_m);
                if (tx_ok && rx_ok && data_m) pass_count++;
                else $display("    Byte %0d failed", i);
            end
            check($sformatf("Walking-1: %0d/8 passed", pass_count),
                  pass_count == 8);
        end

        // ==============================================================
        // TEST 18: Bosch 2.0A Illegal Frame Rejection
        // ==============================================================
        test_num++;
        $display("\n--- TEST %0d: Illegal Frame Rejection ---", test_num);
        begin
            logic rejected, no_rx;

            send_invalid_and_verify(11'h7FF, 1'b0, 4'd8, 64'h0123_4567_89AB_CDEF,
                                    rejected, no_rx);
            check("Reject illegal ID 0x7FF", rejected);
            check("Illegal ID creates no RX frame", no_rx);

            send_invalid_and_verify(11'h123, 1'b0, 4'd9, 64'h0123_4567_89AB_CDEF,
                                    rejected, no_rx);
            check("Reject illegal DLC 9", rejected);
            check("Illegal DLC creates no RX frame", no_rx);
        end

        // ==============================================================
        // RESULTS
        // ==============================================================
        $display("\n================================================================");
        $display(" RESULTS: %0d PASSED, %0d FAILED out of %0d",
                 tests_passed, tests_failed, tests_passed + tests_failed);
        $display("================================================================");
        if (tests_failed == 0)
            $display(">>> ALL CAN TESTS PASSED <<<");
        else
            $display(">>> SOME TESTS FAILED <<<");
        $display("================================================================\n");

        #1000;
        $finish;
    end

    // ========================================================================
    // Global Timeout Watchdog
    // ========================================================================
    initial begin
        #(CLK_PERIOD * 5_000_000);
        $display("\n[FATAL] Global timeout!");
        $finish;
    end

endmodule
