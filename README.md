# UART + I2C + SPI Serial Bridge (Tiny Tapeout IHP)

A deliberately small digital ASIC project for the official Tiny Tapeout IHP
template. The **RTL and CI test files are provided; successful simulation,
physical implementation, and fabrication have not yet been established**.
No GDSII file is included: GitHub Actions must build it.

## Design

| Peripheral | Implementation | Nominal speed at 10 MHz clk |
|---|---|---|
| UART | TX and buffered RX, 8 data bits, no parity, 1 stop bit | 115200 baud (actual 114942.5) |
| SPI | Single-chip-select master, mode 0, MSB first, full duplex, one byte per CS assertion | 1 MHz |
| I2C | Single master, 7-bit address, 1-byte write/read, ACK/NACK check | 100 kHz |

- Configured PDK: `ihp-sg13cmos5l` (IHP 130 nm CMOS).
- Tile allocation: `2x2` (419.52 × 313.74 µm, about 0.1316 mm²).
  This is an initial conservative choice, **not** a measured area/fit.
- `CLOCK_PERIOD` is 100 ns (10 MHz); `clock_hz` in the manifest is 10000000.
  A successful timing report is needed to establish timing closure.
- One peripheral transaction is active at a time; UART RX remains active.
  A host toggles a strobe to issue commands.
- UART receives into a one-byte mailbox, overwriting the older byte on overrun;
  fetching reports the newest byte and any detected frame/overrun error.
  No parity or hardware flow control.
- SPI transfers are independently framed bytes; no multi-byte CS hold.
- I2C uses open-drain outputs; install appropriate external pull-ups.
  It has no clock stretching, repeated START, arbitration, 10-bit address,
  or automatic register-address sequence. Many register-addressed sensors
  and EEPROM operations therefore require a future extension.

## Files

```
src/
  project.v         # TT top-level wrapper and host command interface
  uart.v            # UART TX/RX
  spi_master.v      # SPI byte master
  i2c_master.v      # I2C byte master
  config.json       # LibreLane physical design settings
info.yaml           # metadata, source files, tiles, clock, pinout
docs/info.md        # generated datasheet source
test/               # Icarus + cocotb RTL / gate-level tests
.github/workflows/  # official Tiny Tapeout GitHub Actions
LICENSE              # Apache-2.0
```

## Pin assignment

| Pin | Direction | Signal |
|---|---|---|
| UI[3:0] | Input | 4-bit operand |
| UI[6:4] | Input | Opcode |
| UI[7] | Input | Command toggle |
| UO[3:0] | Output | Response nibble |
| UO[4] | Output | Acknowledgment toggle |
| UO[5] | Output | Error |
| UO[6] | Output | Result valid |
| UO[7] | Output | Busy |
| UIO[0] | Input | UART RX |
| UIO[1] | Output | UART TX |
| UIO[2] | Input | SPI MISO |
| UIO[3] | Output | SPI MOSI |
| UIO[4] | Output | SPI SCLK |
| UIO[5] | Output | SPI CS_N |
| UIO[6] | Open drain | I2C SCL |
| UIO[7] | Open drain | I2C SDA |

The TT clock and active-low reset are separate. The design uses a synchronous
active-low reset. Reset with UI=0 and rst_n=0 for several clock edges;
BUSY/VALID/ERROR/ACK then read low. UART RX and open-drain I2C lines
should idle high. Use the development board's documented compatible I/O
voltage, not an assumed external 5 V supply.

## Command interface

Hold UI[3:0] and UI[6:4] stable around the rising clock edge. Wait until
BUSY=0 before issuing a command. Toggle UI[7] for each new command,
and keep UI stable until ACK (UO[4]) matches UI[7].
The interface assumes synchronous host inputs; an asynchronous host needs
appropriate CDC handling outside this starter design.

| Opcode (UI[6:4]) | Operand | Action |
|---:|---|---|
| 0 | nibble | Set DATA[3:0] |
| 1 | nibble | Set DATA[7:4] |
| 2 | ignored | Transmit DATA as UART frame |
| 3 | ignored | SPI transfer DATA, receive result |
| 4 | ignored | I2C write DATA to selected address |
| 5 | ignored | Set I2C 7-bit target to DATA[6:0]; reset address 0x50 |
| 6 | ignored | I2C read one byte from selected address |
| 7 | 0 | Select response low nibble |
| 7 | 1 | Select response high nibble |
| 7 | 2 | Fetch UART RX mailbox |
| 7 | 3 | Clear result/effectively acknowledge status |

