# Trickster configuration

Domain knowledge subordinate to `AGENTS.md` and `.llm/workflow.md` (see
`AGENTS.md` → Instruction precedence); on a conflict the higher document wins
and this file is corrected.

Status words: **Current** is verified in the tree; **Gap** is tracked in
`.llm/suggestions.md`; **Aspiration** is not shipped behavior.

## Precedence

**Current.** Files use Denial-style `KEY=VALUE` with `#` comments.

For the `outputs.conf` document, every process resolves the same path in this
order:

1. `--config PATH` on the command line.
2. `TRICKSTER_OUTPUT_CONFIG` in the process environment.
3. `TRICKSTER_OUTPUT_CONFIG` in `/etc/trickster/session.conf`.
4. `$XDG_CONFIG_HOME/trickster/outputs.conf`.

`Bootstrap.resolvePaths` performs that resolution once; the bar, the settings
application, and the bar menu's settings launch use the same result. An
injected `ConfigPaths` (tests, embedders) wins over every source. Paths are
normalized to absolute form with `.`/`..` collapsed and duplicate separators
removed; symbolic links are deliberately not resolved, so the watched
directory's spelling and the configured path compare equal. A custom outputs
parent reached through a different link spelling remains a watcher gap (see
`.llm/suggestions.md`). A relative override and its canonical spelling name the
same document.

The remaining `TRICKSTER_*` keys come from `/etc/trickster/session.conf` and
the process environment, which overrides the file per key. `--edge SIDE`
overrides only the strip side for one run: it applies to every effective bar
(and reactivates a hidden bar at the default thickness). `--check` parses
strictly; normal startup keeps last-good state and logs.

The settings document path is always
`$XDG_CONFIG_HOME/trickster/settings.json`; no override moves it.

## `/etc/trickster/session.conf`

| Key | Values | Default |
| --- | --- | --- |
| `TRICKSTER_LAYER` | `background`, `bottom`, `top`, `overlay` | `top` |
| `TRICKSTER_NAMESPACE` | layer-shell namespace string | `trickster` |
| `TRICKSTER_KEYBOARD` | `none`, `exclusive`, `on_demand` | `on_demand` |
| `TRICKSTER_ACCENT` | `#RRGGBB` machine accent override | unset |
| `TRICKSTER_OUTPUT_CONFIG` | path to an `outputs.conf` | XDG default |

An invalid `session.conf` is ignored with a log line and defaults are used.

## Runtime log

**Current.** The bar and the settings process share one append-only runtime
log. `TRICKSTER_LOG_FILE` in the process environment selects the file; it is
not read from `session.conf` and has no CLI flag. Otherwise the path is
`$XDG_STATE_HOME/trickster/trickster.log`, falling back to
`$HOME/.local/state/trickster/trickster.log`. If that file cannot be written,
the logger falls back to `$XDG_RUNTIME_DIR/trickster.log`, then
`$TMPDIR|/tmp/trickster.log`, then stderr; a failed write still reaches
stderr. Each file caps at 1 MiB and rotates to a single `.1` backup before an
append that would cross the cap. Records are UTC-stamped and tagged `[bar]`,
`[settings]`, or `[native]`, and the first INFO line at startup names the
chosen path.

## `$XDG_CONFIG_HOME/trickster/outputs.conf`

Denial's `system_bar=` grammar, verbatim:

```text
system_bar=top,32
system_bar=bottom,40,eDP-1
system_bar=hidden
```

- First value: side (`top`, `bottom`, `left`, `right`, `hidden`).
- Optional second value: thickness in logical pixels; must be finite,
  positive, and at most 512 (`OutputsConfig.maxThickness`). The bound applies
  to every value that arrives through the file, so the raw layer-shell request
  is at most 512; `stripWithin`'s separate half-output clamp is preview/test
  geometry and has no production caller yet.
- Remaining values: connector names. Names are trimmed, deduplicated by first
  occurrence, and must not be empty. An empty list means every output.
- `hidden` forces thickness 0 and releases the exclusive zone; the strip is
  unmapped and the grammar carries no connector selection. The settings page
  clears its connector selection on entering hidden, and leaving hidden starts
  from the default thickness with every output selected.
- The settings page cannot express "no outputs": when exactly one selected
  connector matches a reported output, its row locks on, the toggle and
  semantics action are disabled, and a localized note explains why. The
  all-outputs reset and hidden behavior are unchanged.
