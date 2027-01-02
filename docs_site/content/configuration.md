---
title: Configuration
description: session.conf, outputs.conf, settings.json, and live reload semantics.
---

Trickster is configured like Denial: files on disk, `KEY=VALUE` with `#` comments. The `TricksterBar` Dart API is the typed in-memory model these files decode into — not the user interface.

## Layers

### Machine environment — `/etc/trickster/session.conf`

Parsed by the Dart bootstrap at startup. Packaged template, `backup=`-preserved.

```sh
# TRICKSTER_LAYER=top
# TRICKSTER_NAMESPACE=trickster
# TRICKSTER_KEYBOARD=on_demand
# TRICKSTER_OUTPUT_CONFIG=/home/example/.config/trickster/outputs.conf
# TRICKSTER_ACCENT=#d0bcff
```

| Key | Values | Default |
| --- | --- | --- |
| `TRICKSTER_LAYER` | `background`, `bottom`, `top`, `overlay` | `top` |
| `TRICKSTER_NAMESPACE` | layer-shell namespace string | `trickster` |
| `TRICKSTER_KEYBOARD` | `none`, `exclusive`, `on_demand` | `on_demand` |
| `TRICKSTER_OUTPUT_CONFIG` | path to an `outputs.conf` | XDG default |
| `TRICKSTER_ACCENT` | `#RRGGBB` machine accent override | unset |

Process environment wins over the file for the same key.

### Runtime log

The bar and the settings window share one append-only log for errors and state changes. Set `TRICKSTER_LOG_FILE` in the process environment to choose the file (it is not read from `session.conf`); otherwise it is `$XDG_STATE_HOME/trickster/trickster.log`, then `$HOME/.local/state/trickster/trickster.log`. An unwritable location falls back to `$XDG_RUNTIME_DIR/trickster.log`, then `$TMPDIR/trickster.log`, then stderr. Each file caps at 1 MiB and rotates to one `.1` backup; every record is a single append, and the first startup line names the file in use.

### Bar placement — `~/.config/trickster/outputs.conf`

Every process resolves the same outputs document, highest precedence first: `--config PATH`, the process `TRICKSTER_OUTPUT_CONFIG`, the same key in `session.conf`, then the XDG default. The bar and the settings window share that resolution; the bar menu forwards the bar's override, and `--config` is not required for the settings window to find a custom path. Relative paths become absolute and `.`/`..` segments collapse; symbolic links are left unresolved so watcher events still compare equal.

Denial's `system_bar=` grammar, verbatim. Template copied on first launch, never overwritten; a valid `outputs.conf.prev` prevents seeding a default over a recoverable document.

```sh
# system_bar=top,32
# system_bar=bottom,40,eDP-1
# system_bar=hidden
```

The third field and beyond select connectors; with no connectors the bar lands on every output. Thickness is a positive logical-pixel band up to 512; the parser rejects a non-finite, zero, negative, or oversized value, so the bar keeps its last-good file instead of accepting a band that could swallow an output.

On startup a valid live document wins. A missing, unreadable, empty, or corrupt live file recovers `outputs.conf.prev`; when a parse error forced that recovery, the bar applies the snapshot and logs a warning, while `--check` still fails the live document and names the parse error separately from the recovered placement. With no usable live file and no usable snapshot, the bar starts from the canonical defaults and reports the error. A settings save rewrites only the `system_bar=` line: comments and unrelated keys stay byte-for-byte, the write is atomic (unique temp file plus rename), and the live document is snapshotted to `outputs.conf.prev` for recovery from a torn write. `hidden` forces thickness 0 and releases the exclusive zone; the settings page clears the connector selection when hidden is chosen, so returning to an edge starts from every output at the default thickness, and the one-shot `--edge` override reactivates a hidden document at the default 32-pixel band. A failed save is reported on the displays page while the bar keeps its previous placement; a control-socket rejection stays on the socket rather than silently rewriting the file, and only genuine transport loss falls back to the file. The page cannot turn off the last selected visible output because an empty connector list means every output, so that row locks on with a note while its toggle and semantics action are disabled; the all-outputs reset and hidden mode keep their behavior. Output rows join the Tab order as single buttons: Enter or Space toggles one, the accent ring marks focus, and assistive technology hears the connector, mode, toggled state, and the lock reason when locked. An unwritable config directory is logged and seeding never stops the bar.

