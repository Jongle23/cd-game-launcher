# CD Game Launcher

A small Windows launcher for older PC games that need their CD in the drive.

Pick a game and it will:

1. Mount the disc image, using Windows' own disc support.
2. Put it on the drive letter the game expects.
3. Start the game.
4. Eject the disc when you close the game.

It can also make a desktop shortcut for each game that does all of that in one double-click.

## Why the drive letter matters

Many older games remember the CD drive they were installed from and only look there. If the disc is mounted as `D:` but the game was installed from `E:`, you get "Please insert the CD" even though the disc is there. The launcher adds a temporary `E:` that points to the mounted disc. When you add a game, it tries to find the original letter in the registry for you.

## Install

Needs Windows 10 or 11. There is nothing else to install, and it doesn't need admin rights.

1. Download this repo (**Code > Download ZIP**) and extract it.
2. Double-click `Install.cmd`. It copies the launcher to `%LOCALAPPDATA%\CD Game Launcher` and adds a desktop shortcut.

Run `Install.cmd` again to update. Your list of games is kept.

To uninstall, delete that folder and the desktop shortcuts.

## Add a game

1. Install the game first, as you normally would from its disc.
2. Open CD Game Launcher and choose **Add game**, or drop a disc image on the window.
3. Pick the disc image and the game's `.exe`.
4. Check the CD drive letter. If it wasn't found, start with **Any**.
5. Choose **Desktop shortcut** if you want one.

## What it can't do

- **Only `.iso` and `.img` images work**, because those are what Windows can mount. Convert `.bin`/`.cue`, `.mdf` and `.nrg` images to `.iso` first.
- **It doesn't get around copy protection.** Discs protected with systems such as SafeDisc or SecuROM usually won't work from an image.
- **Games that run as administrator can't see the temporary drive letter.** Set the letter to match the one Windows gives the disc, or don't run the game as administrator.
- **CD music tracks aren't included** in `.iso` images, so games that play music from the disc will be silent.
- The disc is ejected once nothing in the game's folder is running, so give each game its own folder.

No games or disc images are included. Use images of discs you own.

## Files

| File | What it is |
| --- | --- |
| `CD Game Launcher.ps1` | The launcher |
| `Install.cmd`, `install.ps1` | Copies it into place and makes the shortcut |
| `games.json` | Your games. Created beside the installed launcher, and never part of this repo |

## License

[MIT](LICENSE)

Built by [Jongle](https://jongle.me)
