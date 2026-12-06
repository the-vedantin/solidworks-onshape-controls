# Onshape controls for SolidWorks

Right-drag to rotate. Middle-drag to pan. `C` for circle, `D` for dimension, `Shift+E` to extrude,
`Shift+1..7` for standard views. The Onshape mouse and keyboard you already have in your fingers,
working inside SolidWorks.

Two small layers, no add-ins, no admin rights, nothing installed system-wide:

| Layer | What it does | How |
|---|---|---|
| **Keyboard** | 22 native SolidWorks shortcuts matching Onshape's tools, sketches and views | Written into SolidWorks' own shortcut table, exactly where *Tools > Customize > Keyboard* writes them |
| **Mouse** | Right-drag rotate, middle-drag pan, `Ctrl+Shift+arrows` pan | A single AutoHotkey v2 script |

---

## Requirements

- Windows 10 or 11
- SolidWorks — built and tested on **2026**. Nothing is hardcoded to a version (the installer detects
  which year you have) and the shortcuts use SolidWorks' own menu command IDs, but other years are
  untested: if one key does nothing on yours, see [Troubleshooting](#troubleshooting)
- [AutoHotkey v2](https://www.autohotkey.com/) for the mouse layer only — the keyboard shortcuts work without it

No administrator rights needed. Everything lives under your own user profile.

---

## Install

### 1. Install AutoHotkey v2

Go to <https://www.autohotkey.com/>, click **Download AutoHotkey v2**, run the installer with the
default options. Skip this step if you only want the keyboard shortcuts.

### 2. Close SolidWorks

This is not optional. SolidWorks writes its shortcut table back to the registry **when it exits**, so
anything installed while it is open gets thrown away. The installer checks and stops if it sees
SolidWorks running.

### 3. Run the installer

Get the files first: on the GitHub page click **Code** > **Download ZIP** (or `git clone` it), then
unzip it somewhere you will keep it, for example `Documents\solidworks-onshape-controls`.

Open PowerShell in that folder — click the address bar in File Explorer, type `powershell`, press Enter —
and run:

```powershell
powershell -ExecutionPolicy Bypass -File .\Install.ps1
```

Use that line even if you normally just right-click a script > *Run with PowerShell*: files that came
out of a downloaded zip are tagged as coming from the internet, and Windows refuses to run those by
default. The line above lifts that for this one script. If Windows still complains, right-click
`Install.ps1` > *Properties* > tick **Unblock** > OK, and run it again.

If you would rather see what it will do before it does it, add `-DryRun`:

```powershell
powershell -ExecutionPolicy Bypass -File .\Install.ps1 -DryRun
```

Installing for a different SolidWorks year:

```powershell
powershell -ExecutionPolicy Bypass -File .\Install.ps1 -Version 2025
```

**What it did:**

1. Backed up your current shortcuts to `backup\`
2. Installed 22 native SolidWorks shortcuts
3. Copied the AutoHotkey script to `%LOCALAPPDATA%\SW-Onshape-Controls\`
4. Added a Startup shortcut so it runs with Windows
5. Started it immediately

### 4. Start SolidWorks

Open a part and try it: press `C` and you should get the Circle tool, `Shift+E` should open Extrude,
right-drag in the graphics area should rotate.

The AutoHotkey script shows a green **H** in the system tray. If it is there, the mouse layer is
live. Right-click the tray icon > *Exit* to stop it.

Then **close SolidWorks and open it again**, and check `C` still gives you Circle. SolidWorks rewrites
its shortcut table when it exits, so the second launch is the real confirmation that the shortcuts
stuck — if they did not, [Troubleshooting](#troubleshooting) has the two things that cause it.

---

## The controls

### Mouse and navigation

| Action | Onshape | With this installed |
|---|---|---|
| Rotate | Right-drag | Right-drag |
| Context menu | Right-click | Right-click, unchanged (a drag of 4 px or more becomes a rotate) |
| Pan | Middle-drag | Middle-drag |
| Pan with keys | `Ctrl+Shift+arrows` | `Ctrl+Shift+arrows` |
| Zoom to fit | `F` | `F`, already the same in SolidWorks |

### Sketch tools

| Key | Tool | Replaces this SolidWorks default |
|---|---|---|
| `C` | Circle | Expand/collapse tree |
| `R` | Center rectangle | Browse recent documents |
| `G` | Corner rectangle | Magnified selection |
| `L` | Line | *(left alone: SolidWorks already uses `L`)* |
| `D` | Smart dimension | Move selection breadcrumbs |
| `M` | Trim | *(nothing)* |
| `X` | Extend | Filter faces |
| `Q` | Construction geometry | Planes/origins toggle |
| `T` | Add relation | Select over geometry |
| `U` | Convert entities | *(nothing)* |
| `N` | Normal to | Next edge |

### Features

| Key | Command |
|---|---|
| `Shift+E` | Extruded boss/base |
| `Shift+W` | Revolved boss/base |
| `Shift+F` | Fillet |
| `Shift+S` | New sketch |
| `Shift+H` | Show/hide all sketches |

### Standard views

| Key | View | Key | View |
|---|---|---|---|
| `Shift+1` | Front | `Shift+5` | Top |
| `Shift+2` | Back | `Shift+6` | Bottom |
| `Shift+3` | Left | `Shift+7` | Isometric |
| `Shift+4` | Right | | |

Where a key replaced a SolidWorks default, that default is suppressed at the same time, so only one
action fires.

---

## How it works, and why it is built this way

**The letter keys are native SolidWorks shortcuts, not AutoHotkey hotkeys.** A global hotkey layer
cannot tell "typing a part name in the FeatureManager" from "pressing `C` for circle" — the first
version of this did exactly that and fired tools while renaming features. SolidWorks itself knows
when a text field has focus, so the tools, features and views are installed the same way *Tools >
Customize > Keyboard* installs them, and the typing problem disappears.

**AutoHotkey is only used for what SolidWorks cannot remap.** Right-drag and middle-drag are hard
coded in the graphics view, and there is no option to swap them, which is why the rotate/pan swap
needs a script at all. The script:

- only acts while `SLDWORKS.exe` is the active window
- only translates `Ctrl+Shift+arrows` while focus is inside the 3D graphics viewport, so it never
  touches a rename box, a search field or a dimension input
- turns a right-drag into a middle-drag (rotate), and a middle-drag into `Ctrl+middle-drag` (pan)
- still sends a plain right-click when you right-click without dragging

---

## Customising

**Change a key.** Edit `keybinds/onshape-keybinds.json`, then close SolidWorks and run `Install.ps1`
again. Each entry is:

```json
{ "key": "C", "shift": false, "command": 32885, "action": "Circle",
  "replacesCommand": 38335, "replacesAction": "Expand/Collapse Tree" }
```

`command` is SolidWorks' internal command ID, `replacesCommand` is the default bound to the same key
(omit it if there is none). The IDs in this repo were read from SolidWorks 2026's own resource DLL,
so they are the real menu IDs rather than guesses.

**Or use SolidWorks itself.** *Tools > Customize > Keyboard* works normally on top of this. Just know
that running `Install.ps1` again will overwrite what you set there.

Running the installer more than once is safe: the first revert point it wrote for that SolidWorks year
is kept, so a later `Uninstall.ps1` still restores the shortcuts you had before you ever installed this.

**Only want one layer.**

```powershell
powershell -ExecutionPolicy Bypass -File .\Install.ps1 -NoKeybinds    # mouse only
powershell -ExecutionPolicy Bypass -File .\Install.ps1 -NoAutostart   # both, but not at login
```

**Hand-install the shortcuts.** Add `-ExportReg` to write `build\onshape-keybinds-2026.reg` instead of
installing; close SolidWorks and double-click that file to merge it.

---

## Troubleshooting

**The letter keys do nothing, or still do the old SolidWorks action.**
SolidWorks was probably running during the install — it rewrites its shortcut table when it exits.
Close SolidWorks and run `Install.ps1` again. If that is not it, check *Tools > Options > System
Options > General*: if **Use simplified interface** is on, turn it off, because it can swallow custom
shortcuts. Last resort: another add-in or a keyboard utility is claiming the key.

**Rotation jumps twice, or feels like it is fighting itself.**
Two copies of the script are running, so right-drag has two hooks on it. The installer stops other
copies and removes Startup shortcuts that launch them, but a copy you started by hand has to be exited
from the tray. `Get-Process AutoHotkey64` shows what is running.

**Right-drag rotates but a plain right-click does nothing.**
The script needs about 4 px of movement to treat a press as a drag. If the tray icon is gone, the
script is not running — start it again from the Start menu shortcut, or re-run `Install.ps1`.

**`Ctrl+Shift+arrows` do not pan.**
They only work while focus is inside the 3D graphics area. Click the model first.

**Nothing happens at all.**
Run with `-DryRun` to see the target paths, and confirm SolidWorks is actually where the installer
thinks it is:

```powershell
Get-ChildItem HKCU:\Software\SolidWorks
```

**Windows blocks the script.**
That is the execution policy, not a virus. Use the `powershell -ExecutionPolicy Bypass -File ...`
form above. If the file came from a zip that Windows flagged, right-click `Install.ps1` >
*Properties* > **Unblock**.

**A key does something different on my SolidWorks version.**
The command IDs come from SolidWorks' own menu resources and are not expected to change between
recent releases, but this was only exercised on 2026. If one does not match on yours, remap that key
once in *Tools > Customize > Keyboard*, or edit the JSON and change the `command` ID.

---

## Uninstall

Close SolidWorks, then:

```powershell
powershell -ExecutionPolicy Bypass -File .\Uninstall.ps1
```

It stops the script, removes its Startup shortcut and the installed copy, and replays the revert
point in `backup\`: shortcuts the installer created are deleted, shortcuts it overwrote get their
old values back, and a Startup entry that was already there (your own copy of the script, say) is put
back the way it was. The `.reg` files in `backup\` are never deleted, so you can replay one later.
If you installed for more than one SolidWorks year, run it again with `-BackupFile <name>` for the
other one — it tells you the file name.

---

## Repo layout

```
Install.ps1                        one-shot installer (keyboard + mouse)
Uninstall.ps1                      puts everything back
common.ps1                         helpers both scripts share
ahk/SolidWorksOnshapeControls.ahk  the mouse layer (AutoHotkey v2)
keybinds/onshape-keybinds.json     the keyboard mapping table
backup/                            created on install: your original shortcuts and
                                   any Startup entry it set aside
build/                             created by -ExportReg
```

---

## Notes

- Tested on Windows 11 with SolidWorks 2026 and AutoHotkey 2.0.
- The mouse layer matches the graphics view by MFC class prefix (`AfxFrameOrView…`) rather than an
  exact build string, so it keeps working across SolidWorks versions.
- MIT licensed — see [LICENSE](LICENSE).
- Nothing here sends data anywhere, and nothing needs a login.
- This repo covers controls only. It does not change SolidWorks' colours, templates, units or any
  other system option.
