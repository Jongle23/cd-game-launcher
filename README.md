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

1. Download the zip from the [latest release](https://github.com/Jongle23/cd-game-launcher/releases/latest).
2. Right-click the zip and choose **Extract All**. It won't work from inside the zip.
3. In the extracted folder, double-click **Install**. If Windows shows a blue warning, choose **More info**, then **Run anyway**.

The launcher opens when it's done. After that, open it from the **CD Game Launcher** shortcut on your desktop. The files in the `app` folder aren't meant to be opened directly.

Install copies the launcher to `%LOCALAPPDATA%\CD Game Launcher`. To update, install the new version the same way. Your list of games is kept.

To uninstall, delete that folder and the desktop shortcuts.

## Add a game

1. Install the game first, as you normally would from its disc.
2. Open CD Game Launcher and choose **Add game**, or drop a disc image on the window.
3. Pick the disc image and the game's `.exe`.
   Leave the disc image empty if the game doesn't need one.
4. Check the CD drive letter. If it wasn't found, start with **Any**.
5. Choose **Desktop shortcut** if you want one.

## Add a game from a zip

Drop a `.zip` on the window, or choose **Add from zip**. It extracts the zip to a folder you pick, works out what's inside, and fills in the details for you to check:

| In the zip | What happens |
| --- | --- |
| A game, with or without a disc image | Suggests the game program and disc |
| An installer | Asks before running it, then looks for the game it installed |
| Only a disc image | Mounts it and offers to run the disc's own installer |

Zips can come from anywhere, so nothing in one is trusted. Files that try to land outside the chosen folder are refused, Windows' "downloaded from the internet" mark is kept on every file (on drives that can store it), and no program is run without asking. It can't tell you whether a program is safe, so only run ones you trust.

Some older games need registry settings that only their installer creates. Copying the game folder isn't enough for those.

## Updates

The launcher asks GitHub for the latest version number at most once a day, and shows a link when there's a newer one. It doesn't download or install anything itself. To turn the daily check off, close the launcher and set `CheckForUpdates` to `false` in `settings.json`, in `%LOCALAPPDATA%\CD Game Launcher`.

## What it can't do

- **Only `.zip` archives can be opened.** Extract `.7z` and `.rar` files yourself, then use **Add game**.
- **Only `.iso` and `.img` images work**, because those are what Windows can mount. Convert `.bin`/`.cue`, `.mdf` and `.nrg` images to `.iso` first.
- **It doesn't get around copy protection.** Discs protected with systems such as SafeDisc or SecuROM usually won't work from an image.
- **Games that run as administrator can't see the temporary drive letter.** Set the letter to match the one Windows gives the disc, or don't run the game as administrator.
- **CD music tracks aren't included** in `.iso` images, so games that play music from the disc will be silent.
- The disc is ejected once nothing in the game's folder is running, so give each game its own folder.

No games or disc images are included. Use images of discs you own.

## Files

| File | What it is |
| --- | --- |
| `Install.cmd` | Starts the install |
| `app\install.ps1` | Copies the launcher into place and makes the shortcut |
| `app\CD Game Launcher.ps1` | The launcher |
| `games.json`, `settings.json` | Your games and settings. Created beside the installed launcher, and never part of this repo |

## License

[MIT](LICENSE)

Built by [Jongle](https://jongle.me)