### Settings — `~/.config/trickster/settings.json`

Versioned document with Denial's revision discipline: one async write queue, `expectedRevision` check-and-retry, current plus last-good snapshot only.

```json
{
  "revision": 1,
  "accent": "#d0bcff",
  "modules": ["workspaces", "cpu", "gpu", "vram", "ram", "temperature", "disk", "keyboard_layout", "brightness", "battery", "network", "clock"]
}
```

Writes from the bar and the settings window share one revision line and one cross-process lock. If the document changed since the editor loaded it, the save is rejected instead of overwriting the other writer; the editor shows the conflict and reloads the latest document. An unsaved edit survives an external change and still conflicts when saved, so neither writer loses fields silently. Closing the settings window flushes pending settings and display edits first: the close control, the titlebar close, and Alt+F4 all wait for the write to land (with a bounded fallback) before the window disappears, and a failed save never leaves the window unclosable.

### Bars

Independent bars live in `settings.json` as `bars: [{id, side, thickness, connectors, modules, module_placement, module_groups}]`; ids are unique and non-empty, and `bars: []` means no strips. When `bars` is absent the bar synthesizes one legacy `default` bar from `outputs.conf` placement and the top-level module keys, so existing documents keep working until the settings application writes `bars`. Once `bars` is present it is canonical and `outputs.conf` placement is ignored for strips (the outputs document remains for `--check`, legacy documents, and hand edits). `--edge` overrides the side of every bar for one run.

The settings Displays page manages the bar list: Add bar creates the next unique id (`bar-2`, `bar-3`, …) at top, 32 px, all outputs; Remove bar is allowed down to `bars: []`; Move up/down reorders the list; and the bar name is renamed with trimmed non-empty uniqueness validation that shows an error inline and leaves the document unchanged on an invalid name. Each bar card has its own edge chips, thickness slider (250 ms preview debounce), hidden handling, output connector selection, and last-output lock note. A document with no `bars` starts from the synthesized legacy bar and the first edit writes canonical `bars` through the settings save path, leaving `outputs.conf` untouched.

The settings Modules page edits one effective bar at a time (or shows an empty note pointing at Displays when `bars` is empty), with a bar selector chip per effective bar remembered in `ModulesBloc` and a top-level two-tab bar (`Modules` | `Groups`). Below the selector sit the selected bar's read-only side/thickness/outputs summary and per-bar reset; every edit changes only that bar's `modules`, `module_placement`, and `module_groups`. `Modules` has one shared palette listing every known module as a chip (dimmed and marked when enabled on the selected bar; unavailable chips carry a warning badge and are not draggable) above Leading, Center, and Trailing drop lanes. Dragging a palette chip into a lane enables the module on the selected bar at the drop position; dragging a row or group member chip back to the palette or pressing the row's remove control disables it on that bar. Rows reorder within and across lanes, and dropping onto another row or a group card groups them. `Groups` lists every configured group of the selected bar unconditionally — even when all members are disabled or unavailable, shown with availability and disabled badges — plus a `Not in a group` palette of enabled ungrouped modules and a `New group` target/button. Drag member chips between group cards, out to the palette to remove them from the group, or onto another member to reorder; drag an ungrouped chip onto a group or the `New group` target to add it. Every member, row, and palette chip exposes a focusable overflow menu and drag-handle shortcuts, so all actions are keyboard-operable; module option panels stay global on the document. Availability is display metadata only and probing uses the union of all bars' configured modules. The `default` bar's module edits also mirror the top-level module keys so single-bar documents stay compatible.

A valid live `settings.json` always wins, even when its revision is lower than one seen earlier — a deliberate rollback is honored. The `.prev` snapshot and in-memory copy are used only when the live file is missing, unreadable, or corrupt. A corrupt settings document keeps last-good settings without blocking a valid `outputs.conf` reload, and the settings window never replaces a document it could not load with defaults.

### Module options

The `modules` list enables the modules and sets their order inside each
placement zone; `module_placement` decides the zone, defaulting to Apps leading,
the workspace rail centered, and the rest trailing.

