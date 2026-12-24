# Design and Hardware Implementation of a CAN Module for Space

Final Year Project, BS Electrical Engineering, UET Lahore, 2026 (2022-FYDP-29).
Supervised by Dr. Muhammad Tahir.

## Overview

A CAN 2.0A (11-bit identifier) controller written from scratch in SystemVerilog, based on the Bosch CAN 2.0 specification. It was simulated in QuestaSim and demonstrated on a Nexys A7-100T FPGA communicating with a Tiva C (TM4C123GH6PM) node over a physical CAN bus. The target use case is low-cost communication inside small satellites such as CubeSats.

## Features

1. Data frame transmission and reception, with remote frame (RTR) handling
2. Programmable bit timing with hard synchronization and resynchronization
3. Bitwise CSMA/CR arbitration
4. CRC-15 generation and checking
5. Bit stuffing and destuffing
6. Bit, stuff, CRC, form and ACK error detection
7. Active and passive error frames
8. Fault confinement with TEC/REC counters, Error Active, Error Passive and Bus Off states, and Bus Off recovery
9. Loopback and listen-only modes

## Architecture

`can_top` connects the transmit path, receive path, bit timing and error handling. A host drives it through a parallel interface (configuration, frame data and status signals). On the FPGA, `fpga_top` drives this interface using switches and buttons. The Tiva C is a separate node on the bus that uses its built-in CAN peripheral.

```mermaid
flowchart LR
    IO[Switches and buttons] --> TOP[can_top on FPGA]
    TOP --> IND[LEDs and 7-segment display]
    TOP <--> X1[CAN transceiver]
    X1 <--> BUS((CAN bus))
    BUS <--> X2[CAN transceiver]
    X2 <--> TIVA[Tiva C node]
    TIVA --> PC[UART terminal]
```

| Module | Description |
|---|---|
| `can_top` | Top level of the CAN controller |
| `can_tx` | Transmit state machine, including retransmission and suspend |
| `can_rx` | Receive state machine, ACK generation and overload condition |
| `bit_timing` | Time quantum generator, sampling and synchronization |
| `arbitration` | Detects loss of arbitration |
| `crc_calc` | CRC-15 |
| `bit_stuffing` / `bit_destuffing` | Inserts and removes stuff bits |
| `bit_error_detection` | Compares transmitted and received bus levels |
| `error_frame_generator` | Sends error flags and delimiter |
| `error_state_manager` | Error counters and node state |
| `fpga_top` | Board wrapper with button debouncing and display control |

## Repository Structure

```
Controller Area Network Protocol/
├── RTL/       SystemVerilog sources and Nexys A7 constraints (nexys_a7.xdc)
├── TBs/       SystemVerilog testbenches
└── Tiva C/    Firmware (tiva_can_main.c) and startup file (startup.s)
```

## Tools and Hardware

1. SystemVerilog, QuestaSim 2024.1
2. Nexys A7-100T FPGA board
3. Tiva C TM4C123GH6PM with TivaWare driver library
4. External CAN transceivers

## How to Run

### Simulation

From inside `Controller Area Network Protocol/`, in QuestaSim:

```sh
vlib work
vlog -sv RTL/*.sv TBs/tb_multi_node_arbitration.sv
vsim -c tb_multi_node_arbitration -do "run -all; quit"
```

Replace the testbench name to run another test. The testbenches cover:

| Area | Testbenches (`TBs/`) |
|---|---|
| General and FPGA integration | `tb_can_extensive`, `tb_fpga_top_integration` |
| Arbitration | `tb_multi_node_arbitration`, `tb_arbitration_stuff_exception_scope` |
| Bit timing | `tb_bit_timing_resync` |
| ACK and retransmission | `tb_auto_retransmit`, `tb_can_no_self_ack`, `tb_external_ack_no_local_rx`, `tb_single_node_ack_passive_no_busoff` |
| Errors and fault confinement | `tb_crc_error_timing`, `tb_error_frame_alignment`, `tb_bus_off_recovery`, `tb_tx_error_passive_suspend` |
| Overload | `tb_rx_overload_preserves_frame` |

### FPGA

1. Create a project for the Nexys A7-100T (for example in Vivado), add the files in `RTL/` and set `fpga_top` as the top module.
2. Generate the bitstream and program the board.
3. Connect a CAN transceiver to Pmod JA (JA1: TX, JA2: RX).

| Control | Function |
|---|---|
| BTNC | Reset |
| BTNU | Send a frame |
| BTNL / BTNR | Change upper ID bits / data pattern |
| SW15 / SW14 | Loopback / listen-only |
| SW13 | RTR |
| SW12 to SW9 | Data length (DLC) |
| SW8 to SW0 | Lower ID bits |

LEDs show bus and error status. The 7-segment display shows TEC, REC, received ID and DLC.

### Tiva C

1. Build `tiva_can_main.c` and `startup.s` with TivaWare (the code is set up for a Keil startup file) and flash the board.
2. Connect a CAN transceiver to PE4 (RX) and PE5 (TX).
3. Open a serial terminal at 115200 baud. The node sends a test frame (ID `0x555`) and prints received frames.

Both nodes run at **500 kbit/s**.

## Results

**Hardware:** The controller was demonstrated on the Nexys A7 with a Tiva C node over a physical CAN bus.

**Simulation:** The project report records seven QuestaSim test cases, all passed, at about 2.08 Mbit/s in simulation.

| Test | Result |
|---|---|
| Data frame in loopback | Passed |
| Bit timing (480 ns bit period) | Passed |
| Four consecutive frames | Passed |
| Frames with two different IDs | Passed |
| TEC/REC stay at 0 after successful frames | Passed |
| External bus transmission with no receiver (ACK error raises TEC) | Passed |
| Six consecutive frames | Passed |

The testbenches in `TBs/` test additional behaviour beyond these seven cases.

## Limitations

1. Standard frames only. Extended (29-bit) identifiers are not supported.
2. The physical layer is not part of the design, so external transceivers are needed.
3. This is a prototype without radiation hardening, so it is not flight ready.

## Team

| Member | Contribution |
|---|---|
| Farwa Ali | Design and verification of `bit_error_detection`, `error_frame_generator` and `error_state_manager` |
| M. Moosa Ali | Design and verification of `can_tx`, `can_rx` and `bit_timing` |
| M. Anas Arif | Design and verification of `arbitration`, `crc_calc`, `bit_stuffing` and `bit_destuffing` |
| All members | FPGA hardware implementation |