For a UART TX or a successful I2C write, the response echoes DATA.
For SPI and an I2C read, it is the received byte.
VALID indicates a byte/operation result is present. ERROR indicates an
I2C NACK/bus-not-free condition, empty UART mailbox, receive framing/overrun
condition, or invalid opcode-7 operand. An erroneous UART frame may set both
VALID and ERROR. Other unsuccessful transfers have VALID=0.
Select response low, then high nibble with separate acknowledged commands.

### Example: UART send ASCII A (0x41)

Starting from reset with toggle=0:

1. UI=0x81: toggle=1, opcode=0, operand=1. Wait for ACK=1.
2. UI=0x14: toggle=0, opcode=1, operand=4. Wait for ACK=0.
3. UI=0xA0: toggle=1, opcode=2. Wait for ACK=1; then BUSY=0.
4. Check VALID=1 and ERROR=0. A UART receiver should decode 0x41.

## GitHub Actions — generate GDSII

1. Go to https://github.com/TinyTapeout/ttihp-verilog-template and press
   **Use this template → Create a new repository**. Create your own public
   repo if Tiny Tapeout submission requires it. Do not edit the upstream repo.
2. Extract this ZIP and copy its CONTENTS into the repo root, including
   the hidden `.github` directory (not the ZIP itself or an enclosing
   directory). Replace the template's existing source, metadata, test
   and documentation files. Keep any useful existing devcontainer files.
3. Set your real author in `info.yaml`. Before submission, choose a unique
   top module (e.g. tt_um_yourgithubname_serial_bridge) and update it in
   `src/project.v`, `info.yaml`, and `test/tb.v`.
4. Commit and push:
   ```bash
   git add .
   git commit -m "Implement UART I2C and SPI serial bridge"
   git push
   ```
5. On GitHub, open **Settings → Pages** and set Source to **GitHub Actions**
   so the viewer can publish. Enable workflows if GitHub asks.
6. Open **Actions → test** to inspect RTL test results. **Actions → gds**
   runs hardening, then precheck, gate-level tests and viewer. It triggers on
   a push; you can also use **Run workflow** manually. The template calls
   TinyTapeout/tt-gds-action@ttihp27a with ihp-sg13cmos5l. Use the version
   appropriate for your actual shuttle if the template requirements change.
7. In the successful gds run, scroll to the run summary's **Artifacts**.
   Download **tt_submission** and unzip it. The physical GDSII file is
   `tt_submission/tt_um_amathya_reddy_serial_bridge.gds` (the basename follows the
   configured top module). The same archive contains OASIS, LEF, gate-level
   Verilog, extracted SPEF(s), and build metrics. The **GDS_logs** archive
   contains intermediate files, reports, and the final flow output.
8. Review the lint, synthesis, routing, timing, precheck and gate-level
   test results. A successful build alone does not guarantee correct
   functional behavior or accepted fabrication. Fix any issues and push again.
9. Open the viewer link in the gds workflow summary. GitHub Pages publishes
   a 2D preview and links to Tiny Tapeout's viewer.
10. Only when ready, submit the repository/design at https://app.tinytapeout.com/.
    Producing a GDS is not itself a paid fabrication order.

## Local verification

With Icarus Verilog, make and Python available:

```bash
python -m pip install -r test/requirements.txt
cd test
make clean
make
python -m cocotb_tools.check_results results.xml
```

The tests check UART TX/RX and empty receive mailbox, three SPI full-duplex
transfers, I2C addressed write/read, NACK error, and bus-not-free error.
Open `tb.fst` with GTKWave or Surfer for waveforms. The exact same
cocotb tests are run against the gate-level netlist by the GDS workflow.

## Provenance and status

Workflow files, physical design config, test harness and license derive from
Tiny Tapeout's Apache-2.0 IHP Verilog template. The protocol RTL, host
interface, pin assignment and test vectors were written for this example.
The template's clock constraint and source manifest were adapted.
Manifest/source references and Python test syntax were checked locally.
No HDL simulator or physical design tool was available in the local
environment, so neither RTL test execution nor GDS generation is claimed.
GitHub Actions must verify the design before a tapeout is considered.
