# SPDX-License-Identifier: Apache-2.0
"""End-to-end protocol checks through the same pins used on the chip."""
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, FallingEdge, Timer

CLOCK_NS = 100
UART_BIT_NS = 8700
EXT_IDLE = 0xC1  # pull-up/released SCL & SDA, idle-high UART RX, SPI MISO low

async def tick(dut):
    await RisingEdge(dut.clk)
    await Timer(1, unit="ns")

async def wait_for(dut, predicate, limit=10000, what="condition"):
    for _ in range(limit):
        if predicate():
            return
        await tick(dut)
    raise AssertionError(f"Timeout waiting for {what}")

def line(dut, bit):
    return (int(dut.uio_in.value) >> bit) & 1

def output(dut, bit):
    return (int(dut.uo_out.value) >> bit) & 1

class Host:
    def __init__(self, dut):
        self.dut = dut
        self.toggle = 0

    async def command(self, op, nibble=0):
        await wait_for(self.dut, lambda: output(self.dut, 7) == 0, what="idle")
        await FallingEdge(self.dut.clk)
        self.toggle ^= 1
        self.dut.ui_in.value = (self.toggle << 7) | (op << 4) | nibble
        await tick(self.dut)
        await wait_for(self.dut, lambda: output(self.dut, 4) == self.toggle,
                       what="acknowledgement")

    async def load(self, byte):
        await self.command(0, byte & 15)
        await self.command(1, byte >> 4)

    async def result(self, expected, error=False):
        await wait_for(self.dut, lambda: output(self.dut, 7) == 0, what="completion")
        assert output(self.dut, 5) == int(error), "unexpected error status"
        assert output(self.dut, 6) == int(not error), "unexpected valid status"
        if not error:
            await self.command(7, 0)
            lo = int(self.dut.uo_out.value) & 15
            await self.command(7, 1)
            hi = int(self.dut.uo_out.value) & 15
            assert (hi << 4) | lo == expected, "wrong result byte"

async def init(dut):
    cocotb.start_soon(Clock(dut.clk, CLOCK_NS, unit="ns").start())
    dut.rst_n.value = 0
    dut.ena.value = 1
    dut.ui_in.value = 0
    dut.external_uio.value = EXT_IDLE
    for _ in range(10):
        await tick(dut)
    await FallingEdge(dut.clk)
    dut.rst_n.value = 1
    await tick(dut)
    assert int(dut.uio_oe.value) == 0x3A
    assert line(dut, 1) == 1 and line(dut, 5) == 1
    assert line(dut, 4) == 0 and line(dut, 6) == 1 and line(dut, 7) == 1
    return Host(dut)