`modules` must be a list of strings. A missing key enables the default module
set; an explicit empty list stays empty. A non-list value or a non-string entry
rejects the document at decode, so the bar keeps last-good settings instead of
silently enabling every module. Duplicate names keep their first occurrence,
and unknown names stay in the document but render nothing.

`apps` is the single unifying module for system-tray icons, pinned launchers,
and running windows; there is no separate `tray` module or row. A legacy document
listing `tray` migrates on load: when `apps` is absent, `apps` takes the tray
position; when both are listed, one `apps` entry remains and `tray` is dropped.
A legacy `tray` entry in `module_placement` is dropped, moving to `apps` only
when `apps` has no explicit placement. Canonical writes never contain `tray`,
and the single Apps module enables or disables the whole cluster.

Each module reads typed options from the same document. Invalid values are
rejected at decode, so a live reload keeps the last-good settings.

The settings application probes the machine for hardware it cannot drive: no
battery, no dedicated GPU memory, no readable hwmon temperature sensor, a
missing configured disk path (a mount directory or a file inside the mount),
no physical or pinned network interface, no supported keyboard-layout backend
with an active layout, and no readable backlight. Availability is display
metadata, never a visibility filter: an unavailable module keeps its lane row,
reason note, options gear, remove control, and overflow actions; a palette
chip carries a warning badge and reason and is not draggable but still adds
through click or keyboard; group members and configured group cards stay
visible with availability badges. A module never appears twice, and a disabled
module stays addable regardless of the current probe.
The probe re-runs when `disk.path` or `network.interface` settles after an
edit and once more when the save completes, so a corrected path or interface
clears its note without reopening the page; a failed probe keeps the last good
answer and never prunes an open options inspector. Keyboard layout prefers the
running bar's control status (a backend with an active layout) and falls back
to the settings process environment.

- `accent_source` (`custom` or `wallpaper`, default `custom`) — where the
  accent comes from. `wallpaper` extracts a vibrant accent palette from the
  host wallpaper's awww/swww cache, falling back to querying the running
  daemon (`awww query`, then `swww query`) for an output's displayed image
  when the cache has no entry, follows wallpaper changes, and falls back
  to a `grim` capture of the strip band when an output has neither image;
  `appearance.accent_image` replaces that source with one local image. The bar
  starts no sampler unless this source asks for one. The settings window asks
  a running bar's control status for its already-computed candidates and
  re-asks when the window regains focus, the app resumes, a settings save
  lands, or the wallpaper cache changes — never on a timer. It falls back to
  its own sample immediately when no bar answers, and after a bounded retry
  when a reachable bar has not produced candidates yet. A wallpaper change
  invalidates the cached strip capture; a geometry-only refresh may reuse it.
- `accent_wallpaper_pick` (`#RRGGBB`, optional) — with the wallpaper
  source, the extracted candidate closest in hue; the strongest accent
  candidate applies when absent. The settings application lists the palette
  with copyable hex values.
- `display_appearance` (optional object keyed by connector) — per-display
  overrides of the accent keys; a missing key falls back to the global one.
  A connector that unplugged but still owns an override keeps its own chip
  beside the live outputs, so the stale entry can be selected, retargeted, or
  reset without the monitor attached; the all-displays chip remains the
  fallback for a vanished target with no override.
- `appearance.blur` (bool, default `true`) — when false the pills keep the
  opaque fill even if the host advertises `ext-background-effect`; the clock
  calendar's panel follows the same choice.
- `appearance.accent_image` (string or null, optional) — local image sampled
  for every output instead of the awww/swww wallpaper sources (cache or daemon
  query) and `grim` fallback while the wallpaper source is active. The
  Appearance tab picks the file through the image chooser (GIF included),
  shows the path or “Using
  wallpaper/screenshot”, and clears it back to wallpaper sampling. The bounded
  reader/thumbnailer path decodes one frame, so an animated GIF uses its first
  frame. Candidates come from the same deterministic vibrant palette scoring
  as the wallpaper (minority highlights, not the dominant background),
  strongest first.
- `appearance.popup_opacity` (number 0–1, default `1`) — opacity of the
  calendar and weather forecast panel fills: `0` is fully transparent and `1`
  fully opaque. The fill is the accent panel fill with that alpha instead of
  the hosted-blur glass gradient, while the border, radius, and shadow stay
  unchanged; the volume slider and volume OSD keep their glass look. The
  Appearance tab offers a percentage slider and reset to 100%.
