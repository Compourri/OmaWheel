# OmaWheel

Weapon-wheel style radial menu for [Omarchy](https://omarchy.org), built as a
native Quickshell shell plugin — in the spirit of FPS weapon wheels (Far Cry /
Red Dead Redemption / Witcher 3) but theme-conscious and auto-populated just
like the Omarchy menu.

![status](https://img.shields.io/badge/status-v0.2%20beta-blue)

![OmaWheel](preview.png)

## What it is

- **Multiple Wheel Design Styles (RDR2 & Witcher 3).** Choose your aesthetic preference — classic segmented Red Dead Redemption 2 pie style or Witcher 3 hexagonal medallion nodes style.
- **Wheel Design Editor Toggle.** Switch styles directly from the built-in wheel editor or via user settings (`~/.config/omarchy/extensions/omarchy-menu.jsonc` under `settings.wheelDesign`).
- **One ring per level (RDR-style drill-in).** The root wheel shows the
  top-level Omarchy menu; clicking a wedge descends into its sub-wheel.
  The hub goes back one level (closes at root).
- **Auto-populates like `omarchy.menu`.** Reads the same sources — stock
  `default/omarchy/omarchy-menu.jsonc` plus
  `~/.config/omarchy/extensions/omarchy-menu.jsonc` — merges them the same
  way, evaluates the same `when:` / `checked:` / `disabled:` guards in one
  batched bash process, and serves the same providers (`apps` native via
  `shell.appLibrary`, plus `fonts` / `power-profiles` / `kernels` /
  `languages` / `snapshots` bash enumerations).
  No separate wheel config to maintain.
- **Stand-in for `omarchy.menu`.** The panel kind can replace the stock
  menu (`omarchy.clonedFrom`), so `omarchy-menu-select`,
  `omarchy-menu-input` and the `SUPER + K` keybindings list keep working
  — the wheel answers their `select` / `input` / `keybindings` payloads
  with a plain themed list, and everything else stays a wheel.
- **Theme-conscious.** All colors come from the central `[menu]` section
  (`Color.menu.*`), geometry/typography from `Style.*` tokens, borders via
  `Border.surfaceSpec("menu", …)`. Switching Omarchy themes restyles the
  wheel with no plugin changes.
- **Point + click.** Hover highlights a wedge, click activates.
  Arrows + Enter / Space as keyboard fallback; `Esc` backs out / closes.
- **Type-to-filter search.** Typing dims non-matching wedges, snaps hover
  to the best ring match, and shows the global (deep) best match in the hub
  for Enter-to-launch. `Esc` clears first, closes second.
- **Destructive confirm.** Shutdown / reboot / logout open a stock
  confirmation dialog defaulting to Cancel instead of firing on a misclick.
- **Launch feedback.** Fired items flash their label in the hub with a
  `launching…` pulse before the wheel closes.
- **Global Recent.** Every launch from the wheel — apps and menu actions —
  is recorded (max 8, persisted in
  `~/.local/state/omarchy/omawheel-recents.json`) and duplicated into a
  top-level **Recent** wedge next to Apps. Originals keep their normal
  spots; empty Recent hides itself. The store is written owner-only
  (`0600`): the payload reaches a helper over stdin, never a command line,
  and lands through a private temp file plus rename.
- **Custom image icons.** Any `icon` that looks like a path (absolute,
  `~`, `file://`, `image://`) renders as an image instead of a glyph —
  in your `omarchy-menu.jsonc` user entries as well as app icons.
- **Wheel editor.** Summon with `{"edit":true}` (or right-click the wheel) to add, rename, re-icon,
  hide, delete entries, or switch wheel designs in your *user* menu file — stock entries become
  per-key overrides, never touching the defaults.

## Requirements

- Omarchy with its Quickshell shell (`omarchy-shell`)
- Hyprland (summon via shell IPC + keybind)

External dependencies (all stock on Omarchy, no network, no sudo, no
background services): `bash`, `python3` (stdlib only), `gtk-launch` (app
launching, via `uwsm-app`), `gsettings` (icon theme detection),
`powerprofilesctl` plus the `omarchy-font-*` / `omarchy-powerprofiles-*`
helpers, and `omarchy-kernel` / `omarchy-language` / `omarchy-snapshot`
for their providers.

## Install

```bash
# 1. Clone as a user plugin (folder name must match manifest id)
git clone https://github.com/Compourri/OmaWheel ~/.config/omarchy/plugins/oma.wheel

# 2. Rescan + enable. OmaWheel declares omarchy.clonedFrom=omarchy.menu,
# so enabling it hides the stock menu (and restores it on disable).
omarchy-shell shell rescanPlugins
omarchy plugin enable oma.wheel

# Validate
omarchy plugin validate ~/.config/omarchy/plugins/oma.wheel

# 3. Restart the shell so the new plugin code loads, then summon it
omarchy restart shell
```

## Remove

```bash
omarchy plugin disable oma.wheel
omarchy plugin remove oma.wheel --yes
omarchy-shell shell rescanPlugins
```

Optional leftovers cleanup (the wheel's own recents store, your keybind):

```bash
rm -f ~/.local/state/omarchy/omawheel-recents.json
# and drop the SUPER + Z binding from ~/.config/hypr/bindings.lua
```

Developing locally? Clone anywhere and link it instead:

```bash
ln -s ~/Projects/OmaWheel ~/.config/omarchy/plugins/oma.wheel
```

## Keybind

Pick a free binding (check `omarchy menu keybindings --print` first).
`SUPER + Z` is free on stock Omarchy and a good default for a wheel:

```lua
-- ~/.config/hypr/bindings.lua
o.bind("SUPER + Z", "OmaWheel", "omarchy-shell shell toggle oma.wheel '{\"menu\":\"root\"}'")
```

Deep-link straight into a submenu with any `omarchy.menu` route
(id or alias):

```bash
omarchy-shell shell summon oma.wheel '{"menu":"system"}'
omarchy-shell shell summon oma.wheel '{"menu":"power"}'      # alias → system
omarchy-shell shell summon oma.wheel '{"menu":"style.theme"}'
omarchy-shell shell summon oma.wheel '{"menu":"apps.graphics"}'  # provider submenus resolve once enumerated
omarchy-shell shell hide oma.wheel
omarchy-shell shell call oma.wheel ping x
omarchy-shell shell call oma.wheel debugOpenState x   # mode/request diagnostics
omarchy-shell shell summon oma.wheel '{"edit":true}'   # wheel editor
```

Custom image icon in your user file
(`~/.config/omarchy/extensions/omarchy-menu.jsonc`):

```jsonc
{
  "settings": {
    "wheelDesign": "witcher3" // or "rdr2"
  },
  "trigger.terminal": {
    "icon": "~/.config/omarchy/icons/term.png",
    "label": "Terminal",
    "action": "xdg-terminal-exec"
  }
}
```

Any `icon` starting with `/`, `~`, `file://`, or `image://` renders as
an image; anything else renders as a glyph as before.


## How it works

```
omarchy.menu JSONC ─┬─► defaultMenuFile (FileView, watchChanges)
                    └─► userMenuFile    (FileView, watchChanges)
                              │ parse (WheelModel.js, ported from MenuModel.js)
                              ▼
                    mergeMenuSources → items / itemOrder
                              │ evaluateGuards (single batched bash)
                              ▼
                    visibleChildren(activeMenu) → currentRows → ring
                              │ providersLoaded per submenu
                              ▼
                    apps (appscan.py fallback) / fonts / power-profiles /
                    kernels / languages / snapshots
```

`WheelModel.js` tracks the first-party `MenuModel.js` pure-logic layer
(JSONC strip, normalize, keep-last-good rows, merge, `resolveRoute`,
`isVisible`, guards script builder incl. `disabled:`, provider row
swapping, dmenu/keybinding helpers) so the wheel cannot drift from the
stock menu's semantics. Only a handful of wheel-specific additions live
on top (Island hijack scrubbing, glyph ink sizing). The presentation
layer (`Menu.qml`) is new: Canvas wedge sectors + rim icons + hub
readout instead of the stock vertical list, plus the plain
select/input/keybindings list that answers the stock menu contract.

`appscan.py` enumerates XDG `.desktop` files (user → system → flatpak)
into `<id>\t<Name>\t<GenericName>\t<Icon>\t<Keywords>\t<Categories>`
rows as the last-resort backend; the primary path reads
`DesktopEntries.applications` synchronously (no spawn), launching via
`uwsm-app -- gtk-launch`. Bare icon names resolve through
`appLibrary.iconSource()` when the shell facade is present; without it
the wheel falls back to absolute paths, a bash-scanned name → file index
(verbatim port of the stock `AppLibrary` scan — covers icons Qt's themed
lookup misses — plus a `-bin` suffixed fallback for repackaged binaries
whose desktop `Icon` drops the suffix), then `Quickshell.iconPath`. When
the facade exists the private scan is skipped entirely. One
divergence inside the fallback index: large author PNGs (≥256px) win
over SVGs, because QtSvg mangles some detailed SVGs into blobs
(PdfCraft's lion loses all dark detail and its clip-path) while the
shipped raster is correct. Stock-hidden apps stay hidden:
`launcher.hides` plus the `hidden-entries.sh` desktop filter are honored,
so those ids never get rows. Apps
are grouped by XDG main category (`Games`, `Internet`, `Media`,
`Graphics`, `Office`, `Development`, `System`, `Settings`, `Utilities`,
`Other`; empty groups omitted) so the Apps ring holds ~10 wedges and
each category opens its own sub-wheel.

## Host quirks discovered (verified live via `debugApps`)

- **`shell.appLibrary` facade works now.** Earlier Omarchy 4.5 builds
  handed menu plugins `appLibraryNull: true`; the current shipped shell
  injects it (verified: 76 entries, icons included), so the native
  `DesktopEntries` path is primary and `appscan.py` is only the
  fallback for hosts where the facade is still absent. When the facade
  exists the wheel skips its private icon-index scan entirely — the
  shell already resolves icons and rescans when apps change.
- **`keepLoaded: true` is safe now.** The old host left startup-created
  instances without the `shell` injection. The current shell injects it
  for kept-loaded panels too (verified: `shellNull: false`,
  `appLibraryNull: false`), so the wheel stays warm between summons.
- **Cold-open route race.** A freshly created instance is born with
  empty items, and `open()` can arrive before either JSONC `FileView`
  reports (this mattered more on the old per-summon host). Routes
  requested early are stashed in `pendingRoute` and the merge waits for
  *both* sources (`defaultReported && userReported`) before resolving —
  otherwise a half-merge mis-resolves deep links to root.
- **Rescan ≠ reload.** `rescanPlugins` and file-watch hot-reload do not
  reliably replace running plugin code; test code changes with
  `omarchy restart shell`.

## Theming contract

| Token | Use |
|---|---|
| `Color.menu.background / text / border / scrim` | ring fill, labels, ring border, fullscreen dim |
| `Color.menu.selectedBackground / selectedText / selectedBorder` | hovered wedge fill, label, edge |
| `Style.cornerRadius / gapsOut / space() / font.*` | hub rounding, screen padding, radii, type scale |
| `Style.fontFamily` | glyph icons + labels (respects `omarchy font set`) |

No hardcoded palette values in `Menu.qml` — grep should find none.

## Wheel editor

Summon with `omarchy-shell shell summon oma.wheel '{"edit":true}'` (or right-click the wheel). The editor browses the merged menu
and writes to your **user** file only (`~/.config/omarchy/extensions/omarchy-menu.jsonc`), preserving defaults. Stock items edited or hidden record overrides/guards (`when: false`), while custom items created in the editor can be edited or deleted. You can also switch wheel designs directly from the editor footer.

## License and credits

OmaWheel is MIT licensed (see `LICENSE`). It contains code adapted from
Omarchy's built-in menu plugin (`shell/plugins/menu`), and Omarchy's
original MIT copyright notice — Copyright (c) David Heinemeier Hansson —
is retained alongside it in `LICENSE` and in the headers of `Menu.qml`
and `WheelModel.js`.
