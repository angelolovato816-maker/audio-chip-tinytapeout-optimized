# OVR Audio Chip — Tiny Tapeout SKY130 (optimized)

Three-voice programmable audio synthesizer for Tiny Tapeout SKY130.

- Top module: `tt_um_audio_chip`
- Three independent voices; sine, triangle, saw, square, pulse, noise, organ-like, and chip-style waveforms
- Serial register interface: 35 bits per write
- Signed 16-bit sample on `uo_out[7:0]` and `uio_out[7:0]`
- 64-point quarter-wave sine table, no interpolation, and compact linear volume control
- One sine lookup per voice; organ-like tone uses inexpensive waveform blending
- SKY130A build workflow

See [docs/info.md](docs/info.md) for pin and register details.
