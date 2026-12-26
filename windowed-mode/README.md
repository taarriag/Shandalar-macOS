# Windowed mode and scanlines

An add-on for Shandalar.app 1.1.5. Each launch asks how to play and remembers the answer:

- **Full screen**, the default, or **Windowed**. Full screen without scanlines starts
  exactly what the original app starts.
- **Resolution**: 640x480, 800x600 or 1024x768, all supported by the game itself.
- **Multiplier**: 1x to 4x, remembered for each resolution. A size too big for the screen
  opens at the biggest multiplier that fits.
- **Scanlines**: Light, Smooth CRT, Period accurate (15-inch PC monitor), Medium or
  Strong. In a window at 2x or more there is one line per row of the game's picture.
  Smooth CRT also blends the pixels together; it is meant for 2x and full screen.

A window also raises the emulated processor speed by 30% (130000 cycles instead of
100000), which an Apple M3 keeps up with. A slower Mac may stutter.

**Fast mode** (a checkbox for windows) lets DOSBox-X run as many cycles as the Mac can
(`cycles=max`). On an M3 it settles around 170000
cycles, about 30% above the window default, but starts Windows a little slower, uses
nearly a whole processor core, and may make sound or effects less steady. Skipping
unchanged frames is left out: with it the game stayed on the loading picture.

In a window the game's pointer follows the Mac pointer; the mouse is never trapped.

## Install

Quit Shandalar, back up `~/Library/Application Support/Shandalar Basic`, then:

    windowed-mode/install.sh /path/to/Shandalar.app
    windowed-mode/install.sh --undo /path/to/Shandalar.app

It needs Apple's command line tools (`xcode-select --install`). This folder has only
source code; get the app itself from the original project's releases.

## How it works

| File | What it does |
|---|---|
| `ShandalarWindowed.cc` | DOSBox-X's Metal output never tells its mouse code where the picture is, so windowed clicks were dropped. This drives the Windows 98 pointer directly and keeps the window at a whole multiple. |
| `ShandalarScanlines.mm` | Replaces the shader DOSBox-X draws the picture with. |
| `set-game-size.pl` | Sets the game's resolution by changing four numbers in the wrapper's helper programs inside the disk image. |
| `display-choice.js` | The launch window. |
| `display-choice.sh` | Shows the launch window, and checks and saves the choices. |
| `launch-runtime.patch` | Makes the app's launch script ask for the choices and act on them. |
| `install.sh` | Builds and installs all this, or undoes it. |

## Tested

On one Apple Silicon Mac, with app 1.1.5: a new game, the map and a duel at 800x600, 2x.
Not tested: Intel Macs, 640x480 in play, and long sessions with scanlines. The period
accurate style assumes a 0.36 mm beam, which is an estimate.