- Unknown keys are ignored. A malformed line, including a non-finite,
  non-positive, oversized, or empty-connector value, is a `FormatException`.
- The per-user file is seeded once from `/etc/trickster/outputs.conf` (or the
  built-in template) and never overwritten after that. A valid
  `outputs.conf.prev` already counts as a recoverable document: seeding leaves
  a missing live file alone instead of shadowing the snapshot with defaults.
  An unwritable config directory is logged and the bar continues with what it
  can read.
- A settings write merges only the `system_bar=` line: comments and unrelated
  keys survive byte-for-byte, the first existing line is replaced (duplicates
  collapse), or one is inserted. Writes are atomic through a unique temp file
  and rename; the previous valid document is snapshotted to
  `outputs.conf.prev` (one snapshot, no history), and reads fall through the
  live file to `.prev` to defaults, so a torn live file never resets placement
  while a good snapshot exists. An invalid document is rejected before either
  file changes.
- Normal startup reads the live document first. A missing, unreadable, empty,
  corrupt, or placement-less live file recovers the same `.prev` snapshot the
  settings transport reads. When an invalid or placement-less live document
  forced the recovery, the bar applies the snapshot and logs a warning;
  `--check` fails the live document separately while the bar still runs the
  recovered placement.
- A placement-less live file — the shipped comments-only seed, or comments plus
  unrelated keys — is never a torn write: with a valid `.prev` it recovers with
  that warning, and with no snapshot it means canonical defaults without an
  error. Only an empty or corrupt live document reports an error when no usable
  snapshot exists.
- With neither a usable live document nor a usable snapshot, startup uses the
  canonical defaults and never crashes. A live document that parses, including
  a rollback to a lower band, wins over any snapshot.
- `--edge SIDE` also reactivates a hidden document: the side changes and a zero
  thickness becomes the default 32, so a one-shot edge override cannot leave an
  inactive bar. With `settings.json` defining `bars`, the override applies to
  every effective bar's side the same way.
- The settings application still prefers the bar's control socket. A
  server-side rejection (`OutputsRequestException`) is surfaced on the
  displays page while the socket stays in use; only a `ControlSocketException`
  (genuine transport loss) flips permanently to the file.
- Strip math ports Denial's `display_layout.dart`; the work area becomes the
  layer-shell exclusive zone. `stripWithin`'s half-output clamp has no
  production caller; the 512 file bound is what limits the live request.

## `$XDG_CONFIG_HOME/trickster/settings.json`

**Current.** A versioned JSON document owned by the bar. The bar and the
settings application address it, and the resolved outputs document, through
the same `ConfigPaths`; neither process reconstructs a default path. `revision`
must be a positive integer; the bar and settings application share one revision
line.
Unknown keys are ignored. Retired workspace counts, per-output overrides, and
display order are ignored on decode because workspace placement belongs to the
compositor.

The document carries:

- `bars`: optional ordered list of independent bar definitions, each
  `{id, side, thickness, connectors, modules, module_placement,
  module_groups}`. `id` must be a non-empty string and unique within the list;
  `side` and `connectors` follow the `outputs.conf` grammar; `thickness` is
  normalized through `OutputsConfig.normalizeThickness`; a non-list value, a
  malformed entry, or an invalid/duplicate id throws `FormatException`. Once
  `bars` is present it is canonical and `outputs.conf` placement is ignored
  for strips (the outputs document remains for `--check`, legacy documents,
  and hand edits). `bars: []` is valid and means no strips. When `bars` is
  absent, one legacy bar with id `default` is synthesized from the
  `outputs.conf` side/thickness/connectors plus the top-level `modules`,
  `module_placement`, and `module_groups`; those top-level keys remain encoded
  unchanged for compatibility, while module options (thresholds, formats)
  stay global on the document.
- `modules`: the configured module names, in strip order. Must be a list of
  strings: a missing key defaults to `knownModules`, an empty list stays
  empty, and a non-list value or a non-string entry throws `FormatException`
  instead of silently defaulting. Duplicates keep their first occurrence;
  unknown names stay in the document but render and start nothing. `apps` is
  the single unifying module for system-tray items, pinned launchers, and
  running windows; `tray` is retired from the catalog. Legacy documents
  listing `tray` migrate on decode: if `apps` is absent it takes the tray
  position, and if both appear `apps` stays once and `tray` is dropped.
  Canonical writes never contain `tray`.