- `module_placement` (optional object) — per-module zone along the strip's
  main axis: `leading`, `center`, or `trailing`. Defaults: Apps leads, the
  workspace rail centers, and every other module trails. The settings
  application exposes the same choice per module and has no Tray row; legacy
  `tray` placement migrates as described above.
- `module_groups` (optional array of arrays) — groups of known modules that
  render as one shared pill, with a crossed-crescent divider between adjacent
  visible members only. Each module appears in at most one group; duplicates
  keep the first occurrence, empty groups are dropped while one-member groups
  are kept so the settings page shows them as one-member group cards that can
  grow, and an empty list omits the key on canonical writes. Members keep
  stored order; disabled or currently empty members are omitted, and a group
  left with fewer than two visible members renders as ordinary ungrouped
  modules. A group takes its first enabled member's zone and its earliest
  enabled member's position in `modules`.
- The settings Modules page edits one effective bar at a time through a
  top-level two-tab bar (`Modules` | `Groups`) and a bar selector chip per
  effective bar (remembered in `ModulesBloc`, first bar by default).
  `Modules` shows a shared palette of every known module above
  Leading/Center/Trailing lanes; dragging a palette chip into a lane enables
  it on the selected bar at the drop position, dragging a row or group member
  chip back to the palette or using the row's remove control disables it on
  that bar, and a module can be enabled on several bars independently. Rows
  reorder within and across lanes with edge auto-scroll; dropping a row onto
  another row creates a two-member group preserving strip order, dropping onto
  a group card joins it, and group member chips drag out to a lane (or the
  palette) to leave the group or onto another group card to move between
  groups. `Groups` unconditionally lists every configured group of the bar —
  including configured groups whose members are disabled or unavailable, with
  badges — plus a `Not in a group` palette of enabled ungrouped modules and a
  `New group` target/button (the button starts a one-member group from the
  first ungrouped enabled module); members can be added, reordered, moved
  between groups, removed from a group (without disabling the module), or
  ungrouped, and one-member group cards stay visible so they can grow. A group
  keeps remove-member and ungroup controls, saved through the same
  live-reloading settings saver; hovering a group target suppresses the lane
  insertion preview. Every row and palette chip exposes a focusable overflow
  actions menu (Move up/down, Move/Add to zone, Group with, Remove from bar,
  group member reorder/move/remove), and drag handles also accept `Ctrl+Arrow`
  reorder plus `Ctrl+Shift+Arrow` zone moves (or `Alt+Arrow`). Unavailable
  modules keep their row, reason note, remove control, gear, and actions but
  do not drag; their palette chips show the reason and are not draggable while
  remaining click/keyboard addable. Availability is display metadata only and
  never filters rows, members, or configured groups. Every row keeps its
  options gear; opening it shows a right-edge inspector over a modal scrim,
  and the module page keeps its scroll position and width. The page caps its
  content width at 1120 logical pixels and paints a scrollbar at 900×600 and
  other window sizes; the inspector scrolls independently.
- Every settings control is keyboard-operable: Tab moves focus, Enter or
  Space activates buttons, chips, toggles, and navigation rows, and sliders
  step along their scale with the arrow keys. A focused control paints the
  accent ring; selected chips and enabled toggles switch to a contrasting
  ring. Opening the options inspector moves focus into it, keeps Tab inside,
  hides the shell from assistive technology, closes on Escape, and returns
  focus to the gear that opened it. Switching sections returns the page to
  the top.
- The workspace rail mirrors the compositor: each strip shows the numbered
  workspaces the compositor places on its output, in id order, and pressing
  a pip focuses it. Placement, persistence, and the main display belong to
  the compositor. On Hyprland, pin and keep a range with workspace rules,
  e.g. `workspace = 1, monitor:HDMI-A-1, persistent:true`. The retired
  `workspaces` counts, per-output lengths, and display order are ignored on
  decode; the section now holds only the pip look:
  `workspaces.pip_style` (`number`, `dot`, `roman`, `image`, default
  `number`), `workspaces.image_source` (one browsed file for every pip),
  `workspaces.image_by_workspace` (workspace name to file; an entry whose
  workspace no longer exists is ignored), and
  `workspaces.tint_svg` (bool; recolor SVG artwork with the accent).
