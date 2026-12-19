## Interface

This Tiny Tapeout wrapper accepts 35-bit serial register writes and drives a signed 16-bit audio sample on the output pins.

### Serial write

Hold `ui_in[2]` low. Clock 35 bits MSB-first on `ui_in[1]`: a 3-bit register address followed by 32-bit write data. `ui_in[0]` is the serial data input. Raise `ui_in[2]` to commit.

### Output

- `uo_out[7:0]`: sample bits 7:0
- `uio_out[7:0]`: sample bits 15:8
- `uio_oe[7:0]`: all set to output

### Register map

| Address | Register |
|---|---|
| 0 | Control and switch overrides |
| 1 | Master volume |
| 2, 4, 6 | Voice 0, 1, 2 frequency |
| 3, 5, 7 | Voice 0, 1, 2 configuration |

Each voice configuration stores waveform in bits 3:0, duty in 11:4, volume in 19:12, and mute in bit 20.

A clock, reset, and external DAC or digital audio receiver are required.
