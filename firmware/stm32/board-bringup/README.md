# NUCLEO-N657X0-Q bring-up from a Windows PC

What it takes to get ST's people-detection firmware onto the board, talk to it, rebuild it and run
a build without flashing. Everything here was done on 2026-11-29; findings are in
[Docs/software/2026-11-29-board-bring-up.md](../../../Docs/software/2026-11-29-board-bring-up.md).

## Tools

- STM32CubeProgrammer 2.22 (`STM32_Programmer_CLI.exe` and `STM32_SigningTool_CLI.exe` in its `bin`,
  the Nucleo flash loader `ExternalLoader\MX25UM51245G_STM32N6570-NUCLEO.stldr`).
- STM32CubeIDE 2.1.1, only for the compiler and make it bundles (paths below). No CubeMX project is
  needed and ST Edge AI Core is **not** needed: ST's package already contains the compiled network.
- Git with `core.longpaths true` (ST's tree has paths Windows rejects otherwise) and
  `core.autocrlf false` (keeps the hex files byte-exact).

```powershell
git clone --depth 1 --branch v2.2.1 https://github.com/STMicroelectronics/x-cube-n6-ai-people-detection-tracking C:\Users\<you>\UCI\st-packages\x-cube-n6-ai-people-detection-tracking
```

If the checkout fails on path length: `git config core.longpaths true; git config core.autocrlf false; git reset --hard HEAD` inside the clone.

## Jumpers

Two 3-pin jumpers right of the chip. BOOT0 stays on pins 1-2 (left). BOOT1 selects the mode:

| BOOT1 | Mode | Debug port | Use |
|---|---|---|---|
| pins 2-3 (right) | development | open, chip waits in the boot ROM | flashing, running from RAM |
| pins 1-2 (left) | boot from flash | closed after boot; connect with `mode=UR` only | running the flashed image |

## Flash ST's prebuilt image (first time)

Development mode. The hex holds the FSBL (0x70000000), the signed app (0x70100000) and the
network weights (0x70380000).

```powershell
$P = "C:\Program Files (x86)\STMicroelectronics\STM32Cube\STM32CubeProgrammer\bin"
$EL = "$P\ExternalLoader\MX25UM51245G_STM32N6570-NUCLEO.stldr"
& "$P\STM32_Programmer_CLI.exe" -c port=SWD mode=HOTPLUG -el $EL -hardRst -w Binary\NUCLEO-N657X0-Q\USB-UVC-Display\x-cube-n6-ai-people-detection-tracking-nucleo-uvc.hex -v
```

Move BOOT1 to pins 1-2 and press reset. **The first boot burns two one-time OTP fuses** (HSLV for
VDDIO2 and VDDIO3, needed for the 1.8 V external flash). This is expected and cannot be undone; it is
done on both team boards' first boot of this image.

## Console

USART1 (PE5/PE6) comes out on the ST-LINK's virtual COM port, 115200 8N1. Open the listener before
the reset you want to see; the ST-LINK buffers old output between sessions, so `com_listen.ps1`
discards the buffer first:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File com_listen.ps1 -Port COM3 -Seconds 30 -Out capture.txt
```

With the second USB cable on CN8 the running app appears as the webcam "STM32 uvc".

## Build from source

```powershell
$IDE = "C:\ST\STM32CubeIDE_2.1.1\STM32CubeIDE\plugins"
$env:Path = "$IDE\com.st.stm32cube.ide.mcu.externaltools.gnu-tools-for-stm32.14.3.rel1.win32_1.0.100.202602081740\tools\bin;" +
            "$IDE\com.st.stm32cube.ide.mcu.externaltools.make.win32_2.2.100.202601091506\tools\bin;" + $env:Path
cd <package root>
make BOARD=NUCLEO-N657X0-Q -j8        # -> build\Project.elf, build\Project.bin
```

An interrupted make leaves truncated `.o` files that fail at link with "file format not recognized";
find them with `arm-none-eabi-objdump -f` and delete them.

## Run a build from RAM (development mode, no flashing)

The app is linked for AXISRAM (vectors at 0x34000400). Two separate invocations, in this order:

```powershell
& "$P\STM32_Programmer_CLI.exe" -c port=SWD mode=UR                       # reset: boot ROM waits
& "$P\STM32_Programmer_CLI.exe" -c port=SWD mode=HOTPLUG -halt -w build\Project.elf -g 0x34000400
```

The "go" only takes effect from the boot ROM's wait loop. Issued while a previous build is running it
reports success and nothing changes; combined with `mode=UR` in one invocation the reset is released
afterwards and the ROM just waits again. The network weights are read from flash, so the prebuilt
image must have been flashed once.

## Flash a rebuilt app

The FSBL and weights stay; only the app slot is rewritten, signed with ST's header:

```powershell
& "$P\STM32_SigningTool_CLI.exe" -bin build\Project.bin -nk -t ssbl -hv 2.3 --align -o build\Project_sign.bin
& "$P\STM32_Programmer_CLI.exe" -c port=SWD mode=HOTPLUG -el $EL -hardRst -w build\Project_sign.bin 0x70100000
```

## The debug patch

`st-pdt-herd-debug.patch` applies to ST's v2.2.1 tree with `git apply`. It is diagnosis code, not
something to ship: per-second stream counters and CSI lane state on the console, sensor register
dumps, the raw probe ID, a 1 s hold on both camera control lines at power-up, the probe continuing
past ST's chip-ID check, and the sensor toggled between standby and streaming every 8 s.

`logs/` holds the console captures the write-up quotes: the first counters, the genuine cold start
with the sensor's reset-state registers, and the standby toggle.

## Status

Board, flash, fuses, console, USB webcam enumeration and the build/run loop all work. The InnoMaker
camera is detected and configured but never streams; see the write-up for the evidence and the
measurements that decide the fix.
