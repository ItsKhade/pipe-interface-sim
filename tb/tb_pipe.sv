// ============================================================
// PCIe PIPE Interface Testbench
// ============================================================
// Tests the PIPE PHY model through a complete link training
// sequence. Checks all key PIPE handshake state transitions:
//
//   TEST 1: Reset → Detect    (PhyStatus pulse expected)
//   TEST 2: Detect → Polling  (Receiver detection handshake)
//   TEST 3: Polling → L0      (Link training complete)
//   TEST 4: L0 loopback       (Data integrity check)
//   TEST 5: L0 → P1 → L0     (Power state transition)
//   TEST 6: L0 → P2 → L0     (Deep power state transition)
//   TEST 7: ElecIdle check    (TxElecIdle → RxElecIdle)
//
// EDA Playground: paste this file into testbench.sv
// Design file   : paste pipe_phy_model.v into design.sv
// Run options   : (none required)
// ============================================================

`timescale 1ns/1ps

module tb_pipe;

    // ── Clock & Reset ─────────────────────────────────────────
    // PIPE Gen1 = 250MHz (4ns period)
    logic pclk   = 0;
    logic reset_n = 0;
    always #2 pclk = ~pclk;   // 4ns period = 250MHz

    // ── PIPE Signal Declarations ──────────────────────────────
    // MAC → PHY
    logic [1:0]  power_down;
    logic        tx_detect_rx;
    logic        tx_elec_idle;
    logic        rate;
    logic [15:0] tx_data;
    logic [1:0]  tx_datak;

    // PHY → MAC
    logic        phy_status;
    logic [2:0]  rx_status;
    logic        rx_valid;
    logic        rx_elec_idle;
    logic [15:0] rx_data;
    logic [1:0]  rx_datak;

    // ── DUT ───────────────────────────────────────────────────
    pipe_phy_model dut (
        .pclk         (pclk),
        .reset_n      (reset_n),
        .power_down   (power_down),
        .tx_detect_rx (tx_detect_rx),
        .tx_elec_idle (tx_elec_idle),
        .rate         (rate),
        .tx_data      (tx_data),
        .tx_datak     (tx_datak),
        .phy_status   (phy_status),
        .rx_status    (rx_status),
        .rx_valid     (rx_valid),
        .rx_elec_idle (rx_elec_idle),
        .rx_data      (rx_data),
        .rx_datak     (rx_datak)
    );

    // ── Scoreboard counters ───────────────────────────────────
    integer pass_count = 0;
    integer fail_count = 0;

    // ── Utility tasks ─────────────────────────────────────────

    // Wait N posedges
    task wait_cycles(input integer n);
        repeat(n) @(posedge pclk);
    endtask

    // Wait for PhyStatus pulse with timeout
    task wait_phy_status(input integer timeout_cycles);
        integer i;
        for (i=0; i<timeout_cycles; i++) begin
            @(posedge pclk);
            if (phy_status) begin
                $display("[%0t] PhyStatus pulse detected", $time);
                return;
            end
        end
        $display("[%0t] ERROR: PhyStatus timeout after %0d cycles", $time, timeout_cycles);
        fail_count++;
    endtask

    // Check a signal value and report
    task check(
        input string    test_name,
        input logic [31:0] got,
        input logic [31:0] exp
    );
        if (got === exp) begin
            $display("[PASS] %-35s  got=0x%0h", test_name, got);
            pass_count++;
        end else begin
            $display("[FAIL] %-35s  exp=0x%0h  got=0x%0h", test_name, exp, got);
            fail_count++;
        end
    endtask

    // Check a 1-bit signal
    task check1(
        input string test_name,
        input logic  got,
        input logic  exp
    );
        if (got === exp) begin
            $display("[PASS] %-35s  got=%0b", test_name, got);
            pass_count++;
        end else begin
            $display("[FAIL] %-35s  exp=%0b  got=%0b", test_name, exp, got);
            fail_count++;
        end
    endtask

    // ── Main test sequence ────────────────────────────────────
    initial begin
        // Default MAC outputs
        power_down   = 2'b00;  // P0
        tx_detect_rx = 1'b0;
        tx_elec_idle = 1'b1;   // Start in electrical idle
        rate         = 1'b0;   // Gen1
        tx_data      = 16'h0;
        tx_datak     = 2'b00;

        $display("");
        $display("========================================");
        $display("  PCIe PIPE Interface Testbench");
        $display("  Spec: PCI Express Base Spec Rev 3.0");
        $display("        PIPE Specification Rev 4.4");
        $display("========================================");
        $display("");

        // ── Reset sequence ────────────────────────────────────
        $display("[TEST 1] Reset and PHY initialization");
        reset_n = 0;
        wait_cycles(4);
        reset_n = 1;
        $display("  Reset deasserted at %0t", $time);
        wait_cycles(2);

        // After reset deasserts, PHY should pulse PhyStatus
        // when it enters DETECT state
        wait_phy_status(20);
        @(posedge pclk); #1;
        check1("RxElecIdle after reset",  rx_elec_idle, 1'b1);
        check1("RxValid after reset",     rx_valid,     1'b0);
        $display("");

        // ── Receiver Detection ────────────────────────────────
        $display("[TEST 2] Receiver detection (DETECT state)");
        $display("  MAC asserts TxDetectRx");
        @(posedge pclk);
        tx_detect_rx = 1'b1;
        // Wait for PHY to detect receiver and pulse PhyStatus
        wait_phy_status(20);
        @(posedge pclk); #1;
        check("RxStatus = RCVR_LOCK (0x3)", rx_status, 3'b011);
        tx_detect_rx = 1'b0;
        $display("");

        // ── Link Training (POLLING → L0) ──────────────────────
        $display("[TEST 3] Link training - POLLING state");
        $display("  PHY sending TS1 ordered sets (COM+PAD)");
        wait_cycles(2);
        @(posedge pclk); #1;
        check1("RxElecIdle low during POLLING", rx_elec_idle, 1'b0);
        check1("RxValid high during POLLING",   rx_valid,     1'b1);
        check("RxData[7:0] = COM (0xBC)",        rx_data[7:0], 8'hBC);
        check("RxDatak[0] = 1 (K-symbol)",       rx_datak[0],  1'b1);

        $display("  Waiting for POLLING → L0 transition...");
        wait_phy_status(30);
        @(posedge pclk); #1;
        check1("PhyStatus on L0 entry",     phy_status,   1'b0); // already pulsed
        check1("RxElecIdle low in L0",      rx_elec_idle, 1'b0);
        check1("RxValid high in L0",        rx_valid,     1'b1);
        $display("");

        // ── L0 Data Loopback ─────────────────────────────────
        $display("[TEST 4] L0 operational - data loopback check");
        tx_elec_idle = 1'b0;   // Exit electrical idle
        tx_data      = 16'hABCD;
        tx_datak     = 2'b00;
        wait_cycles(2);
        @(posedge pclk); #1;
        check("Loopback: RxData = TxData",   rx_data,  16'hABCD);
        check("Loopback: RxDatak = TxDatak", rx_datak, 2'b00);

        // Try another data pattern
        @(posedge pclk);
        tx_data  = 16'h1234;
        tx_datak = 2'b01;   // K-symbol in byte 0
        wait_cycles(2);
        @(posedge pclk); #1;
        check("Loopback: RxData = 0x1234",   rx_data,  16'h1234);
        check("Loopback: RxDatak = 0b01",    rx_datak, 2'b01);
        $display("");

        // ── Electrical Idle ───────────────────────────────────
        $display("[TEST 5] Electrical idle detection");
        @(posedge pclk);
        tx_elec_idle = 1'b1;  // Assert electrical idle
        wait_cycles(2);
        @(posedge pclk); #1;
        check("TxElecIdle → RxData=0",    rx_data,  16'h0);
        check("TxElecIdle → RxDatak=0",   rx_datak, 2'b00);
        $display("");

        // ── P1 Power State Transition ─────────────────────────
        $display("[TEST 6] Power state: L0 → P1 → L0");
        tx_elec_idle = 1'b0;
        $display("  MAC requests P1 (power_down=2'b10)");
        @(posedge pclk);
        power_down = 2'b10;  // P1
        wait_phy_status(20);
        @(posedge pclk); #1;
        check1("RxElecIdle = 1 in P1",  rx_elec_idle, 1'b1);

        $display("  MAC requests P0 (return to L0)");
        @(posedge pclk);
        power_down = 2'b00;  // P0
        wait_phy_status(20);
        @(posedge pclk); #1;
        check1("RxValid = 1 back in L0", rx_valid, 1'b1);
        $display("");

        // ── P2 Power State Transition ─────────────────────────
        $display("[TEST 7] Power state: L0 → P2 → L0");
        $display("  MAC requests P2 (power_down=2'b11)");
        @(posedge pclk);
        power_down = 2'b11;  // P2
        wait_phy_status(20);
        @(posedge pclk); #1;
        check1("RxElecIdle = 1 in P2",  rx_elec_idle, 1'b1);
        check1("RxValid = 0 in P2",     rx_valid,     1'b0);

        $display("  MAC requests P0 (return to L0 from P2)");
        @(posedge pclk);
        power_down = 2'b00;  // P0
        wait_phy_status(30);  // P2 exit takes longer
        wait_cycles(2);
        @(posedge pclk); #1;
        check1("RxValid = 1 back in L0 (from P2)", rx_valid, 1'b1);
        $display("");

        // ── Summary ───────────────────────────────────────────
        $display("========================================");
        $display("  RESULTS");
        $display("  Total checks : %0d", pass_count + fail_count);
        $display("  PASSED       : %0d", pass_count);
        $display("  FAILED       : %0d", fail_count);
        if (fail_count == 0)
            $display("  *** ALL CHECKS PASSED ***");
        else
            $display("  *** %0d CHECKS FAILED ***", fail_count);
        $display("========================================");
        $display("");

        $finish;
    end

    // ── Waveform dump (for GTKWave) ───────────────────────────
    initial begin
        $dumpfile("waves.vcd");
        $dumpvars(0, tb_pipe);
    end

    // ── Timeout watchdog ──────────────────────────────────────
    initial begin
        #50000;
        $display("FATAL: Simulation timeout");
        $finish;
    end

endmodule
