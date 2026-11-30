# Board bring-up, Fall week 10: the Nucleo runs ST's people-detection firmware, the InnoMaker camera does not stream

Date: 2026-11-29 (Sunday before the week 10 demo). Author: Devin.
Code: `firmware/stm32/board-bringup/` on the team repo (patch against ST's package, serial listener, console logs).
Earlier write-ups: [weeks 4-5](2026-11-02-ai-weeks-4-5.md), [weeks 6-7](2026-11-15-ai-weeks-6-7.md), [weeks 8-9](2026-11-23-ai-weeks-8-9.md).

## Summary

- **Works.** The NUCLEO-N657X0-Q boots ST's prebuilt people-detection firmware from its external
  flash, prints to a serial console, enumerates on a PC as a USB webcam ("STM32 uvc", 320x240 YUYV
  at 30 fps), and the same firmware builds from source on a Windows PC with the compiler that ships
  inside STM32CubeIDE. No ST Edge AI Core install is needed for this path: ST's package carries the
  compiled network and its weights.
- **Does not work.** The InnoMaker CAM-IMX335-5MP camera never sends video. The sensor is detected,
  accepts the full configuration over I2C and reads it back correctly, but its MIPI transmitter
  never starts: zero frames, zero start-of-frame events, both data lanes idle in every sample, no
  high-speed clock. Everything the firmware can control has been checked; what remains is electrical
  and needs a multimeter (section "What to measure").
- **Why it matters beyond the demo.** The module is a Raspberry Pi module on a connector designed for
  ST's own camera. The two differences found here (the "power enable" line driven at 1.8 V instead
  of 3.3 V, and no way to power-cycle the module from software) go straight into the V1 schematic
  review.

## What was done, in order

1. **Toolchain on Windows, without Edge AI Core.** STM32CubeProgrammer 2.22 flashes and talks to the
   board; STM32CubeIDE 2.1.1 is only used for the `arm-none-eabi-gcc` 14.3.1 and `make` it bundles;
   ST's `x-cube-n6-ai-people-detection-tracking` v2.2.1 builds from its own Makefile with
   `BOARD=NUCLEO-N657X0-Q`. Exact commands: `firmware/stm32/board-bringup/README.md`.
2. **Boot modes.** BOOT1 on pins 2-3 is development mode (debug port open, nothing boots);
   BOOT1 on pins 1-2 boots from flash and closes the debug port, after which only a connect under
   reset works. The jumper was moved a dozen times today; V1 needs it as a real jumper.
3. **Flash.** ST's prebuilt Nucleo image (FSBL at 0x70000000, signed app at 0x70100000, network
   weights at 0x70380000) was written and verified with the Nucleo external-flash loader. On its first
   boot the app burns two one-time OTP fuses (high-speed low-voltage mode for the 1.8 V IO domains
   VDDIO2 and VDDIO3). That is irreversible and expected; it was approved before it ran.
4. **Console and USB.** USART1 reaches the ST-LINK's virtual COM port (COM3, 115200). With the second
   USB cable on CN8 the board appears as the webcam "STM32 uvc"; OpenCV and ffmpeg both open it and
   both time out waiting for a frame.
5. **A faster loop.** In development mode a build runs straight from RAM: reset the chip so the boot
   ROM sits in its wait loop, then halt, write the ELF, and "go" at the vector table. One rebuild and
   run takes about a minute, no flashing, no jumper moves.
6. **Instrumentation** (the patch in `board-bringup/`, debug only): per-second counters for pipe
   vsyncs, frames, pipe errors, CSI start-of-frame events and lane errors; the CSI receiver's two
   status words; a dump of 30 sensor registers after the start; the raw value of the register ST's
   probe treats as the chip ID; the sensor's reset-state registers before any write; and, in the last
   build, the sensor toggled between standby and streaming every 8 s so a meter can see load changes.

## Findings on the camera

**ST's "chip ID" is not an ID.** ST's driver (copied from the Linux one) reads register 0x3912 and
expects 0x00. On a genuine cold start that register reads 0x00 and the probe passes. Once the sensor
has been told to stream it reads 0x33 and keeps that value through every later restart, so the stock
firmware asserts in `CAM_Init` on any warm restart. That is the "first boot asserts, second boot
passes" behaviour seen earlier today, in reverse: it passes only after a power cycle.

