## How it works

A host controls a UART (8N1, nominal 115200 baud), an SPI master (mode 0,
1 MHz, 8-bit MSB first), and a single-master I2C controller
(standard mode, nominal 100 kHz) using a common 10 MHz clock.
UART reception runs in the background. SPI transfers send and receive a
byte simultaneously. I2C supports a 7-bit address and a one-byte write
or a one-byte read, with ACK detection and STOP. It does not support
repeated START, clock stretching, or arbitration.

The eight dedicated inputs carry a 4-bit command operand, a 3-bit
opcode, and a command toggle. The eight dedicated outputs carry
the selected response nibble, acknowledgment toggle, error, valid,
and busy. UART, SPI, and I2C connect to the eight UIO pins.

## How to test

Provide an external 10 MHz clock, assert reset_n low, set UI to zero,
then release reset. To queue a command, wait for BUSY=0, put the opcode
on UI[6:4] and operand on UI[3:0], and flip UI[7]. Keep the bus stable
until UO[4] matches UI[7]. Hold changes synchronous to clk.
Write the low and high nibbles using opcodes 0 and 1, respectively.
Then send opcode 2 to transmit UART, 3 for SPI, 4 for I2C write,
5 to load an I2C address from the data register, or 6 for I2C read.
Opcode 7, operand 0/1 selects the response low/high nibble;
operand 2 fetches a UART RX byte; operand 3 clears the result.
After a transaction, wait for BUSY=0 and inspect VALID/ERROR.
Read the two response nibbles with opcode 7.

The included automated cocotb tests model external UART, SPI, and
I2C devices. Test I2C only with pull-ups installed and slaves that do
not stretch the clock. I2C data and SCL are never driven high.

## External hardware

A host MCU, FPGA, or other digital controller can issue commands.
Connect a UART peer, an SPI slave, and an I2C slave (I2C lines need
pull-up resistors to a board-compatible I/O voltage). Use a common
ground, and appropriate level shifting where needed.
