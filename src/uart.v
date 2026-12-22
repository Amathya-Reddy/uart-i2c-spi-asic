// SPDX-License-Identifier: Apache-2.0
`default_nettype none
// Asynchronous serial UART, 8 data bits, no parity, one stop bit.
// Nominal 115200 baud with BIT_CLKS=87 and a 10 MHz input clock.
module uart_core #(
    parameter [7:0] BIT_CLKS = 8'd87
)(
    input wire clk, rst_n, tx_start,
    input wire [7:0] tx_data,
    output wire tx,
    output reg tx_done,
    input wire rx,
    output reg [7:0] rx_data,
    output reg rx_done, rx_error
);
    reg [9:0] tx_shift;
    reg [7:0] tx_count;
    reg [3:0] tx_index;
    reg tx_busy;
    assign tx = tx_busy ? tx_shift[0] : 1'b1;

    localparam [1:0] RX_IDLE=2'd0, RX_START=2'd1, RX_DATA=2'd2, RX_STOP=2'd3;
    reg rx_meta, rx_sync;
    reg [1:0] rx_state;
    reg [7:0] rx_count, rx_shift;
    reg [2:0] rx_index;

    always @(posedge clk) begin
        if (!rst_n) begin
            tx_shift <= 10'h3ff; tx_count <= 0; tx_index <= 0;
            tx_busy <= 0; tx_done <= 0;
        end else begin
            tx_done <= 0;
            if (!tx_busy) begin
                if (tx_start) begin
                    tx_shift <= {1'b1, tx_data, 1'b0};
                    tx_count <= 0; tx_index <= 0; tx_busy <= 1;
                end
            end else if (tx_count == BIT_CLKS - 8'd1) begin
                tx_count <= 0;
                if (tx_index == 4'd9) begin
                    tx_busy <= 0;
                    tx_done <= 1;
                end else begin
                    tx_shift <= {1'b1, tx_shift[9:1]};
                    tx_index <= tx_index + 4'd1;
                end
            end else tx_count <= tx_count + 8'd1;
        end
    end

    always @(posedge clk) begin
        if (!rst_n) begin
            rx_meta <= 1; rx_sync <= 1; rx_state <= RX_IDLE;
            rx_count <= 0; rx_index <= 0; rx_shift <= 0;
            rx_data <= 0; rx_done <= 0; rx_error <= 0;
        end else begin
            rx_meta <= rx;
            rx_sync <= rx_meta;
            rx_done <= 0;
            case (rx_state)
                RX_IDLE: if (!rx_sync) begin
                    rx_state <= RX_START;
                    rx_count <= 0;
                end
                RX_START: if (rx_count == (BIT_CLKS >> 1) - 8'd1) begin
                    rx_count <= 0;
                    if (!rx_sync) begin
                        rx_state <= RX_DATA;
                        rx_index <= 0;
                    end else rx_state <= RX_IDLE;  // false start
                end else rx_count <= rx_count + 8'd1;
                RX_DATA: if (rx_count == BIT_CLKS - 8'd1) begin
                    rx_count <= 0;
                    rx_shift[rx_index] <= rx_sync;
                    if (rx_index == 3'd7) rx_state <= RX_STOP;
                    else rx_index <= rx_index + 3'd1;
                end else rx_count <= rx_count + 8'd1;
                RX_STOP: if (rx_count == BIT_CLKS - 8'd1) begin
                    rx_data <= rx_shift;
                    rx_error <= !rx_sync;
                    rx_done <= 1;
                    rx_state <= RX_IDLE;
                end else rx_count <= rx_count + 8'd1;
                default: rx_state <= RX_IDLE;
            endcase
        end
    end
endmodule