- `apps.pins` (ordered list) — pinned launchers, each storing its
  `desktop_id`, a cached `name` and `icon`, and its `wm_class`. A pin stays
  readable when its desktop file disappears; clicking it launches the app or
  focuses an open window. The Apps options inspector adds, removes, and
  reorders pins and searches installed desktop entries by name or desktop id.
- `clock.format` (`locale`, `24h`, or `12h`, default `locale`) — force the
  clock's hour cycle instead of following the locale's preference;
  `clock.show_date` (bool, default `true`), `clock.show_seconds` (bool;
  the clock then ticks every second instead of once a minute), and
  `clock.date_style` (`short`, `long`, or `weekday`, default `short`). On a
  left or right strip the bar hides the date and seconds regardless of these
  keys; the settings inspector disables both toggles and says why.
- Measurement metric pills paint a Lucide glyph in their caption slot
  (`metric_icons.dart`); generic captions are glyph-only, configured device or
  custom captions add text beside the glyph, and tooltips and semantics always
  retain the full readable label. Network and battery glyphs reflect their
  current state; clock and workspaces keep their text/rail presentation.
- `cpu.warn` / `cpu.critical` and `gpu.warn` / `gpu.critical` (number 0–1,
  defaults `0.85` / `0.95`) — tint the load percent when it crosses each
  level; `warn` must stay below `critical`.
- `cpu.warn_color` / `cpu.critical_color` and the `gpu.*` pair (`#RRGGBB`,
  optional) — override the default warning and danger tints; the settings
  application picks them on the same color wheel as the accent.
- `cpu.caption_source` / `gpu.caption_source` (`generic`, `device`, or
  `custom`, default `generic`) — `generic` paints the Lucide glyph, `device`
  adds the queried device name (horizontal strips; GPU vendor tags stay
  textual), and `custom` adds the typed `caption_prefix` beside the glyph.
- `cpu.sparkline` / `gpu.sparkline` (bool, default `true`) — hide the
  recent-history sparkline.
- `cpu.show_load_average` (bool, default `true`) — append normalized
  1/5/15-minute load averages and the online core count to the CPU tooltip.
- `ram.warn` / `ram.critical` (number 0–1, defaults `0.85` / `0.95`) — tint
  the used-memory percent when it crosses each level; `warn` must stay below
  `critical`.
- `ram.warn_color` / `ram.critical_color` (`#RRGGBB`, optional) — override
  the default warning and danger tints.
- `ram.caption_source` (`generic` or `custom`, default `generic`) and
  `ram.caption_prefix` — `generic` paints the Lucide glyph, `custom` adds the
  typed prefix beside it; the tooltip keeps the `RAM` label. RAM has no
  device-name source. The hover tooltip adds swap used, total, and percentage
  when the kernel publishes a swap area.
- `ram.sparkline` (bool, default `true`) — hide the recent-history sparkline.
- `ram` is enabled in the default module list; a document that explicitly
  lists `modules` keeps that list, so an existing setup only gains the pill
  when its list includes `ram`.
- `vram.warn` / `vram.critical` (number 0–1, defaults `0.85` / `0.95`) — tint
  the dedicated-memory percent when it crosses each level; `warn` must stay
  below `critical`.
- `vram.warn_color` / `vram.critical_color` (`#RRGGBB`, optional) — override
  the default warning and danger tints.
- `vram.caption_source` (`generic`, `device`, or `custom`, default `generic`)
  and `vram.caption_prefix` — `generic` paints the Lucide glyph, `device`
  adds its queried device name (NVIDIA, horizontal strips), and `custom` adds
  the typed prefix beside the glyph; the tooltip keeps the `VRAM`/`VRAM<n>`
  label.
- `vram.sparkline` (bool, default `true`) — hide the recent-history sparkline.
- `vram` is enabled in the default module list and renders only on GPUs that
  publish dedicated memory; existing explicit `modules` lists keep their
  contents.
- `temperature.warn` / `temperature.critical` (number of °C, defaults `80` /
  `95`) — tint the reading when it crosses each level; `warn` must stay below
  `critical`.
