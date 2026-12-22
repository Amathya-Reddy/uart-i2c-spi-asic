// SPDX-License-Identifier: Apache-2.0
`default_nettype none
// Simple single-master, 7-bit I2C. One byte per transaction.
// Write: START address+W ACK data ACK STOP.
// Read:  START address+R ACK data NACK STOP.
// Open drain. No clock stretching, repeated START, or arbitration.
module i2c_master #(
    parameter [7:0] HALF_CLKS = 8'd50
)(
    input wire clk, rst_n, start, read_mode,
    input wire [6:0] addr,
    input wire [7:0] data_in,
    input wire scl_in, sda_in,
    output reg scl_low, sda_low,
    output reg [7:0] data_out,
    output reg done, error
);
    localparam [3:0] IDLE       = 4'd0,
                     START_HOLD = 4'd1,
                     SEND_LOW   = 4'd2,
                     SEND_HIGH  = 4'd3,
                     ACK_LOW    = 4'd4,
                     ACK_HIGH   = 4'd5,
                     RECV_LOW   = 4'd6,
                     RECV_HIGH  = 4'd7,
                     NACK_LOW   = 4'd8,
                     NACK_HIGH  = 4'd9,
                     STOP_LOW   = 4'd10,
                     STOP_HIGH  = 4'd11,
                     STOP_FREE  = 4'd12;
    reg [3:0] state;
    reg [7:0] count, tx_shift, saved_data, rx_shift;
    reg [2:0] bit_index;
    reg address_phase, reading;

    always @(posedge clk) begin
        if (!rst_n) begin
            state <= IDLE; count <= 0; scl_low <= 0; sda_low <= 0;
            data_out <= 0; done <= 0; error <= 0;
            tx_shift <= 0; saved_data <= 0; rx_shift <= 0;
            bit_index <= 0; address_phase <= 0; reading <= 0;
        end else begin
            done <= 0;
            if (state == IDLE) begin
                if (start) begin
                    count <= 0; error <= 0; data_out <= 0;
                    if (!scl_in || !sda_in) begin
                        error <= 1;
                        done <= 1;  // bus is not free
                    end else begin
                        sda_low <= 1;  // START while SCL is high
                        scl_low <= 0;
                        tx_shift <= {addr, read_mode};
                        saved_data <= data_in;
                        address_phase <= 1;
                        reading <= read_mode;
                        bit_index <= 3'd7;
                        rx_shift <= 0;
                        state <= START_HOLD;
                    end
                end
            end else begin
                // Change SDA only after SCL has been driven low for two
                // system clocks; avoid an unintended START/STOP from skew.
                if (count == 8'd1) begin
                    case (state)
                        SEND_LOW: sda_low <= !tx_shift[bit_index];
                        ACK_LOW, RECV_LOW, NACK_LOW: sda_low <= 0;
                        STOP_LOW: sda_low <= 1;
                        default: begin end
                    endcase
                end
                if (count == HALF_CLKS - 8'd1) begin
                    count <= 0;
                    case (state)
                        START_HOLD: begin
                            scl_low <= 1; state <= SEND_LOW;
                        end
                        SEND_LOW: begin
                            scl_low <= 0; state <= SEND_HIGH;
                        end
                        SEND_HIGH: begin
                            scl_low <= 1;
                            if (bit_index == 0) begin
                                state <= ACK_LOW;
                            end else begin
                                bit_index <= bit_index - 3'd1;
                                state <= SEND_LOW;
                            end
                        end
                        ACK_LOW: begin
                            scl_low <= 0; state <= ACK_HIGH;
                        end
                        ACK_HIGH: begin
                            scl_low <= 1;
                            if (sda_in) begin
                                error <= 1; state <= STOP_LOW;
                            end else if (address_phase) begin
                                address_phase <= 0; bit_index <= 3'd7;
                                if (reading) begin
                                    state <= RECV_LOW;
                                end else begin
                                    tx_shift <= saved_data;
                                    state <= SEND_LOW;
                                end
                            end else begin
                                state <= STOP_LOW;
                            end
                        end
                        RECV_LOW: begin
                            scl_low <= 0; state <= RECV_HIGH;
                        end
                        RECV_HIGH: begin
                            rx_shift[bit_index] <= sda_in;
                            scl_low <= 1;
                            if (bit_index == 0) state <= NACK_LOW;
                            else begin
                                bit_index <= bit_index - 3'd1; state <= RECV_LOW;
                            end
                        end
                        NACK_LOW: begin // SDA released: master NACKs last byte
                            scl_low <= 0; state <= NACK_HIGH;
                        end
                        NACK_HIGH: begin
                            scl_low <= 1; state <= STOP_LOW;
                            data_out <= rx_shift;
                        end
                        STOP_LOW: begin
                            scl_low <= 0; state <= STOP_HIGH;
                        end
                        STOP_HIGH: begin
                            sda_low <= 0; state <= STOP_FREE;
                        end
                        STOP_FREE: begin
                            done <= 1; state <= IDLE;
                        end
                        default: begin
                            state <= IDLE; scl_low <= 0; sda_low <= 0; error <= 1; done <= 1;
                        end
                    endcase
                end else count <= count + 8'd1;
            end
        end
    end
endmodule
