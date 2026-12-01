# Architecture: 8-Tap FIR Filter on the KCU105

## Register map (`fir_axis`, AXI4-Lite)

| Offset | Name | Description |
|---|---|---|
| 0x00 | CTRL | bit 0 enable |
| 0x04 | STATUS | bit 0 output saturated |
| 0x08 | ID | `0x46495208` ("FIR", 8 taps) |
| 0x10-0x2C | COEF0-COEF7 | signed 16-bit coefficients, default `0x1000` (1/8, a moving average) |

## Board LEDs

`led[0]` heartbeat, `led[1]` filter enabled, `led[2]` saturated.

One clock domain (125 MHz). The ILA samples on the same clock.
