# zpl-viewer
A desktop ZPL (Zebra Programming Language) viewer and printer emulator for Windows.

ZPL-Viewer emulates a JetDirect printer port (raw TCP, port 9100) on your desktop and renders incoming print jobs directly on screen. Point any Zebra printer driver or label software at it and see the label instead of printing it.

Rendering is done by the [labelary.com](https://labelary.com) REST API, which is currently free for fair use.

![ZPL-Viewer screenshot](zpl_viewer.png)

> **Privacy note:** every label you view is sent to `api.labelary.com` over HTTPS for rendering. Don't use ZPL-Viewer for labels whose content must not leave your network.

## Features
- Receives raw print jobs on a configurable TCP port and bind address (default `0.0.0.0:9100`)
- Renders labels at 152, 203, 300 or 600 dpi, any label size up to 15 × 15 inch, rotated in 90° steps
- Code panel: view the received ZPL, edit it and re-render it. A lock button keeps your edits from being overwritten by the next incoming job.
- Rulers to check positions on the label (shown in printer dots)
- Jobs with several labels: browse through them with the arrow buttons or keys
- Optionally saves every label of a job as PNG and/or the raw job data to a folder
- Optionally forwards every job to a real printer, either as raw ZPL or as 1:1 scaled images (one page per label)
- Clear error messages for network problems and Labelary errors
- User interface in German, English and Simplified Chinese (chosen automatically from the Windows language, or with e.g. `--lang en`). The French translation is still incomplete, contributions to `po/*.po` are welcome.
- Portable mode for USB sticks or network drives

## Installation
Download `ZPLViewerInstaller.exe` from the [latest release](https://github.com/1linux/zpl-viewer/releases) and run it. The installer
- installs the program together with the required OpenSSL libraries,
- adds a Windows Firewall rule for ZPL-Viewer, so other computers can print to it.

If you build `zplview.exe` yourself, put `libssl-1_1.dll` and `libcrypto-1_1.dll` (32-bit, from the [`ssl`](ssl) folder) next to it. ZPL-Viewer needs them for the HTTPS connection to Labelary.

## Setup
1. Start ZPL-Viewer. The status bar shows the address it listens on, e.g. `192.168.1.10:9100`.
2. Install a Zebra printer driver (e.g. ZDesigner) in Windows and give it a *Standard TCP/IP port*:
   - on the same PC: host `127.0.0.1`, port `9100`
   - from another PC: the address shown in the status bar
3. Print from any application, Zebra Designer or the driver's test page. The label appears in ZPL-Viewer.

Use `127.0.0.1` rather than `localhost`: on systems with Docker or WSL, `localhost` may resolve to an IPv6 address that another program is listening on.

## Usage
| Action | How |
|---|---|
| Settings (resolution, label size, port, saving, forwarding) | menu *Datei → Einstellungen* (*Settings* in the English UI) |
| Rotate the label by 90° | click the status bar |
| Browse a job with several labels | `<` / `>` buttons above the status bar, or the arrow keys (Home / End for first / last) |
| Show the code panel | click the narrow strip at the right window edge |
| Re-render edited ZPL | *Render* button in the code panel |
| Add a vertical / horizontal ruler | drag from the green square in the top-left corner to the right / downwards |
| Hide or show rulers | click the green square |
| Remove all rulers | right-click the green square |

Settings are stored in `%APPDATA%\zplview.ini`. **Portable mode:** if a file `zplview.ini` exists next to `zplview.exe`, that file is used instead. To start, simply create an empty `zplview.ini` in the program folder (the folder must be writable).

Saved PNGs are named after the time of the job (`<unix time>.png`, or `<unix time>_1.png`, `_2.png`, ... for several labels).

Limitations: each label is a separate request to Labelary, so saving or printing large batches takes a moment and may hit Labelary's rate limit (ZPL-Viewer waits and retries automatically). Jobs larger than 4 MB are rejected.

## Building from source
- [Lazarus](https://www.lazarus-ide.org) 2.2 with Free Pascal 3.2, target Win32 (i386)
- Open `zplview.lpi` in Lazarus and build, or run `lazbuild zplview.lpi`
- Installer: [NSIS](https://nsis.sourceforge.io) 3 with the SimpleFC plugin, then `makensis setup.nsi`

## Thanks
Ideas from forks of this project:
- [goyanx](https://github.com/goyanx/zpl-viewer): navigation through jobs with several labels
- [khcloud-net](https://github.com/khcloud-net/zpl-viewer): Chinese user interface (basis of the Chinese translation) and the idea of keeping the settings next to the program (portable mode)

## License
GNU General Public License v2, see [LICENSE](LICENSE).