**The connector's control lines do not power the module.** Holding both pin 17 (the Pi "power
enable", ST's NRST_CAM) and pin 18 (ST's module enable) low for a full second left every sensor
register intact. Only unplugging the board reset the sensor. ST's 1 ms pulse on pin 17 therefore
never resets this module, and a Pi-style power sequence patch (50 ms off, 200 ms on) changes nothing.

**The sensor is a healthy IMX335 and takes the configuration.** After the power cycle the reset-state
registers match the IMX335 datasheet defaults exactly (standby set, master-mode stopped, 4-lane mode,
VMAX 0x1194, HMAX 0x0226, the default PLL words). After ST's init every written register reads back
with the written value, including 2-lane mode, the 24 MHz PLL settings and standby cleared.

**The transmitter never starts.** Over several minutes of samples the CSI receiver (configured for
2 lanes, virtual channel 0 running) reports: no frames, no start-of-frame packets, no CRC, ECC, sync
or lane control errors, both data lanes in the LP-11 stop state at every sample, and the clock lane
either in LP-00 or flickering between low-power states, never high-speed. Putting the sensor in
standby moves the clock lane to LP-11; commanding streaming moves it out again but not into
high-speed. At the configured 1188 Mbit/s per lane a streaming sensor would hold the data lanes in
high-speed about two thirds of the time, so this is not a receiver that missed the start: nothing is
being transmitted.

**What the module expects.** InnoMaker ships no driver; the module runs on the stock Raspberry Pi
`imx335` overlay: a 24 MHz on-board clock, 2 lanes, link frequencies 594 or 445.5 MHz, and a power
sequence of "enable on CAM_IO0, wait 200 ms, talk I2C". The Linux driver's start is the same register
table and the same STANDBY=0 write ST uses. An ST forum thread reports the identical symptom with an
Arducam IMX335 module on the STM32N6570-DK (I2C fine, no frame events); it is unanswered.

**What the Nucleo gives it instead.** Pin 17 is PO5, in the VDDIO2 domain, which this board runs at
1.8 V (that is why ST's firmware burns the HSLV fuse for it). A Pi drives the same line at 3.3 V. The
MCU's own rail stays at 3.28 V throughout, so any supply problem is local to the camera connector
(pin 22, VDD_CAM, the connector's only supply).

## What to measure (needs a multimeter, board running)

| Where | Expect | If not |
|---|---|---|
| Module connector pin 15 (3V3 in), both halves of the 8 s cycle | about 3.3 V, steady | sags with the cycle: the camera supply path cannot carry the load |
| Module connector pin 11 (power enable) | about 1.8 V | confirms the level the module is getting |
| Capacitors near the module's regulators | 3.3, 2.9, 1.8 and 1.2 V present | no 2.9 V: the analog regulator is not enabled by a 1.8 V "high"; fix is a 3.3 V enable (one jumper on the module) |
| All rails present and steady | | remaining suspect is the on-board oscillator; needs a scope |

## What this means for V1

Nader's schematic (`hardware/Sheet1.SchDoc`, Nov 18, one of three sheets) already uses the module's
native 15-pin Pi pinout with the right lane order and polarity, which removes the adapter cable.
Review items that follow from today:

- The flash is a 1.8 V part, so the IO domain of its XSPI port must be 1.8 V; the sheet has all
  three domains on 3.3 V.
- The camera enable must then come from a port that stays at 3.3 V, never from the 1.8 V domain.
- Pin 12 is the Pi's CAM_IO1 (LED) line, not a clock input; the module has its own oscillator.
- BOOT0 and BOOT1 straps on a jumper, SWD header, reset, 48 MHz crystal for USB, VBUS protection,
  CSI_REXT resistor and the CSI lane nets are still to be added.
- The 3.3 V buck (1 A) carries the camera at about 0.3 A plus the ESP32's 0.5 A radio peaks; tight.

## For the demo

Show the laptop pipeline end to end (`python ai/scripts/demo_server.py`), the board booting and
enumerating as a webcam, and this diagnosis as the hardware status: what works, what is blocked, the
fix path, and who owns it. The board can run the detector on a built-in test image over serial if a
"NPU running" item is wanted; that is a two-hour firmware change and was not done today.