- `module_placement`: leading/center/trailing zone per module. Defaults: Apps
  leads, workspaces center, rest trailing. A legacy `tray` entry is dropped
  and maps to `apps` only when `apps` has no explicit placement; invalid zone
  values still reject the document.
- `module_groups`: optional list of module-name lists rendering as shared
  pills. Decode is strict on shape and accepts known module names only;
  duplicates and a module repeated across groups keep the first occurrence,
  and empty groups are dropped while one-member groups are kept so the
  settings page can hold a newly created group open for its next drop.
  Canonical writes omit the key when empty. Members keep stored order;
  disabled members are omitted at render time and a group below two enabled
  members renders as ordinary modules. A group takes the zone of its first
  enabled member and the strip slot of its earliest enabled member in
  `modules`; visible members share one card with a crossed-crescent divider
  between adjacent visible members only. The settings Modules page edits one
  bar at a time through a top-level two-tab bar (`Modules` | `Groups`) and a
  bar selector chip per effective bar (remembered in `ModulesBloc`, default
  first bar). `Modules` has one shared palette listing every known module as
  a chip (dimmed/marked when enabled on the selected bar; unavailable chips
  carry a warning badge and are non-draggable) above Leading/Center/Trailing
  lanes. Dragging from the palette into a lane enables the module on the
  selected bar at the drop position (a module may be enabled on several bars
  independently); dragging a row or group member chip back to the palette or
  using the row's remove control disables it on that bar; rows reorder and
  move across zones, drop onto another row or group card to group, and group
  member chips drag out to a lane or to another group card. `Groups` lists
  every configured group of the selected bar unconditionally (even when every
  member is disabled or unavailable, with availability/disabled badges) plus
  the enabled ungrouped modules as the `Not in a group` palette; drag or use
  the member/palette overflow actions to add, move, remove, reorder, create
  (`New group` target/button), and dissolve groups. Availability is display
  metadata only: it never filters rows, group members, or configured groups,
  and unavailable palette chips remain keyboard/click addable. Every action is
  keyboard reachable (focusable overflow menus and drag-handle shortcuts) and
  hovering a group target suppresses the lane preview. Changes save through
  the shared settings saver and live-reload in the bar.
- `apps.pins`: the ordered pinned-launcher list, each entry
  `{desktop_id, name, icon, wm_class}`. The cached name and icon keep a pin
  readable when its desktop file disappears, and the settings pin editor
  writes the same list;
- `accent`, `accent_source`, `accent_wallpaper_pick`;
- `display_appearance`: per-connector appearance overrides; an unplugged
  connector that still owns one keeps its own chip beside the live outputs, so
  the stale entry stays selectable and resettable without the monitor
  attached;
- `appearance`, `workspaces`, `apps`, `cpu`, `ram`, `temperature`, `disk`,
  `clock`, `battery`, `network`, `gpu`, `vram`, `media`, `opencode`, `weather`:
  nested module options. Measurement metric pills paint a Lucide glyph in the
  caption slot for generic captions; configured device/custom captions add text beside
  it, and tooltips/semantics keep the full readable label; clock and workspaces
  keep their text/rail presentation;
- `appearance.accent_image`: trimmed string path or null. When set while the
  wallpaper source is active, every output samples that image through the
  bounded reader/thumbnailer path and `WallpaperAccentBloc` skips the cache
  watcher and grim; clearing returns to the wallpaper/screenshot path.
  Animated GIFs decode their first frame. Candidates come from the same
  deterministic RGB k-means palette scored by vibrancy and contrast, strongest
  first.
- `appearance.popup_opacity`: number 0–1, default `1` — opacity of the calendar
  and weather forecast panel fills, applied by `overlayPanelDecoration`. The
  fill is the accent `cardFill()` with alpha equal to the value (`0` fully
  transparent, `1` fully opaque), replacing the hosted-blur glass gradient;
  border, radius, and shadow stay unchanged, and the volume slider/OSD keep
  their glass look. Decode is strict
  (`settings.appearance.popup_opacity must be a number`), out-of-range values
  clamp to 0–1, and the Appearance page offers a percentage slider with reset
  to 100%.
