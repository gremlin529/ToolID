# Notes for Claude — Tool ID gadget

Read README.md first for what the gadget does. This file records the working rules and
the hard-won details that aren't obvious from the code.

## Owner's rules

- **Versioning:** stay at `1.0` until Gremlin says to bump it. Parts can go past one
  digit (`1.12` is valid). The version lives only in `G_version` / `G_subVersion` in
  `ToolID.lua`, and is shown only inside the gadget, never in file names or saved settings.
- "Tool ID" means `Tool.ToolNumber`. See README for the numbering rules Gremlin agreed to.
- No toolpath recalculation after renumbering (confirmed with Gremlin).
- The UI should stay clean and modern, and scale for DPI.

## Vectric HTML_Dialog engine (Trident / IE)

- **ES5 JavaScript only** (no let/const, arrow functions or template strings).
- **px units only**, no flexbox and no `gap`. `zoom` works; border-radius, box-shadow
  and gradients render.
- OK/Cancel are bound by **name**: `ButtonOK` / `ButtonCancel`.
- Field values (`AddTextField` / `AddLabelField`) are injected **after** page load, so
  poll for them (see `tick()` in ToolID.htm). Text fields can be read back after the
  dialog closes, on OK or Cancel.
- **LuaButton callbacks did not fire** in VCarve 12.5 (the class had extra classes on it).
  The Assign button instead sets hidden `Action=assign` and clicks the off-screen
  `ButtonOK`. `main()` then applies the numbers and opens `Done.htm`. Gremlin didn't
  want the main dialog reopened afterwards.
- `HTML_Dialog` takes the **outer** window size. The page reports its client size, and
  `asked - load-time client` gives the window frame, which is stored and added when
  sizing `Done.htm`. Done.htm also shrinks its zoom if its content would scroll.
- DPI = `screen.deviceXDPI / 96`, falling back to `devicePixelRatio`.

These patterns come from the EdgeBreaker gadget:
https://github.com/timwarris-max/edgebreaker/tree/main/gadget

## Environment

- Gremlin edits and tests on a Mac. The gadget folder is on a Windows VM drive:
  `.../Vectric Files/Gadgets/VCarve Pro V12.5/ToolID`.
- `.gitignore` ignores all dotfiles (the macOS `._*` files), apart from `.gitignore` itself.
- API reference: "Vectric Lua Interface Documentation.pdf", in the project files.

## Testing

There's no VCarve available to Claude. Logic was tested by running ToolID.lua under Lua 5.x
with mocked `VectricJob`, `ToolpathManager`, `HTML_Dialog` and `luaUUID`. The pages were
checked in headless Chrome with html/body pinned to the window size. Gremlin confirms
behaviour in VCarve.
