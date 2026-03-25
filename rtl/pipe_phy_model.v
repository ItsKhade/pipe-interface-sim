// ============================================================
// PCIe PIPE PHY Model — Design Under Test
// ============================================================
// Models a PCIe PIPE-compliant PHY stub.
// PIPE = PHY Interface for PCI Express (PCIe Base Spec §4.2)
//
// This model implements the key PIPE control signals:
//   MAC → PHY : PowerDown, TxDetectRx, TxElecIdle, Rate
//   PHY → MAC : PhyStatus, RxStatus, RxValid, RxElecIdle
//
// State machine models PHY link training sequence:
//   RESET → DETECT → POLLING → L0 (operational)
// ============================================================

`timescale 1ns/1ps

module pipe_phy_model (
    input  wire        pclk,           // PIPE clock (250MHz for Gen1)
    input  wire        reset_n,        // Active-low reset

    // MAC → PHY signals
    input  wire [1:0]  power_down,     // 00=P0, 01=P0s, 10=P1, 11=P2
    input  wire        tx_detect_rx,   // Trigger receiver detection
    input  wire        tx_elec_idle,   // Transmit electrical idle
    input  wire        rate,           // 0=Gen1(2.5G), 1=Gen2(5G)
    input  wire [15:0] tx_data,        // Transmit data (16-bit @ 250MHz)
    input  wire [1:0]  tx_datak,       // Transmit data/K symbol select

    // PHY → MAC signals
    output reg         phy_status,     // PHY status (1=change complete)
    output reg  [2:0]  rx_status,      // Receiver status code
    output reg         rx_valid,       // Received data valid
    output reg         rx_elec_idle,   // Receiver electrical idle detected
    output reg  [15:0] rx_data,        // Received data
    output reg  [1:0]  rx_datak        // Received K-symbol indicator
);

    // RxStatus codes (PIPE spec Table 5-1)
    localparam RX_OK         = 3'b000; // Normal operation
    localparam RX_SKP_ADDED  = 3'b001; // Skip ordered set added
    localparam RX_SKP_RMVD   = 3'b010; // Skip ordered set removed
    localparam RX_RCVR_LOCK  = 3'b011; // Receiver detected / locked
    localparam RX_DISPARITY  = 3'b100; // Disparity error
    localparam RX_SYMBOL_ERR = 3'b101; // Symbol error
    localparam RX_ELEC_IDLE  = 3'b110; // Electrical idle exit

    // PowerDown states
    localparam PD_P0  = 2'b00;
    localparam PD_P0S = 2'b01;
    localparam PD_P1  = 2'b10;
    localparam PD_P2  = 2'b11;

    // PHY internal state machine
    localparam ST_RESET   = 3'd0;
    localparam ST_DETECT  = 3'd1;
    localparam ST_POLLING = 3'd2;
    localparam ST_L0      = 3'd3;
    localparam ST_P1      = 3'd4;
    localparam ST_P2      = 3'd5;

    reg [2:0] state, next_state;
    reg [7:0] delay_cnt;     // counter for timed responses
    reg       phy_status_d;

    // COM character (K28.5) for TS1/TS2 ordered sets
    localparam COM_CHAR = 8'hBC;

    // ── State register ────────────────────────────────────────
    always @(posedge pclk or negedge reset_n) begin
        if (!reset_n) begin
            state     <= ST_RESET;
            delay_cnt <= 8'h0;
        end else begin
            state <= next_state;
            if (state != next_state)
                delay_cnt <= 8'h0;
            else if (delay_cnt < 8'hFF)
                delay_cnt <= delay_cnt + 1;
        end
    end

    // ── Next state logic ─────────────────────────────────────
    always @(*) begin
        next_state = state;
        case (state)
            ST_RESET: begin
                // Exit reset after 4 cycles
                if (delay_cnt >= 8'd3)
                    next_state = ST_DETECT;
            end
            ST_DETECT: begin
                // Receiver detection triggered by MAC
                if (tx_detect_rx && delay_cnt >= 8'd4)
                    next_state = ST_POLLING;
            end
            ST_POLLING: begin
                // Send TS1/TS2 ordered sets — move to L0 after training
                if (delay_cnt >= 8'd8)
                    next_state = ST_L0;
            end
            ST_L0: begin
                // Operational — handle power state transitions
                if (power_down == PD_P1)
                    next_state = ST_P1;
                else if (power_down == PD_P2)
                    next_state = ST_P2;
            end
            ST_P1: begin
                if (power_down == PD_P0 && delay_cnt >= 8'd3)
                    next_state = ST_L0;
            end
            ST_P2: begin
                if (power_down == PD_P0 && delay_cnt >= 8'd6)
                    next_state = ST_L0;
            end
            default: next_state = ST_RESET;
        endcase
    end

    // ── Output logic ─────────────────────────────────────────
    always @(posedge pclk or negedge reset_n) begin
        if (!reset_n) begin
            phy_status   <= 1'b0;
            rx_status    <= RX_OK;
            rx_valid     <= 1'b0;
            rx_elec_idle <= 1'b1;  // Idle at reset
            rx_data      <= 16'h0;
            rx_datak     <= 2'b00;
        end else begin
            // Defaults
            phy_status   <= 1'b0;
            rx_status    <= RX_OK;
            rx_valid     <= 1'b0;
            rx_elec_idle <= 1'b1;

            case (next_state)
                ST_RESET: begin
                    rx_elec_idle <= 1'b1;
                    rx_valid     <= 1'b0;
                end

                ST_DETECT: begin
                    // PhyStatus pulses when state changes to DETECT
                    if (state == ST_RESET)
                        phy_status <= 1'b1;
                    rx_elec_idle <= 1'b1;
                end

                ST_POLLING: begin
                    // PhyStatus pulses when receiver is detected
                    if (state == ST_DETECT) begin
                        phy_status <= 1'b1;
                        rx_status  <= RX_RCVR_LOCK;
                    end
                    // Send TS1 ordered sets (COM + PAD characters)
                    rx_elec_idle <= 1'b0;
                    rx_valid     <= 1'b1;
                    rx_data      <= {8'hF7, COM_CHAR};  // PAD + COM
                    rx_datak     <= 2'b01;               // K-symbol in byte 0
                end

                ST_L0: begin
                    // PhyStatus pulses on L0 entry
                    if (state == ST_POLLING || state == ST_P1 || state == ST_P2) begin
                        phy_status <= 1'b1;
                        rx_status  <= RX_ELEC_IDLE;
                    end
                    rx_elec_idle <= 1'b0;
                    rx_valid     <= 1'b1;
                    // Echo TX data back (loopback model for testing)
                    if (!tx_elec_idle) begin
                        rx_data  <= tx_data;
                        rx_datak <= tx_datak;
                    end else begin
                        rx_data  <= 16'h0;
                        rx_datak <= 2'b00;
                    end
                end

                ST_P1: begin
                    if (state == ST_L0) begin
                        phy_status   <= 1'b1;
                        rx_elec_idle <= 1'b1;
                    end
                end

                ST_P2: begin
                    if (state == ST_L0) begin
                        phy_status   <= 1'b1;
                        rx_elec_idle <= 1'b1;
                    end
                end
            endcase
        end
    end

endmodule