- `temperature.warn_color` / `temperature.critical_color` (`#RRGGBB`,
  optional) — override the default warning and danger tints.
- `temperature.caption_source` (`generic` or `custom`, default `generic`) and
  `temperature.caption_prefix` — `generic` paints the Lucide thermometer
  glyph, while `custom` adds the typed prefix beside it; the tooltip keeps
  the `CPU` (CPU sensor) or `TEMP` (fallback) label.
- `temperature.sparkline` (bool, default `true`) — hide the recent-history
  sparkline.
- `temperature` is enabled in the default module list and hides when no hwmon
  sensor is readable.
- `disk.path` (absolute mount path, default `/`) — the mount sampled with
  `statvfs` every 30 s on a worker isolate. The settings field accepts
  absolute paths only, reverts invalid or empty text when it loses focus, and
  its reset control restores `/`.
- `disk.warn` / `disk.critical` (number 0–1, defaults `0.80` / `0.95`) — tint
  the used fraction when it crosses each level; `warn` must stay below
  `critical`.
- `disk.warn_color` / `disk.critical_color` (`#RRGGBB`, optional) — override
  the default warning and danger tints.
- `disk.caption_source` (`generic` or `custom`, default `generic`) and
  `disk.caption_prefix` — `generic` paints the Lucide hard-drive glyph, while
  `custom` adds the typed prefix beside it. The hover tooltip carries the
  `DISK` label plus used, total, and free in IEC units.
- `disk` is enabled in the default module list and has no sparkline or
  history; it hides when the mount is missing or unreadable.
- `keyboard_layout` has no options. It auto-detects Hyprland, Sway, or niri,
  reads the main or first keyboard through that compositor's input listing,
  follows its layout events without polling, and hides without a supported
  backend. It is enabled in the default module list.
- `brightness` has no options. It reads the preferred readable
  `/sys/class/backlight` device at 1 Hz, pauses with the seat, and hides when
  no backlight is readable. It is enabled in the default module list.
- `network.interface` (Linux interface name, optional) — pin one interface,
  including a virtual one, instead of auto-selecting the active physical
  interface. Auto mode ignores loopback and interfaces without a
  `/sys/class/net/<if>/device` link, so tunnels and container veths are never
  sampled or summed. The settings field rejects an invalid Linux name while
  typing, reverts it on focus loss, and its reset control restores auto.
  `network.show_rates` (bool, default `true`) — show the compact
  receive/transmit rates on the pill; the hover tooltip always keeps them.
  `network` is enabled in the default module list and hides only when no
  physical or pinned interface exists. When NetworkManager or iwd owns the
  system bus, its identity and connectivity metadata enriches the pill and
  tooltip; otherwise the kernel link/route reading remains the fallback.
- `battery.warn` / `battery.critical` (int 1–100, defaults `20` / `10`) —
  select the battery glyph's normal, low, or warning state and tint the
  percent while discharging; charging always paints the charging glyph;
  `critical` must stay below `warn`. The hover tooltip adds the kernel charge
  state and a minute-rounded time to empty or full when the battery publishes
  usable power/current counters.
- `media.mode` (`full`, `semi`, or `compact`, default `semi`) — full shows
  the equalizer, now-playing text, and transport keys; semi the equalizer
  and keys; compact only the keys. Right-clicking the pill cycles the modes
  and saves the choice, so the document and an open settings window follow
  it. `media.bars` (3–12, default 4) sets how many bars the equalizer mark
  paints from the default sink's band levels, and `media.volume_step`
  (1–25, default 5) sets the percent each wheel notch over the volume
  readout moves the sink. `media.volume_osd` (bool, default `true`) shows a
  non-modal click-through overlay with a centered accent-colored sink glyph,
  percentage, optional mute label, and accent-filled level track whenever the
  default sink level or mute changes; it auto-hides after about 1.5 s.
  `media.auto_hide` (bool, default `true`) hides the media pill while no
  player is playing or paused; when `false` the pill stays visible in an idle
  state with disabled controls, resting equalizer or music glyph, localized
  "Nothing playing" text in full mode, and the live sink volume readout. The
  OSD exists only while the media module is configured and reuses that
  module's sink watcher — no second volume watcher. The shared watcher is
  reference-counted across media blocs, so a provider swap cannot stop a live
  replacement and a new handle replays the latest reading.