- `media.volume_osd`: bool, default `true` — show the click-through volume
  overlay on default-sink level or mute changes. It is wired only while the
  media module is configured and reuses that module's `SinkVolumeBloc`; no
  second sink watcher is created. The card is a centered column with an
  accent-colored glyph, percentage, optional muted label, and accent-filled
  level track. Production `PipeWireVolume` handles share one reference-counted
  process-wide core (native start on 0→1, stop on 1→0, latest reading
  replayed), so a media-provider swap cannot stop or clear a live watcher;
- `media.auto_hide`: bool, default `true` — hide the media pill while no
  player is playing or paused. When `false` the pill stays visible in an idle
  state (disabled transport controls, resting equalizer or music glyph,
  localized "Nothing playing" text in full mode, and the live sink volume
  readout). The key is always written with the other media options and decode
  is strict (`settings.media.auto_hide must be a boolean`);
- `weather.location` (trimmed city/place string or null) and `weather.units`
  (`celsius` or `fahrenheit`, default `celsius`). Absent defaults are omitted
  from the encoded `weather` object; decode is strict (non-object block,
  non-string location, or unknown unit throws `FormatException`; an
  empty/whitespace location normalizes to null). `weather` is in
  `knownModules` with the default trailing zone: an omitted `modules` list
  includes it, while an explicit existing list keeps its contents. Changing
  location recycles `WeatherBloc`; units select which stored scale the pill
  and forecast panel paint without refetching. Clicking the weather pill opens
  the in-bar forecast overlay (retained `weatherForecast` menu surface,
  offset from the triggering strip by the strip's thickness, dismissed by
  outside tap or Escape) showing
  the current place, condition, and temperature plus the wttr.in three-day
  forecast (localized weekday/date, condition icon, high/low in the configured
  units, condition, chance of rain, sunrise/sunset when present). The open
  panel reads live `WeatherBloc`/`SettingsBloc` state so the 15-minute refresh
  and unit changes update it in place. Tapping the weather pill only opens
  this forecast overlay and never launches a browser.
- `locale`: `en` or `zh`; null follows the system.

**Multi-bar editing.** The settings Displays page lists every effective bar as
its own card and manages the canonical `bars` list: rename (trimmed non-empty
and unique, with an inline error while the document stays unchanged on an
invalid submission), reorder up/down, remove (allowed down to `bars: []`), and
Add bar (generated id `bar-2`, `bar-3`, … defaulting to top, 32, all outputs).
Each bar keeps its own side chips, thickness slider, hidden handling, output
connectors, and lock note; slider movement keeps the 250 ms preview debounce
per bar while discrete choices save immediately. A document without `bars`
starts from `BarSettings.effectiveBars(outputs)`, and the first edit writes
canonical `bars` (`barsDefined`) through the revision-checked settings save
path; `outputs.conf` is left untouched. Per-bar widget keys carry the
`@barId` suffix. The Modules page edits one effective bar at a time (an empty
note when `bars` is empty), with a top-level two-tab bar (`Modules` |
`Groups`) and a bar selector chip per effective bar; the selection is
remembered in `ModulesBloc` and defaults to the first bar. Below the selector
sit the selected bar's summary and reset control. `Modules` has one shared
module palette listing every known module as a chip (dimmed/marked when
already enabled on the selected bar; unavailable chips show a warning badge
and are non-draggable) above Leading/Center/Trailing lanes. Dragging a palette
chip into a lane enables it on the selected bar at the drop position, while
dragging a row/group member chip back onto the palette or clicking the row's
remove control disables it there; dragging a row reorders it or moves it
across lanes. Dropping a row on another row or a group card groups them;
group member chips drag out to a lane to leave the group, and every group card
keeps remove-member and ungroup controls. `Groups` lists every configured
group of the selected bar unconditionally — even when every member is
disabled or unavailable, shown with availability/disabled badges — plus the
enabled ungrouped modules in a `Not in a group` palette. Drag member chips
between group cards, out to the palette to ungroup, onto another member to
reorder, or drag the palette onto a group/`New group`; the New group button
creates a group from the first ungrouped enabled module, and every member or
palette chip has a focusable overflow menu for keyboard-only add, move,
reorder, remove, and ungroup paths. Rows expose a focusable overflow menu
(Move up/down, Move/Add to zone, Group with, Remove from bar) and drag handles
accept Ctrl/Alt+Arrow plus Ctrl+Shift+Arrow zone moves; unavailable modules
keep their row, availability note, gear, remove control, and actions while
being non-draggable. Module option gears still open the global focus-trapped
inspector (scrim, Escape, focus restored to the originating gear); module
option panels remain global on the document. Availability is display metadata
only: it never hides a row, group member, or configured group. The `default`
bar's module edits mirror the top-level keys for compatibility; edits to other
bars do not. Availability probing uses the union of every bar's configured
modules.

