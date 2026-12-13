<p align="center"><img src="docs/icon.png" width="128" alt="Mac Belt icon"></p>

# Mac Belt

**Small Mac tools in one menu bar icon. Free and open source. No paid tier, no tracking, no account.**

🌐 [animesh0764.github.io/mac-belt](https://animesh0764.github.io/mac-belt/)

Mac Belt is a utility belt for your Mac: a set of small "gadgets" you switch on or off from one menu bar icon. A gadget that's off uses no CPU and asks for no permissions.

```bash
git clone https://github.com/Animesh0764/mac-belt.git && cd mac-belt && make install
```

Needs macOS 14+ and Xcode or the Command Line Tools (`xcode-select --install`).

---

## Gadgets

| Gadget | In one line |
|---|---|
| ☕ [Awake](#-awake) | Keep your Mac from sleeping, for as long as you want. |
| 📋 [Clipboard](#-clipboard) | Clipboard history that wipes passwords and OTPs by itself. |
| 🎙 [Mic Mute](#-mic-mute) | One shortcut mutes your mic in every app. |
| 📥 [Drop Shelf](#-drop-shelf) | Shake while dragging files to park them on a shelf. |
| 🔤 [Text Grab](#-text-grab) | Copy text from anything on screen, even images and videos. |
| 🔁 [Convert](#-convert) | Drop a file on a floating button to convert, compress or pull the text out. |
| 🪞 [Mirror](#-mirror) | Check how you look before a call, with one shortcut. |
| 🖐 [Edges](#-edges) | Slide along the trackpad's edges for volume, brightness and seeking; hold a corner to start a gadget. |
| 🎚 [Switches](#-switches) | One-click versions of handy Terminal tweaks, plus a busy-port finder. |

Turn gadgets on or off in **menu ▸ Gadgets…**. Each one's options live in its menu section and in **Settings**.

### ☕ Awake

**What it is:** Stops your Mac from going to sleep while you're downloading, presenting, running a long build, or just reading. When the time's up, your Mac goes back to its normal sleep settings.

**How to use it**
- **Turn On** keeps the Mac awake until you turn it off.
- **Keep Awake For** sets a timer: 15 min, 30 min, 1 h, 2 h, 3 h or 8 h. The running one has a tick.
- **Stay Awake While App Runs** keeps the Mac awake only while an app you pick is open, such as a video call or a game.
- **Options ▸ Keep the screen on too** stops the display dimming as well. Off means the screen may turn off but the Mac keeps working.
- **Options ▸ Only when plugged in** never keeps the Mac awake on battery.
- The menu bar icon shows a ☀️ while Awake is on.

**Permissions:** none.

### 📋 Clipboard

**What it is:** Remembers what you copy so you can paste it again later, and searches it. Unlike other clipboard managers, it spots **OTPs, API keys, passwords and private keys**. It keeps them in memory only, never on disk, and wipes them after 60 seconds from both the history and the clipboard. Copies from password managers (1Password, Bitwarden, Keychain…) are never recorded at all.

**How to use it**
- Press **⌃⌘V** to open the history. Type to search.
- **↑ ↓** to pick, **↩** to paste it into the app you're in, **⌥↩** to just copy it, **⌘1–9** for the first nine.
- **⌘P** pins an item so it's never cleaned up, and **⌘⌫** deletes one.
- **Pause Saving History** stops recording for a while, for example during a screen share.
- **Ignored Apps**: tick an app and nothing you copy in it is saved.
- History keeps 300 items for 30 days by default. Change both in Settings, along with whether images are saved.

**Permissions:** *Paste from Other Apps* (macOS 15.4+; see [setup](#clipboard-one-time-setup)). *Accessibility* only if you want ↩ to paste directly into the app you're in.

### 🎙 Mic Mute

**What it is:** Mutes your microphone itself, not just one app, so it works in Zoom, Meet, Teams, Discord, Slack and the browser at once. A red **Muted** sign stays on screen so you never talk into a muted mic or forget you're live.

**How to use it**
- Press **⌃⌥M** anywhere to mute or unmute, or use the menu.
- Click the red sign to unmute. The menu bar icon becomes a crossed-out mic while muted.
- Switch mics, for example when AirPods connect, and you stay muted.
- **Options** moves the sign to the top or bottom of the screen, or hides it.
- Turning the gadget off or quitting Mac Belt always unmutes, so the mic is never left muted with no sign.

**Permissions:** none.

### 📥 Drop Shelf

**What it is:** A floating shelf for files that are in the middle of a move. Drag files from one place, park them on the shelf, go find where they belong, and drag them off again. No more juggling two Finder windows.

**How to use it**
- Start dragging files and **shake the cursor left-right** a few times. The shelf pops up next to the cursor. Drop the files on it.
- Or press **⌃⌥S** to show or hide the shelf.
- Drag files off one at a time, or use **Drag all** to take them all at once.
- The shelf holds references, not copies. Dragging out to another folder moves the file, like in Finder (hold ⌥ to copy). **✕** empties the shelf and never touches your files.

**Permissions:** none.

### 🔤 Text Grab

**What it is:** Copies the text out of anything you can see: screenshots, images, videos, PDFs that won't let you select text, error dialogs, someone's shared screen. Draw a box and the text is on your clipboard. It reads QR codes and barcodes too. All of it happens on your Mac using Apple's built-in text recognition, and nothing is uploaded.

**How to use it**
- Press **⌃⌥T** (or **Grab Text…** in the menu). The screen freezes, so text in a playing video stays put. Drag a box over the text.
- **Esc** cancels.
- A note confirms what was copied, for example "Copied 42 words" or "Copied link from QR code".
- **Options ▸ Keep line breaks**: on keeps lines as they look. Off joins each paragraph into one line, which is handy for PDFs and slides.
- **Options ▸ Read QR codes and barcodes** can be turned off.

**Permissions:** *Screen Recording*, so Mac Belt can see what's inside the box. The frozen screenshot stays in memory and is never saved.

### 🔁 Convert

**What it is:** A small floating **Convert** button. Drop files on it and the options for those files fan out around it. Results are saved next to the originals, which are never changed. Everything happens on your Mac: nothing is uploaded.

**How to use it**
- **Drop files on the button**, or click it to choose files. Then click an option.
- **Images** (JPG, PNG, HEIC, TIFF, GIF, AVIF, WebP, BMP): convert to **JPG, PNG, HEIC, TIFF, GIF or AVIF**; **PDF** puts all of them into one PDF; **Compress** makes them smaller (at most 2560 px on the long side, 60% quality).
- **PDFs**: **Text** saves the text as a `.txt` file. Scanned pages are read too, using Apple's on-device text recognition.
- **Videos** (MOV, MP4, M4V): **MP4** converts it; **Compress** makes it smaller (HEVC, at most 1080p); **Audio** saves just the sound as `.m4a`.
- Drag the button to move it. Click outside the options to cancel.
- New files get a new name (`photo.jpg`, `photo 2.jpg`, `photo (compressed).jpg`), so nothing is ever overwritten. **Show Last Result in Finder** in the menu takes you to them.
- **Show Convert Button** in the menu hides or shows the button. **Convert Files…** works without it.

**Permissions:** none.

### 🪞 Mirror

**What it is:** A small mirror that shows your camera, so you can check your hair, lighting and background before a call without opening a video app. The camera is on only while the mirror is showing.

**How to use it**
- Press **⌃⌥C** (or **Show Mirror** in the menu). The mirror appears in the top-right corner, just under the menu bar.
- Click anywhere else, press **Esc**, or press **⌃⌥C** again to close it. The camera turns off straight away.
- Drag the mirror to move it.
- **Camera** picks which camera to show, if you have more than one (an iPhone through Continuity Camera, an external webcam).
- **Options**: small, medium or large; rounded rectangle or circle; **Mirror the Image** (on by default, so it looks like a real mirror); **Close When I Click Elsewhere** (off keeps it on screen until you close it).

**Permissions:** *Camera*. The video stays in the mirror: nothing is recorded or saved.

### 🖐 Edges

**What it is:** The edges of your trackpad become sliders and its corners become buttons. Put two fingers right at an edge and slide along it.

**How to use it**

| Where | Two fingers… | Does (by default) |
|---|---|---|
| Right edge | slide up / down | Volume |
| Left edge | slide up / down | Screen brightness |
| Top edge | slide right / left | Keyboard backlight |
| Bottom edge | slide right / left | Seek forward / back in a video or song |
| Top-left corner | hold still for a moment | Text Grab |
| Top-right corner | hold | Mirror |
| Bottom-left corner | hold | Clipboard history |
| Bottom-right corner | hold | Play / pause |

- A small slider shows up by that edge of the screen, and the trackpad ticks every 5% (with a firmer bump at 0 and 100).
- Pick what each edge and corner does in the menu (**Edges** and **Corners**) or in **Settings**. Edges can also do mic level, switch tabs, undo/redo, zoom, or nothing. Corners can also open Convert or Drop Shelf, toggle Awake or Mic Mute, mute the sound, lock the screen, or open Mission Control.
- Seeking moves the play position directly in Music, Spotify and QuickTime (5 seconds a step). Elsewhere it presses ← and →, which YouTube and most web players treat as 5 seconds.
- Normal use is left alone: scrolling that starts in the middle of the trackpad, right-clicks (a quick two-finger tap), pinching, the swipe in from the right for Notification Center, and anything with three or more fingers. Edges are also ignored for a moment after you type, so a resting palm can't change the volume.
- **Settings ▸ Feel**: edge width, speed, reversed direction, the on-screen slider and the ticks. **Pause Edges** in the menu turns it all off for a while.
- Brightness works on the Mac's own screen; external monitors aren't supported yet.

**Permissions:** *Accessibility*, so the page under the pointer doesn't scroll while you slide, and to send the keys for seeking, tabs, undo and zoom. Edges reads where your fingers are on the trackpad and notes *that* a key was pressed (never which one). Nothing is recorded. Seeking in Music, Spotify or QuickTime asks once to control that app.

### 🎚 Switches

**What it is:** The macOS settings that normally need a Terminal command, as switches with a tick, plus a list of programs using a port and a few fixes for when something gets stuck. Nothing is permanent: Mac Belt remembers how each setting was before you first changed it, and switching the gadget off puts everything back exactly as it was.

**How to use it**
- **Hide Desktop Icons**: a clean desktop for screen sharing and recordings. Your files stay where they are.
- **Show Hidden Files**: dotfiles and hidden folders show up in every Finder window.
- **Show All File Extensions**: `report.pdf` instead of `report`.
- **Show Full Path in Finder**: the window title shows the whole path, like `/Users/you/Projects/app`.
- **Hold a Key to Repeat It**: holding a key repeats it instead of showing the accent popup. Applies to apps you open afterwards.
- **Ports in Use** lists programs listening on a port, like a dev server on 3000 or a database on 5432. Open or copy `localhost:<port>`, or **Stop** the program (**Force Stop** if it's stuck). macOS's own services aren't listed.
- **Fixes ▸ Restart Finder / Dock / Menu Bar** for when one of them freezes or an icon goes missing. Each one reopens by itself.
- **Fixes ▸ Fix "App Is Damaged"…**: pick an app macOS refuses to open because it was downloaded from the internet, and Mac Belt removes the download quarantine flag. Only for apps you trust. It asks for your password only if the app needs it.
- Finder restarts for a second when a Finder setting changes. That's how macOS applies them.
- **Settings ▸ Put Everything Back** undoes all your changes at once. Quitting Mac Belt keeps your settings as they are.

**Permissions:** none. Your password only for the "App Is Damaged" fix, and only when macOS needs it.

## Install

### From source (recommended)

```bash
git clone https://github.com/Animesh0764/mac-belt.git
cd mac-belt
make install      # builds, copies Mac Belt to ~/Applications, opens it
```

Then look for the 🔧 icon in your menu bar. To start it at login: **Settings ▸ Open Mac Belt at login**.

| Command | Does |
|---|---|
| `make update` | `git pull` + reinstall |
| `make uninstall` | remove the app (keeps settings; `PURGE=1` removes them too) |
| `make test` | run the tests |
| `make run` | build and open without installing |

### Homebrew

```bash
brew tap Animesh0764/tap
brew trust --formula Animesh0764/tap/mac-belt   # Homebrew asks you to trust non-official taps
brew install mac-belt
mac-belt                                        # copies it to ~/Applications and opens it
```

This builds from source on your Mac too. Run `mac-belt` again after each `brew upgrade mac-belt` to refresh the copy in ~/Applications. To remove it: `mac-belt uninstall && brew uninstall mac-belt`.

Homebrew itself officially supports macOS 15 (Sequoia) and newer, and needs up-to-date Command Line Tools to build from source. On macOS 14, use `make install`.

### Why build from source?

Mac Belt is free, so it isn't signed with a paid Apple Developer ID. Apps you build yourself aren't blocked by Gatekeeper, and you can read every line before you run it.

#### About the "Mac Belt Local" certificate

macOS remembers permissions (Accessibility, Screen Recording…) by an app's code signature. A normal home-built app gets a new signature on every build, so macOS would ask again after every update.

`make install` and `mac-belt` therefore create a self-signed certificate called **Mac Belt Local** once and sign your build with it, so permissions survive updates. It needs no sudo and no password prompt. It's kept in its own small keychain in `~/Library/Application Support/MacBelt/signing/`, not your login keychain, and is only meaningful on your Mac. Skip it with `ADHOC=1 make install` (or `MACBELT_ADHOC=1 mac-belt`), or remove it any time:

```bash
make remove-signing-identity
```

### Clipboard: one-time setup

macOS 15.4+ asks before an app reads the clipboard in the background. After the first prompt, set **System Settings ▸ Privacy & Security ▸ Paste from Other Apps ▸ Mac Belt ▸ Allow**, or macOS will ask on every copy.

## Privacy

- Everything runs on your Mac. Mac Belt makes **no network requests**.
- Clipboard history stays in `~/Library/Application Support/MacBelt/clipboard.sqlite` (readable only by you). Detected secrets live in memory only.
- Text Grab reads text on your Mac; its screenshot is never saved to disk.
- Convert works on your Mac only, and never changes or overwrites the original files.
- Mirror turns the camera on only while the mirror is showing, and never records.
- Edges reads finger positions on the trackpad and when a key was last pressed (not which key). Nothing is stored.
- Switches changes a macOS setting only when you click it, and keeps the original value in its settings file so it can put it back.
- No analytics, no crash reporting, no account.
- Settings are plain JSON in `~/Library/Application Support/MacBelt/`. Read them, edit them, delete them.
- Each gadget asks for a permission only when you switch it on, and the gallery shows which permissions each gadget needs.

## ☕ Support

Mac Belt is free and always will be. If it saved you from buying an app, consider buying me a coffee (or chai) instead:

- **Anywhere:** [GitHub Sponsors](https://github.com/sponsors/Animesh0764)
- **India (UPI):** scan the QR in the app (menu ▸ Support Mac Belt) or pay `singh.animesh.1@superyes`

Can't pay? Starring the repo, reporting a bug or telling a friend helps just as much.

## Contributing

Gadgets are small and self-contained, so each one is a good first PR. See [CONTRIBUTING.md](CONTRIBUTING.md) for how to write one.

## License

MIT
