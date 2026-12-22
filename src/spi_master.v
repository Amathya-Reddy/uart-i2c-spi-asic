// SPDX-License-Identifier: Apache-2.0
`default_nettype none
// SPI mode 0 (CPOL=0, CPHA=0), 8-bit words, MSB first.
module spi_master #(
    parameter [7:0] HALF_CLKS = 8'd5
)(
    input wire clk, rst_n, start,
    input wire [7:0] data_in,
    input wire miso,
    output reg mosi, sclk, cs_n,
    output reg [7:0] data_out,
    output reg done
);
    reg [7:0] count, tx_shift, rx_shift;
    reg [2:0] bit_index;

    always @(posedge clk) begin
        if (!rst_n) begin
            mosi <= 0; sclk <= 0; cs_n <= 1; done <= 0;
            count <= 0; bit_index <= 0; tx_shift <= 0; rx_shift <= 0; data_out <= 0;
        end else begin
            done <= 0;
            if (cs_n) begin
                if (start) begin
                    cs_n <= 0;
                    sclk <= 0;
                    mosi <= data_in[7];
                    tx_shift <= data_in;
                    rx_shift <= 0;
                    bit_index <= 3'd7;
                    count <= 0;
                end
            end else if (count == HALF_CLKS - 8'd1) begin
                count <= 0;
                if (!sclk) begin
                    sclk <= 1;
                    rx_shift[bit_index] <= miso;
                end else begin
                    sclk <= 0;
                    if (bit_index == 0) begin
                        cs_n <= 1;
                        done <= 1;
                        data_out <= rx_shift;
                        mosi <= 0;
                    end else begin
                        bit_index <= bit_index - 3'd1;
                        mosi <= tx_shift[bit_index - 3'd1];
                    end
                end
            end else count <= count + 8'd1;
        end
    end
endmodule