Every write is revision-checked against a fresh read of the live document.
A mismatch is a `SettingsRevisionConflict`; the store adopts the other
writer's revision, the editor reloads that document, and the user retries
deliberately. A draft preview still owns the editor on an external change: the
reload reports the conflict and keeps the edit; the eventual save re-reads and
conflicts instead of replacing the newer document. A successful external
reload clears a prior conflict error. The store never resends a stale
whole-document snapshot and never keeps a document history. A caller's
snapshot carries the revision it was derived from; if that revision is not the
store's adopted revision, the store re-reads and conflicts rather than letting
a first bar persist overwrite what the settings application already wrote.
The settings application starts on the control socket when the bar answers and
otherwise uses the file transport. A server-side rejection
(`ControlServerException`) stays on the socket; it flips to the file only after
the first `ControlSocketException`, including a save after the bar exits, and
the fallback is sticky for the session.

**Persistence.** The file transport keeps the current document plus one
last-good copy. A write takes an advisory lock on `settings.json.lock`, so its
read/check/rename is one critical section across transports and processes;
the lock file is retained, never deleted (deleting it would defeat exclusion).
Production waits for the lock asynchronously; widget tests opt into the sync
lock. A write snapshots the last document known to decode (`_lastGood`) into
`.prev` through a unique `.prev.tmp.<pid>.<time>` file and an atomic rename,
then writes the live document through a unique `.tmp.<pid>.<time>` file and
renames it into place. It never copies the possibly corrupt live file into
`.prev`.

A valid live document always wins, including a deliberate external rollback to
a lower revision. `.prev` and the in-memory last-good copy recover only when
the live document is missing, unreadable, or corrupt; between those two, the
newer revision wins. An unreadable candidate is skipped the same way as an
undecodable one. Normal bootstrap uses this recovery, seeds `.prev`-backed
documents instead of overwriting them, and reports an outputs parse error and
a settings parse error independently; `--check` still validates the live
document itself. A settings document that failed to load is never replaced by
editor defaults: the save re-reads and conflicts against the real revision.
This is current + last-good + one previous snapshot, not a history.

**Editing and close.** Same-frame edits compose onto the pending document in
the settings application, while the same field still collapses to its latest
value. Closing from the in-app close control flushes pending settings and
outputs, rebases edits made while a write was in flight, and drains until
nothing is pending (bounded at 3 s). A titlebar close or Alt+F4 reaches Dart
through `settingsCloseRequested`; the native delete handler holds the window
while Dart flushes and calls `settingsClose`, with a 5 s native fallback so a
dead isolate cannot make the window unclosable. A failed flush still closes.

**Keyboard and focus.** Every settings control is a focusable action target:
Tab traverses, Enter or Space activates buttons, chips, toggles, navigation
rows, and reset controls, and sliders step along their scale with the arrow
keys, clamped exactly like the semantics path. Focus rings use the accent;
selected chips and enabled toggles switch to a contrasting ring so the accent
fill cannot swallow it. The options inspector is modal to pointer input,
keyboard focus, and the semantics tree (a scrim, its own `FocusScope` and
traversal group, and a `BlockSemantics` barrier), closes on Escape or its close
control, and restores focus to the gear that opened it. An output row is one
button in that order: Enter or Space toggles it, the accent ring shows focus,
and its semantics report button, toggled, and enabled state, with the lock note
as the hint when it is the last selected output. A left or right strip
hides the clock date and seconds, so the inspector disables both toggles and
notes why. Switching sections resets the page scroll to the top. These are
window-local behavior; documents, revisions, and persistence are unchanged.

