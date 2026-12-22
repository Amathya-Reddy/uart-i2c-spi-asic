// SPDX-License-Identifier: Apache-2.0
`default_nettype none

// 10 MHz input clock. Host commands use a toggle handshake on ui_in[7].
module tt_um_amathya_reddy_serial_bridge (
    input  wire [7:0] ui_in,
    output wire [7:0] uo_out,
    input  wire [7:0] uio_in,
    output wire [7:0] uio_out,
    output wire [7:0] uio_oe,
    input  wire       ena,
    input  wire       clk,
    input  wire       rst_n
);
    localparam [1:0] IDLE=2'd0, UART=2'd1, SPI=2'd2, I2C=2'd3;
    reg [1:0] active;
    reg ack, valid, error_flag, response_hi;
    reg [7:0] data_reg, response, uart_buffer;
    reg [6:0] i2c_addr;
    reg uart_pending, uart_bad;
    reg uart_start, spi_start, i2c_start, i2c_read;

    wire uart_tx, uart_tx_done, uart_rx_done, uart_rx_error;
    wire [7:0] uart_rx_data;
    wire spi_cs_n, spi_sclk, spi_mosi, spi_done;
    wire [7:0] spi_result;
    wire scl_low, sda_low, i2c_done, i2c_error;
    wire [7:0] i2c_result;
    wire busy = active != IDLE;
    wire accept_cmd = !busy && (ui_in[7] != ack);
    wire fetch_uart = accept_cmd && ui_in[6:0] == 7'h72;

    uart_core #(.BIT_CLKS(8'd87)) uart_i (
        .clk(clk), .rst_n(rst_n), .tx_start(uart_start), .tx_data(data_reg),
        .tx(uart_tx), .tx_done(uart_tx_done), .rx(uio_in[0]),
        .rx_data(uart_rx_data), .rx_done(uart_rx_done), .rx_error(uart_rx_error)
    );
    spi_master #(.HALF_CLKS(8'd5)) spi_i (
        .clk(clk), .rst_n(rst_n), .start(spi_start), .data_in(data_reg),
        .miso(uio_in[2]), .mosi(spi_mosi), .sclk(spi_sclk), .cs_n(spi_cs_n),
        .data_out(spi_result), .done(spi_done)
    );
    i2c_master #(.HALF_CLKS(8'd50)) i2c_i (
        .clk(clk), .rst_n(rst_n), .start(i2c_start), .read_mode(i2c_read),
        .addr(i2c_addr), .data_in(data_reg), .scl_in(uio_in[6]), .sda_in(uio_in[7]),
        .scl_low(scl_low), .sda_low(sda_low),
        .data_out(i2c_result), .done(i2c_done), .error(i2c_error)
    );

    // I2C: drive 0 or release (never actively drive high).
    assign uio_out = {2'b00, spi_cs_n, spi_sclk, spi_mosi, 1'b0, uart_tx, 1'b0};
    assign uio_oe  = {sda_low, scl_low, 1'b1, 1'b1, 1'b1, 1'b0, 1'b1, 1'b0};
    assign uo_out  = {busy, valid, error_flag, ack,
                      response_hi ? response[7:4] : response[3:0]};
    wire _unused = &{ena, uio_in[5:3], uio_in[1], 1'b0};

    always @(posedge clk) begin
        if (!rst_n) begin
            active <= IDLE;
            ack <= 0; valid <= 0; error_flag <= 0; response_hi <= 0;
            data_reg <= 0; response <= 0; i2c_addr <= 7'h50;
            uart_buffer <= 0; uart_pending <= 0; uart_bad <= 0;
            uart_start <= 0; spi_start <= 0; i2c_start <= 0; i2c_read <= 0;
        end else begin
            uart_start <= 0; spi_start <= 0; i2c_start <= 0;
            // Start only when the previous operation is complete. Acknowledge
            // every accepted command with its toggle bit.
            if (accept_cmd) begin
                ack <= ui_in[7];
                case (ui_in[6:4])
                    3'd0: data_reg[3:0] <= ui_in[3:0];
                    3'd1: data_reg[7:4] <= ui_in[3:0];
                    3'd2: begin
                        active <= UART; uart_start <= 1;
                        valid <= 0; error_flag <= 0;
                    end
                    3'd3: begin
                        active <= SPI; spi_start <= 1;
                        valid <= 0; error_flag <= 0;
                    end
                    3'd4: begin
                        active <= I2C; i2c_start <= 1; i2c_read <= 0;
                        valid <= 0; error_flag <= 0;
                    end
                    3'd5: i2c_addr <= data_reg[6:0];
                    3'd6: begin
                        active <= I2C; i2c_start <= 1; i2c_read <= 1;
                        valid <= 0; error_flag <= 0;
                    end
                    3'd7: begin
                        case (ui_in[3:0])
                            4'd0: response_hi <= 0;
                            4'd1: response_hi <= 1;
                            4'd2: begin
                                response <= uart_buffer;
                                valid <= uart_pending;
                                error_flag <= !uart_pending || uart_bad;
                                uart_pending <= 0;
                                uart_bad <= 0;
                            end
                            4'd3: begin
                                valid <= 0;
                                error_flag <= 0;
                                response <= 0;
                            end
                            default: error_flag <= 1;
                        endcase
                    end
                endcase
            end
            case (active)
                UART: if (uart_tx_done) begin
                    active <= IDLE; response <= data_reg; valid <= 1;
                end
                SPI: if (spi_done) begin
                    active <= IDLE; response <= spi_result; valid <= 1;
                end
                I2C: if (i2c_done) begin
                    active <= IDLE; response <= i2c_read ? i2c_result : data_reg;
                    valid <= !i2c_error; error_flag <= i2c_error;
                end
                default: begin end
            endcase
            // Background UART receiver: a one-byte mailbox. A simultaneous
            // fetch consumes the older byte while retaining the new byte.
            if (uart_rx_done) begin
                uart_buffer <= uart_rx_data;
                uart_pending <= 1;
                uart_bad <= uart_rx_error || (uart_pending && !fetch_uart);
            end
        end
    end
endmodule
