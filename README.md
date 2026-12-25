# Mac tools

Two small apps that live in the Mac menu bar.

| App | What it does |
| --- | --- |
| [Tidy](Tidy) | Clears loose files off your Desktop and out of Downloads |
| [Scrubber](Scrubber) | Records the screen, then lets you step through the recording frame by frame |

## Install

You need macOS 14 or later and Apple's command line tools (`xcode-select --install`).

```bash
git clone https://github.com/Nothing-Technology/mac-tools.git
cd mac-tools
./Tidy/build.sh
./Scrubber/build.sh
```

Then drag `Tidy/Tidy.app` and `Scrubber/Scrubber.app` into Applications and open them.

## Tidy

Click the icon and choose **Move … Files to Trash…**. Tidy asks before it moves anything.

- Only loose files are moved. Folders, apps, hidden files, aliases made with `ln -s` and unfinished downloads stay where they are.
- Files go to the Trash, not straight to deletion. **Undo Last Cleanup** puts the last batch back, until you quit Tidy.
- You can turn Desktop or Downloads off.
- **Clean Automatically** is off by default. It can run every hour or every day without asking, and skips files that arrived in the last hour.

## Scrubber

Click the icon to record the screen your pointer is on. The dot turns red. Click again to stop, and the recording opens under the icon.

| To do this | Use |
| --- | --- |
| Move through the recording | Drag the timeline, or swipe on it |
| Step one frame | ← and → |
| Step ten frames | Shift with ← or → |
| Jump to the start or end | Home and End |
| Play or pause | Space |

**Copy Frame** copies the current frame as a picture. Right-click the icon for the last recording, Finder and login options.

Recordings have no sound. They are saved in `Movies/Scrubber`.

macOS asks for Screen Recording permission the first time. If you have an Apple Development certificate, `build.sh` signs with it so the permission survives rebuilds. Without one, macOS may ask again after each build.