**Module availability.** The settings application probes hardware once and
refreshes when the probe's document inputs change. Disk availability means an
existing path, whether a mount directory or a file inside the mount; network
availability means a physical link or the pinned `network.interface`;
keyboard layout means an available backend with an active layout, matching
`KeyboardLayoutState.hasLayout`, with the running bar's control status
preferred over the process environment. A `disk.path` or `network.interface`
edit schedules one re-probe 250 ms after the preview, and a completed save
re-probes if the last answer still belongs to older inputs. A loader failure
keeps the last good answer, a stale loader answer is dropped, and a fresh
answer never prunes an inspector because of availability: availability is
display metadata only. An enabled unavailable module keeps its lane row, note,
gear, remove control, and overflow actions; a palette chip shows a warning
badge/reason and is not draggable (its keyboard/click add path still works);
group members and the Groups tab show availability badges instead of hiding
members, and configured groups stay visible unconditionally. A drop from the
palette into a lane enables and places the module at the pointer position,
while dropping on a group card is rejected; releases outside a lane leave the
module disabled.

**Gaps.**

- A settings document with an invalid scalar type is an invalid document; if
  neither the live file nor `.prev` decodes and nothing is remembered, normal
  startup falls back to defaults; `--check` still fails it.

## Live reload

**Current.** `dart:io` watchers cover the settings root and, when the outputs
override's parent is a different directory, that parent too. A normalized
exact filter admits only the resolved `settings.json` and `outputs.conf` paths,
including an atomic rename's destination; `.tmp`/`.prev` neighbours and
unrelated files never schedule a reload. Events debounce 200 ms and reload
through the bootstrap path. A watch stream that errors or closes is replaced
after 500 ms, doubling to a 5 s cap; dispose is terminal. `ConfigWatcher.start`
never throws: a directory-creation or watch failure enters the same retry path,
and dispose leaves no subscription, debounce, or restart timer. An invalid file
logs and keeps last-good state; a live document recovered from `.prev` applies
and logs a warning. The other document from the same reload still applies, so
a corrupt `settings.json` does not postpone a valid `outputs.conf` change (or
the reverse). The bar never crashes over config.

- **Hot keys** (accent, module list/order, clock format, thresholds) rebuild
  providers. The settings application watches the same roots and dispatches by
  the event path: a settings save emits only `SettingsAppDocumentChanged` and
  an outputs write only `SettingsAppOutputsChanged`, compared after
  `normalizeConfigPath`, so one save no longer re-reads the other document and
  an outputs-only event no longer raises the "settings changed elsewhere"
  banner over an unsaved settings draft. An unsaved outputs preview still owns
  the displays page until its save lands.
- A settings-app `outputs.write` over the control socket applies immediately
  through the bar's reload path, so an override outside a watched directory
  still takes effect without waiting for a file event; the watcher covers file
  fallback and hand edits.
- **Disruptive keys** (edge, layer, thickness, keyboard, output set) destroy
  and recreate only the affected layer surfaces. Recreates are serialized: a
  disruptive reload that arrives during a recreate replaces the pending config
  and runs once after it, so two quick edits cannot interleave surface
  destroy/configure.
- A settings-only reload does not enumerate outputs: `shouldReconcileOutputs`
  keeps native `outputs()` to the first apply or an outputs document change.

## CLI and control socket

**Current.**

- `trickster --check` validates Wayland, `outputs.conf`, `settings.json`,
  layer-shell, blur capability, idle-notify, and outputs; it exits the process
  because the GTK loop outlives `main`. A live outputs document that needed
  `.prev` recovery still fails the preflight, and the warning names the live
  parse error separately from the recovered placement.
- `trickster --version`, `--config PATH`, `--edge SIDE`.
- `trickster --settings` runs the settings application: separate process,
  separate engine, no strip surfaces. Settings mode registers as
  `org.trickster.settings`; a second launch presents the live window and exits,
  so only one settings engine exists. The bar stays non-unique.
- `tricksterctl status|reload|version` speaks one JSON request/reply line over
  `$XDG_RUNTIME_DIR/trickster/control.sock`.
- The control client times out after 2 s. The server probes a live socket
  before binding and unlinks only a socket it owns.
- The server also serves `settings.read/write` and `outputs.read/write` for the
  settings application.

## Ownership map

| File | Typed owner | Transport |
| --- | --- | --- |
| `session.conf` | `SessionConfig` | read-only at startup |
| `outputs.conf` | `OutputsConfig` | file, or control socket from settings |
| `settings.json` | `BarSettings` | settings store, socket-first/file fallback |
| control socket | `ControlServer` | one JSON line per request |

No second writer and no second revision line. The bar's own writes go through
the same settings transport instance the control socket serves, so its advisory
lock and revision check cover both writers.
