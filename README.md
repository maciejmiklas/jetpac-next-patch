# Jetpac for the ZX Spectrum Next

[![Downloads](https://img.shields.io/github/downloads/maciejmiklas/jetpack-next-patch/total)](https://github.com/maciejmiklas/jetpack-next-patch/releases)

A patch that turns your own copy of **Jetpac** (Ultimate Play The Game, 1983) into a native ZX Spectrum Next game,
`Jetpac.nex`. The game plays the same as the original, at the same speed, and it looks better.

<p align="center">
  <img src="docs/loading.gif" alt="Loading screen with Copper effects and a scroller" width="49%">
  <img src="docs/gameplay.gif" alt="Gameplay with hardware sprites and the star field" width="49%">
</p>

> ## 🚀 Like Jetpac? Play Fred in Space!
>
> **[Fred in Space](https://github.com/maciejmiklas/fred-in-space)** is a whole new game for the ZX Spectrum Next,
> inspired by Jetpac. It has new levels, parallax backgrounds, copper effects, weapons and much more.
>
> 👉 **https://github.com/maciejmiklas/fred-in-space**

## What the patch improves

- **Hardware sprites.** Jetman, the aliens, the items, the rocket and the explosions are drawn with Next hardware
  sprites instead of software graphics, so they move without flicker.
- **Original speed.** The game runs at the speed of the 48K original.
- **Bigger explosions.** Aliens and Jetman blow up in a larger, animated explosion.
- **Smooth carrying.** A rocket part or fuel pod moves smoothly with Jetman, pixel by pixel.
- **Jet flame.** Jetman's jetpack fires an animated flame whenever he flies, and he takes off with fire and smoke
  instead of an explosion.
- **Star field.** Three layers of stars scroll behind the game in parallax and twinkle. Press **S** to turn them off
  and on.
- **Loading screen.** The original loading screen stays, with "PRESS ANY KEY" instead of "LOADING", colour
  gradients, a flowing jet exhaust and bouncing raster bars made with the Copper, and a wavy scroller in the border.
- SPACE pauses the game
- Arrow Keys on Next work
- **Cheat.** Type the author's name of Fred in Space on the menu for 20 lives.


## What you need

- A ZX Spectrum Next (or an emulator of it, such as ZEsarUX or CSpect).
- Your own copy of the **tape edition** of Jetpac, as a `.tzx`, `.tap`, `.z80` or `.sna` file. The usual tape
  images and snapshots of the 1983 tape release work.
- `JetpacPatch.nex`: download it from the [releases](https://github.com/maciejmiklas/jetpack-next-patch/releases)
  (https://github.com/maciejmiklas/jetpack-next-patch/releases).

This repository holds no part of the original game. The patch only works with a copy that you provide.

You need a legally obtained copy of Jetpac, for example a tape you own or an image made from it. This project doesn't
provide the game and doesn't tell you where to get it: please don't ask for copies in issues.

Modified versions of the game (trainers, hacks, recoloured editions) and the Sinclair Interface 2 cartridge edition
are not supported. The patch checks the game code of your file and refuses a file it can't patch, so it never writes
a broken game.

## Patching on the Next

1. Copy `JetpacPatch.nex` and your Jetpac file into the same folder on the SD card.
2. On the Next, open that folder in the Browser and run `JetpacPatch.nex`.
3. It lists the files in the folder. Select your Jetpac file with **Q**/**A** or the cursor keys and press
   **ENTER**. The border below the list shows the raster bars and scroller of the game's loading screen.
4. The patch tells you what happened:
   - `Patch successful!`: it wrote `Jetpac.nex` into the same folder.
   - `Cannot patch this file`: the file isn't a supported Jetpac. Select another one.
5. Restart the Next and run `Jetpac.nex`. Enjoy the game!


## Patching on a PC

You can also patch on a PC with Python 3:

```
python3 tools/patch.py "Jetpac.tzx"            # writes Jetpac.nex
python3 tools/patch.py "Jetpac.z80" Out.nex    # or give the output name
```

It writes the same `Jetpac.nex` as the Next version, byte for byte.

## Credits

- Jetpac © 1983 Ultimate Play The Game, now Rare Ltd (Microsoft). This is an unofficial fan project, not affiliated
  with or endorsed by them.
- Based on [Michael R. Cook's Jetpac disassembly](https://github.com/mrcook/jetpac-disassembly).
- Next port and patch: Claude and Maciej Miklas.
