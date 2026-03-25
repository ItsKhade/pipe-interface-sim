# PCIe PIPE Interface Simulation

A SystemVerilog simulation of the **PCIe PIPE (PHY Interface for PCI Express)** — the standardised interface between the PCIe MAC (Media Access Controller) layer and the PHY (Physical layer). This is the exact interface referenced in AMD's PCIe BFM verification role.

---

## What is PIPE?

PIPE defines the signals and handshake protocol that sits between a PCIe controller's digital logic (MAC) and the analog/high-speed serialiser (PHY). Any PCIe BFM verification environment drives and monitors these signals.

```
 ┌──────────────┐      PIPE interface       ┌─────────────────┐
 │  PCIe MAC    │ ──── PowerDown ─────────► │                 │
 │  (Digital)   │ ──── TxDetectRx ────────► │   PCIe PHY      │
 │              │ ──── TxElecIdle ────────► │   (Analog /     │
 │              │ ──── Rate ──────────────► │   SerDes)       │
 │              │ ──── TxData[15:0] ──────► │                 │
 │              │ ◄─── PhyStatus ──────────│                 │
 │              │ ◄─── RxStatus[2:0] ──────│                 │
 │              │ ◄─── RxValid ────────────│                 │
 │              │ ◄─── RxElecIdle ─────────│                 │
 │              │ ◄─── RxData[15:0] ───────│                 │
 └──────────────┘                          └─────────────────┘
```

---

## Signal Reference (PIPE Spec §5)

| Signal | Direction | Width | Description |
|---|---|---|---|
| `PowerDown` | MAC→PHY | 2 | Power state: P0=00, P0s=01, P1=10, P2=11 |
| `TxDetectRx` | MAC→PHY | 1 | Trigger receiver detection |
| `TxElecIdle` | MAC→PHY | 1 | Force transmitter to electrical idle |
| `Rate` | MAC→PHY | 1 | Link speed: 0=Gen1(2.5G), 1=Gen2(5G) |
| `TxData` | MAC→PHY | 16 | Parallel transmit data |
| `PhyStatus` | PHY→MAC | 1 | State change complete (1-cycle pulse) |
| `RxStatus` | PHY→MAC | 3 | Receiver status code (see table) |
| `RxValid` | PHY→MAC | 1 | Received data is valid |
| `RxElecIdle` | PHY→MAC | 1 | Receiver sees electrical idle |
| `RxData` | PHY→MAC | 16 | Parallel received data |

### RxStatus Codes

| Code | Meaning |
|------|---------|
| 3'b000 | Normal operation |
| 3'b001 | Skip ordered set added |
| 3'b010 | Skip ordered set removed |
| 3'b011 | Receiver detected / locked |
| 3'b100 | Disparity error |
| 3'b101 | Symbol error |
| 3'b110 | Electrical idle exit |

---

## PHY State Machine

```
    RESET
      │  (4 cycles, PhyStatus pulse)
      ▼
    DETECT  ◄──────────────────────────────┐
      │  (TxDetectRx asserted,              │
      │   PhyStatus + RxStatus=RCVR_LOCK)  │
      ▼                                    │
    POLLING                                │
      │  (TS1/TS2 ordered sets, 8 cycles)  │
      │  PhyStatus pulse on L0 entry        │
      ▼                                    │
      L0  (Operational)                    │
      │  ◄── Data flows, loopback active   │
      ├──── PowerDown=P1 ──► P1 ───────────┤
      └──── PowerDown=P2 ──► P2 ───────────┘
                             (PhyStatus on entry/exit)
```

---

## Test Plan

| Test | What it checks | Expected result |
|------|----------------|-----------------|
| 1. Reset & Init | PHY pulses PhyStatus after reset | `PhyStatus=1`, `RxElecIdle=1` |
| 2. Receiver Detection | `TxDetectRx` → PHY detects termination | `RxStatus=3'b011` (RCVR_LOCK) |
| 3. Link Training | PHY sends TS1 ordered sets in POLLING | `RxData[7:0]=0xBC` (COM char), `RxDataK=1` |
| 4. L0 Loopback | Data sent through PHY echoes back | `RxData == TxData` |
| 5. ElecIdle | `TxElecIdle` suppresses data | `RxData=0` |
| 6. P1 Transition | PowerDown P1 entry/exit handshake | `PhyStatus` pulses, `RxElecIdle` transitions |
| 7. P2 Transition | PowerDown P2 entry/exit handshake | `PhyStatus` pulses, longer recovery time |

---

## File Structure

```
pipe-interface-sim/
├── rtl/
│   └── pipe_phy_model.v    PHY model DUT with link training FSM
├── tb/
│   └── tb_pipe.sv          Testbench: 7 directed tests, self-checking
├── README.md
└── .gitignore
```

---

## How to Run

### EDA Playground (free, no install)

1. Go to [edaplayground.com](https://edaplayground.com) → New
2. Language: **SystemVerilog/Verilog**
3. Simulator: **Aldec Riviera-PRO** (UVM not needed)
4. **Design box** → paste `rtl/pipe_phy_model.v`
5. **Testbench box** → paste `tb/tb_pipe.sv`
6. Click **Run ▶**

### Expected Output

```
========================================
  PCIe PIPE Interface Testbench
  Spec: PCI Express Base Spec Rev 3.0
        PIPE Specification Rev 4.4
========================================

[TEST 1] Reset and PHY initialization
  Reset deasserted at 8000
  PhyStatus pulse detected
[PASS] RxElecIdle after reset               got=1
[PASS] RxValid after reset                  got=0

[TEST 2] Receiver detection (DETECT state)
  MAC asserts TxDetectRx
  PhyStatus pulse detected
[PASS] RxStatus = RCVR_LOCK (0x3)           got=0x3

[TEST 3] Link training - POLLING state
  PHY sending TS1 ordered sets (COM+PAD)
[PASS] RxElecIdle low during POLLING        got=0
[PASS] RxValid high during POLLING          got=1
[PASS] RxData[7:0] = COM (0xBC)             got=0xbc
[PASS] RxDatak[0] = 1 (K-symbol)           got=1
  Waiting for POLLING → L0 transition...
  PhyStatus pulse detected
...

========================================
  RESULTS
  Total checks : 16
  PASSED       : 16
  FAILED       : 0
  *** ALL CHECKS PASSED ***
========================================
```

---

## Skills Demonstrated

- PCIe PIPE interface signal knowledge (MAC↔PHY boundary)
- PHY link training state machine implementation (Reset→Detect→Polling→L0)
- Power state management (P0/P1/P2 transitions per PIPE spec)
- Directed testbench with self-checking assertions
- RxStatus code handling and PhyStatus handshake protocol
- Ordered set detection (COM character, K-symbols)

---

## References

- PCI Express Base Specification 3.0 — PCI-SIG
- PIPE Specification Rev 4.4 — Intel/PCI-SIG
- PCIe PIPE §5 — Signal Definitions
- PCIe PIPE §6 — State Machine and Timing Requirements