- `opencode.meter` (`rolling`, `weekly`, or `monthly`, default `rolling`) —
  which OpenCode Go allowance window the pill headlines; the hover label
  always carries all three. `opencode.show_cost` (bool, default `true`) —
  append the newest session's cost to the headline. The module reads the
  running server's state document (`$XDG_STATE_HOME/opencode/service.json`)
  and polls the usage limits and newest session once a minute while it is
  configured; a stopped server hides the pill. Clicking the pill launches
  the `opencode-usage` companion window (found in the XDG bin directory,
  `~/.local/bin`, `/usr/local/bin`, `/usr/bin`, or `PATH`), falling back to
  the workspace console URL when it is not installed.
- `weather.location` (city/place string, optional) — a wttr.in location query
  (for example `Tokyo` or `New York,US`), URL-encoded into the request path;
  absent or empty asks wttr.in to resolve the caller's location by IP. The
  settings field trims whitespace and treats an empty value as automatic; its
  reset control clears back to automatic.
- `weather.units` (`celsius` or `fahrenheit`, default `celsius`) — selects the
  temperature scale and wind unit (`km/h` with Celsius, `mph` with
  Fahrenheit). The pill shows the rounded temperature with the degree sign
  (`12°`), while the tooltip, semantics, and forecast panel carry the full
  unit (`12°C` or `54°F`); forecast highs and lows use the same selected
  scale. Units only affect presentation; the sample keeps both scales so
  switching does not refetch.
- `weather` is included in the default module list and trails the strip. It
  fetches wttr.in `format=j1` over HTTPS every 15 minutes with a
  `trickster/<version>` User-Agent; the first periodic tick aligns to the
  wall-clock quarter-hour and the timer pauses while the seat idles. A failed
  fetch hides the pill and nothing is cached to disk. Clicking the pill opens
  the in-bar forecast overlay offset from the triggering strip's inner edge by
  the strip's thickness with current conditions plus the three-day forecast
  (localized weekday/date, condition icon, high/low in the configured units,
  condition, chance of rain, sunrise/sunset when present); outside tap or
  Escape dismisses it. Tapping the weather pill only opens this forecast
  overlay and never launches a browser.
  Encoded defaults omit `location` and `units`; a non-object `weather` block,
  non-string `location`, or unknown unit rejects the document.
- The retired `meter` object (shared caption source and sparkline) is read
  once as a fallback for `cpu` and `gpu` and never written again.


## Bar menu

Right-clicking an empty part of the strip opens a small panel anchored at
that edge. Its **Trickster Settings** entry launches the same executable as a
separate `--settings` process and detaches it, so the bar keeps running. That
process registers as the single settings application: if a settings window is
already open, the new launch presents it and exits instead of starting a second
engine. When the bar has an outputs override (`--config PATH`,
`TRICKSTER_OUTPUT_CONFIG`, or `session.conf`), the menu forwards that resolved
path, so the settings window edits the same `outputs.conf` the bar read.

Pills keep their own secondary-click behavior: media cycles its mode, tray
icons open their D-Bus menu, and a press that lands on a module never reaches
the bar menu. Only one overlay is open at a time: opening a tray menu,
calendar, volume slider, or bar menu dismisses the previous one. Escape or a
press outside the panel closes it.


## Live reload

The bar watches the settings root and, when the outputs override's parent is a different directory, that parent too; the settings window watches the same roots. A 200ms debounce coalesces bursts. A normalized exact filter admits only the resolved `settings.json` and `outputs.conf` paths, including an atomic rename's destination, so `.tmp`/`.prev` neighbours and unrelated files never reload. A settings save sent over the control socket applies immediately through the bar's reload path, so a custom outputs path takes effect even before its file event; watchers still cover file fallback and hand edits.

- **Hot keys** — accent, module list/order, clock format, thresholds. Providers rebuild; surfaces untouched.
- **Disruptive keys** — edge, layer, exclusive size, output set. Only the affected layer surface is destroyed and recreated.

<Warning>
An invalid file keeps the last-good state and logs the error; an outputs document recovered from `.prev` applies the snapshot with a logged warning, and `--check` still fails that live file. The bar never crashes on config.
</Warning>
