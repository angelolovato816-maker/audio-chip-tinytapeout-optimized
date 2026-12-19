import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer

async def clocks(dut, count):
    for _ in range(count):
        await RisingEdge(dut.clk)

async def serial_write(dut, address, data):
    word = ((address & 0x7) << 32) | (data & 0xffffffff)
    dut.ui_in.value = 0b00000100  # chip select inactive
    await clocks(dut, 3)
    dut.ui_in.value = 0
    await clocks(dut, 3)
    for bit in range(34, -1, -1):
        dut.ui_in.value = ((word >> bit) & 1)
        await clocks(dut, 2)
        dut.ui_in.value = (((word >> bit) & 1) | 0b00000010)
        await clocks(dut, 2)
        dut.ui_in.value = ((word >> bit) & 1)
        await clocks(dut, 2)
    dut.ui_in.value = 0b00000100
    await clocks(dut, 5)

@cocotb.test()
async def audio_chip_smoke_test(dut):
    dut.clk.value = 0
    dut.rst_n.value = 0
    dut.ena.value = 1
    dut.ui_in.value = 0b00000100
    dut.uio_in.value = 0

    clock = Clock(dut.clk, 20, unit="ns")
    cocotb.start_soon(clock.start())
    await clocks(dut, 8)
    dut.rst_n.value = 1
    await clocks(dut, 16)

    assert int(dut.uio_oe.value) == 0xff, "All 8 upper sample pins must be outputs"

    # Program voice 0 for a 1 kHz sine at 48 kHz, full volume.
    await serial_write(dut, 2, 89478485)
    cfg = (0 << 20) | (255 << 12) | (128 << 4) | 0
    await serial_write(dut, 3, cfg)

    # Allow the volume ramp and sample-rate generator to produce audio.
    await clocks(dut, 300000)

    values = []
    for _ in range(80):
        await clocks(dut, 1024)
        low = int(dut.uo_out.value)
        high = int(dut.uio_out.value)
        raw = (high << 8) | low
        values.append(raw - 65536 if raw & 0x8000 else raw)

    assert max(values) > 1000, "Audio output never rose above zero"
    assert min(values) < -1000, "Audio output never went below zero"