async def uart_capture(dut):
    await wait_for(dut, lambda: line(dut, 1) == 0, what="UART start")
    await Timer(UART_BIT_NS // 2, unit="ns")
    assert line(dut, 1) == 0
    result = 0
    for i in range(8):
        await Timer(UART_BIT_NS, unit="ns")
        result |= line(dut, 1) << i
    await Timer(UART_BIT_NS, unit="ns")
    assert line(dut, 1) == 1, "UART stop bit"
    return result

async def uart_send(dut, byte, stop=1):
    # No other external pin is changed during this UART frame.
    await FallingEdge(dut.clk)
    for bit in [0] + [(byte >> i) & 1 for i in range(8)] + [stop]:
        dut.external_uio.value = (EXT_IDLE & ~1) | bit
        await Timer(UART_BIT_NS, unit="ns")
    dut.external_uio.value = EXT_IDLE
    for _ in range(10):
        await tick(dut)

@cocotb.test()
async def uart_tx_rx(dut):
    host = await init(dut)
    await host.load(0xA5)
    capture = cocotb.start_soon(uart_capture(dut))
    await host.command(2)
    assert await capture == 0xA5
    await host.result(0xA5)
    await uart_send(dut, 0x3C)
    await host.command(7, 2)
    await host.result(0x3C)
    # Fetch again without receiving a new byte: empty-mailbox status.
    await host.command(7, 2)
    await host.result(0, error=True)

async def spi_slave(dut, reply):
    await wait_for(dut, lambda: line(dut, 5) == 0, what="SPI chip select")
    observed = 0
    for i in range(7, -1, -1):
        assert line(dut, 4) == 0
        dut.external_uio.value = EXT_IDLE | (((reply >> i) & 1) << 2)
        await wait_for(dut, lambda: line(dut, 4) == 1, what="SPI rising edge")
        observed = (observed << 1) | line(dut, 3)
        assert line(dut, 5) == 0
        await wait_for(dut, lambda: line(dut, 4) == 0, what="SPI falling edge")
    assert line(dut, 5) == 1
    dut.external_uio.value = EXT_IDLE
    return observed

@cocotb.test()
async def spi_full_duplex(dut):
    host = await init(dut)
    for sent, reply in [(0x96, 0x69), (0x00, 0xFF), (0xFF, 0x00)]:
        await host.load(sent)
        slave = cocotb.start_soon(spi_slave(dut, reply))
        await host.command(3)
        assert await slave == sent
        await host.result(reply)

def slave_sda(dut, bit):
    dut.external_uio.value = (EXT_IDLE & ~0x80) | (bit << 7)

async def scl(dut, level):
    await wait_for(dut, lambda: line(dut, 6) == level, what=f"SCL={level}")

async def i2c_receive_byte(dut):
    observed = 0
    for _ in range(8):
        await scl(dut, 0)
        await scl(dut, 1)
        observed = (observed << 1) | line(dut, 7)
    await scl(dut, 0)
    return observed

async def i2c_ack(dut, acknowledge):
    slave_sda(dut, 0 if acknowledge else 1)
    await scl(dut, 1)
    # The master must release SDA for slave ACK/NACK.
    assert (int(dut.uio_oe.value) & 0x80) == 0
    assert line(dut, 7) == (0 if acknowledge else 1)
    await scl(dut, 0)
    slave_sda(dut, 1)

async def i2c_stop(dut):
    await scl(dut, 1)
    assert line(dut, 7) == 0
    await wait_for(dut, lambda: line(dut, 7) == 1, what="I2C STOP")
    assert line(dut, 6) == 1

async def i2c_slave(dut, expected_addr, write_byte=None, read_byte=None, nack=False):
    # START: SDA falls with SCL high.
    await wait_for(dut, lambda: line(dut, 6) == 1 and line(dut, 7) == 0,
                   what="I2C START")
    address_byte = await i2c_receive_byte(dut)
    assert address_byte == (expected_addr << 1) | int(read_byte is not None)
    await i2c_ack(dut, not nack)
    if not nack and write_byte is not None:
        assert await i2c_receive_byte(dut) == write_byte
        await i2c_ack(dut, True)
    elif not nack and read_byte is not None:
        for i in range(7, -1, -1):
            slave_sda(dut, (read_byte >> i) & 1)
            await scl(dut, 1)
            assert (int(dut.uio_oe.value) & 0x80) == 0
            await scl(dut, 0)
        slave_sda(dut, 1)
        await scl(dut, 1)
        assert line(dut, 7) == 1, "master must NACK last read byte"
        await scl(dut, 0)
    await i2c_stop(dut)

@cocotb.test()
async def i2c_write_read_nack(dut):
    host = await init(dut)
    await host.load(0x42)
    await host.command(5)
    await host.load(0xC3)
    slave = cocotb.start_soon(i2c_slave(dut, 0x42, write_byte=0xC3))
    await host.command(4)
    await slave
    await host.result(0xC3)

    slave = cocotb.start_soon(i2c_slave(dut, 0x42, read_byte=0x5B))
    await host.command(6)
    await slave
    await host.result(0x5B)

    slave = cocotb.start_soon(i2c_slave(dut, 0x42, nack=True))
    await host.command(4)
    await slave
    await host.result(0, error=True)

    # SDA held low before START: fail cleanly rather than issuing a transfer.
    slave_sda(dut, 0)
    await host.command(4)
    await host.result(0, error=True)
    slave_sda(dut, 1)
