# Tool ID — VCarve Pro gadget

A Vectric gadget (written for VCarve Pro 12.5) that checks the tool numbers used by
every toolpath in the open job and gives each distinct tool a unique number.

## What it does

When run from **Gadgets › ToolID** it opens a dialog showing:

- the number of toolpaths in the job, across **all sheets** (with a per-sheet breakdown)
- the number of **distinct tools** those toolpaths use
- how many tools **need a new number**
- a table of every tool: current number, proposed number, diameter, which toolpaths
  use it and which sheets they're on. Rows that will change are highlighted.

Clicking **Assign unique numbers** applies the changes and shows a short confirmation
listing each tool's old and new number. Save the job afterwards to keep them.

### Numbering rules

- Two toolpaths use **the same tool** when the tool name, type and geometry
  (diameter, V-bit angle, tip radius) match. The same tool always shares one number.
- A tool whose number is **already unique** keeps it.
- When two different tools share a number, the one **higher in the toolpath list** keeps it.
- Any other tool, and any tool with no number, gets the **lowest number not used** by another tool.

Only `Tool.ToolNumber` changes. Toolpaths are not recalculated, because the tool number
only affects the tool-change line in the post-processed output, not the cut.

## Display scaling and window size

- The dialog reads Windows' display scaling (DPI) and zooms to match, so it is
  readable on high-DPI screens. If the window is too narrow it zooms down further.
- The **− / +** buttons in the header fine-tune the zoom.
- On the first run a tiny window flashes briefly to measure the screen.
- The window size and zoom are remembered between runs in
  `%APPDATA%\ToolID-settings.txt`. Delete that file to reset.

## Files

| File | Purpose |
|---|---|
| `ToolID.lua` | The gadget script: scanning, numbering, dialogs, settings |
| `ToolID.htm` | Main dialog page |
| `Done.htm` | Confirmation shown after numbers are assigned |
| `MeasureScreen.htm` | One-off screen and DPI measurement on first run |
| `MakeRelease.ps1` | Builds `release\ToolID.vgadget` |
| `Release.config.json` | Release settings (files to package, unversioned file names) |
| `ReleaseVer.txt` | Last version used by the release script |

## Making a release

From PowerShell on Windows:

```powershell
.\MakeRelease.ps1                       # prompts for version and subversion
.\MakeRelease.ps1 -version 1.0 -subversion beta1
```

This produces `release\ToolID.vgadget`. The version (for example `1.12 beta1`) is stamped
into `G_version` / `G_subVersion` inside the released `ToolID.lua` and shown in the
dialog title and header. **File names and saved settings never include the version.**

The script is adapted from the one in
[Vectric-Box-Gadget](https://github.com/gremlin529/Vectric-Box-Gadget): it accepts any current
`G_version` value, and it skips renaming a file that already has its release name.

## Version

1.0
