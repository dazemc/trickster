---
title: Modules
description: What each pill does, and how to build a new one.
---

Modules are enabled by name in `settings.json` → `modules` (or per bar in its `bars[].modules`), and the settings application edits them in its Modules page. A name that is not listed renders nothing and starts nothing: no subscriptions, no timers, no D-Bus names.

## Built-in modules

| Name | Pill | Source | Visibility rule |
| --- | --- | --- | --- |
| `clock` | Date caption + time; optional seconds (1 Hz while shown) and date styles; clicking opens a month calendar on an overlay | Local time, minute-aligned timer (per second with seconds shown) | Always renders |
| `cpu` | CPU glyph + sparkline + percent; device or custom captions paint text beside the glyph; hover adds normalized 1/5/15-minute load averages and online core count unless disabled | `/proc/stat` plus `/proc/loadavg`/online CPU count, 1 Hz shared sampler, reused read buffers; pauses while the seat idles | Hidden if unreadable |
| `gpu` | GPU glyph + sparkline + percent per readable card; vendor, device, or custom captions paint text beside the glyph | `/sys/class/drm` `gpu_busy_percent` (amdgpu) or NVML (NVIDIA, worker isolate), 1 Hz shared sampler; pauses while the seat idles | Hidden with no reading |
| `vram` | VRAM glyph + sparkline + percent per GPU with dedicated memory; device or custom captions paint text beside the glyph | `mem_info_vram_used`/`total` (amdgpu) or NVML `nvmlDeviceGetMemoryInfo` on the same 1 Hz shared sampler; pauses while the seat idles | Hidden per GPU with no memory; AMD integrated graphics may expose a BIOS carveout as VRAM; runtime-suspended NVIDIA dGPUs do not appear |
| `ram` | RAM glyph + sparkline + percent; custom captions paint text beside the glyph; hover adds swap used/total and percentage when published | `/proc/meminfo` (`MemTotal`/`MemAvailable`, with the `MemFree + Buffers + Cached + SReclaimable - Shmem` fallback, plus `SwapTotal`/`SwapFree`), 1 Hz sampler with a reused 8 KiB buffer; pauses while the seat idles | Hidden if unreadable |
| `temperature` | Thermometer glyph + Celsius + sparkline; custom captions paint text beside the glyph | `/sys/class/hwmon` `temp*_input`/`temp*_label`/`name`, 1 Hz; prefers `k10temp`/`coretemp`/`zenpower` with `Tctl`/`Tdie`/`Package`, otherwise the hottest readable sensor; pauses while the seat idles | Hidden when no sensor is readable |
| `disk` | Hard-drive glyph + used percent; custom captions paint text beside the glyph; tooltip carries IEC used/total/free | One configured mount path over `statvfs` in a worker isolate, 30 s; pauses while the seat idles | Hidden when the mount is missing or unreadable |
| `keyboard_layout` | Keyboard glyph + active layout; full caption and layout set in the tooltip | Hyprland `j/devices`/`.socket2.sock`, Sway `get_inputs`/`input` events, or niri keyboard events, auto-detected; coalesced re-query and capped reconnect; no polling and no idle pause | Hidden without a Hyprland, Sway, or niri backend or a readable keyboard |
| `brightness` | Sun glyph + driver percentage; tooltip names the backlight device | Preferred readable device under `/sys/class/backlight`, 1 Hz sampler; pauses while the seat idles; zero is a valid reading | Hidden with no readable backlight |
| `battery` | State-aware battery glyph (charging, low, or warning) + percent; tooltip adds the kernel state and time to empty/full when the counters allow an estimate | sysfs `power_supply`, 5 s sampler; `energy_now`/`power_now` or `charge_now`/`current_now` feed a minute-rounded estimate | Hidden with no `BAT*` device |
| `network` | State-aware network glyph (Wi-Fi signal steps, Ethernet port, limited warning, disconnected/unplugged) + SSID for an associated Wi-Fi link + compact ↓/↑ rates; hover adds the state label, signal, band, interface, link, Ethernet speed, and lifetime totals | One selected interface: `/sys/class/net` identity/medium, IPv4/IPv6 default routes, `/proc/net/dev` counters at 1 Hz; NetworkManager or iwd D-Bus signals add SSID, signal, band, and connectivity state, with kernel-only fallback; pauses counters while the seat idles | Hidden only when no physical or pinned interface exists |
| `workspaces` | Pip rail with a deforming lens; number, dot, Roman, or browsed image pips with active, occupied, and empty states | Sway/Hyprland/niri IPC sockets, auto-detected | Always renders when listed |
| `apps` | The single unifying module: system-tray icons, one twin-crescent divider, then one apps segment with pinned launcher icons in config order and unpinned running windows; the divider appears only when tray and apps are both non-empty. Every running app cell shows a tapered accent-colored crescent moon wrapping outside its icon with a clear ~2 px gap: running pins wrap the bottom (thickest at bottom center, pointed tips up the sides), unpinned running windows wrap the right side (thickest at right middle, pointed tips top and bottom), and tray items wrap the top (thickest at top center, pointed tips down the sides). Hovering any app or tray icon pops a 2x copy (150 ms ease-out) above the card and siblings without shifting layout; the divider is a crossed twin-crescent X. Left-click launches an idle pin, focuses a running pin's window, or focuses a running window; right-click opens Launch/Unpin for a pin, Close/Send to workspace/Pin to bar for a window, or the D-Bus menu for a tray item with an appended Trickster pin/unpin footer when the tray item matches an installed app or pin (an app with no D-Bus menu keeps the native context menu; Settings → Modules → Apps remains the pin editor). A pinned app's windows are not duplicated as running icons; a tray item representing an app wins over duplicate pins and windows | StatusNotifier watcher (SNI) and `com.canonical.dbusmenu` for tray items, desktop entries from the XDG `applications` roots, and the same Sway/Hyprland/niri IPC backends as `workspaces`; event-driven | Hidden when there are no tray items, no pins, and no running windows (or when every app entry is represented by a tray item) |
| `media` | Live equalizer mark (band levels from the sink monitor; bar count configurable) or music glyph when the equalizer is hidden, now-playing text, transport keys, and the sink volume readout (level glyph, accent while muted, wheel to step, click for a slider) in full/semi/compact modes; left-click controls, right-click cycles and saves. Sink volume or mute changes after the first reading also show an automatic click-through volume OSD as a centered column with accent-colored glyph, percentage, optional muted label, and accent-filled level track (auto-hide ~1.5 s), toggleable with `media.volume_osd`. With `media.auto_hide` set to `false`, the pill stays visible while idle: controls are disabled, the equalizer rests or the compact music glyph shows, full mode displays localized "Nothing playing" text, and the volume readout stays live | MPRIS (`org.mpris.MediaPlayer2.*`) and the default sink (monitor and volume), event-driven; the OSD reuses the same reference-counted sink watcher and exists only while `media` is configured | Hidden with no playing or paused player while `media.auto_hide` is `true` (default); stays visible in its idle state when `false` |
| `opencode` | Terminal glyph + remaining percent for the selected OpenCode Go allowance window (rolling, weekly, or monthly); the newest session's cost joins the headline, and hovering lists all three windows, reset times, and session tokens | OpenCode's local server (`$XDG_STATE_HOME/opencode/service.json` for URL and password), `/api/experimental/usage/limits` plus the newest session, 60 s poll only while configured | Hidden with no running server or no signed-in workspace |
| `weather` | Condition glyph (mapped from the wttr.in weather code) + compact temperature (`12°`; the unit lives in the tooltip and semantics); hover adds the resolved place, condition, full `°C`/`°F` reading, feels-like, humidity, and wind speed/direction; clicking opens the in-bar forecast overlay offset from the triggering strip by the strip's thickness, showing current conditions plus the three-day forecast (localized weekday/date, condition icon, high/low in the configured units, condition, chance of rain, sunrise/sunset when present); outside tap or Escape dismisses; an Open wttr.in action opens the forecast page | wttr.in JSON (`https://wttr.in/<city>?format=j1`, or `https://wttr.in/?format=j1` for automatic IP-based location) with a `trickster/<version>` User-Agent, 15 min refresh aligned to the wall-clock quarter-hour, paused while the seat idles | Hidden while unavailable (fetch failure, timeout, non-200, malformed response) or when the selected unit's temperature is missing |

Measurement metric pills paint a Lucide glyph in their caption slot (`metric_icons.dart`): generic captions are glyph-only, configured device or custom captions keep their text beside the glyph, and tooltips and semantics retain the full readable label. Network and battery glyphs reflect their current state. Clock and workspaces keep their date/time and pip-rail presentation without a caption glyph.

Clicking the `opencode` pill opens the companion
[opencode-usage](https://github.com/dazemc/opencode-usage) window. When that
app is not installed, the click opens the workspace's OpenCode console URL
instead.

The `weather` module fetches wttr.in's `format=j1` JSON over HTTPS with a plain
`trickster/<version>` User-Agent. With no `weather.location`, the endpoint is
`https://wttr.in/?format=j1` and wttr.in resolves the caller's location by IP; a
configured city is URL-encoded into the path (`https://wttr.in/<city>?format=j1`).
The first periodic tick aligns to the 15-minute wall-clock boundary after the
immediate start/resume sample, and the timer pauses while the seat is idle. A
failed fetch (HTTP error, timeout, malformed document, or missing current
condition) emits an unavailable sample that hides the pill instead of showing
stale weather; nothing is cached to disk. The pill paints the condition's Lucide
glyph plus the selected scale's rounded temperature (`12°`); the hover tooltip
and semantics carry the full unit (`°C`/`°F`), the wttr.in-resolved place,
condition, feels-like, humidity, and wind (`km/h` with Celsius, `mph` with
Fahrenheit).

Clicking the pill opens the forecast overlay on a retained `weatherForecast`
overlay surface instead of a browser: a fullscreen transparent panel offset
from the triggering strip's inner border by the strip's thickness,
keyboard-focusable and dismissed by Escape or an outside tap. It reads live
`WeatherBloc` and `SettingsBloc` state, so the 15-minute refresh, unit changes,
and location changes update an open panel in place. The header shows the
resolved place, current condition
icon and text, and full temperature; beneath it three equal columns placed side
by side show the localized weekday/date, the condition's Lucide glyph, high/low
in the configured units (`°`), condition text, maximum chance of rain, and
sunrise/sunset when present. Missing forecast
sections are omitted rather than invented; if the live sample becomes
unavailable the panel stays open with a Weather unavailable message until
dismissed. Screen readers receive a summary label for the panel and header,
one combined label per day, and a button label for the secondary Open wttr.in
action, which still opens `https://wttr.in/<city>` (or `https://wttr.in/` for
automatic location) through `xdg-open`. The forecast rides the same wttr.in
`format=j1` response as the current condition; no extra request is made.
`weather.location` and `weather.units` live in the global module options;
changing the location recycles the module's sampler, while changing units only
relabels the existing sample and forecast.

By default the Apps module leads the strip, the workspace rail is centered, and the remaining modules trail. `module_placement` moves any module between the leading, center, and trailing zones.

`module_groups` combines any two or more enabled modules into one shared pill, with the same crossed-crescent divider between adjacent visible members that separates the tray and apps segments (and no divider at the ends). A group takes its first enabled member's zone and its earliest enabled member's position in `modules`; members render in stored order, and disabled or currently empty members disappear without leaving a gap or divider. A group left with fewer than two visible members renders as ordinary ungrouped modules. Settings → Modules edits one effective bar at a time through a top-level two-tab bar (`Modules` | `Groups`) and a bar selector chip per bar. `Modules` shows a shared palette of every known module above Leading/Center/Trailing lanes: dragging a palette chip into a lane enables it on that bar at the drop position, dragging a row or group member chip back to the palette or using the row's remove control disables it on that bar, and a module can be enabled on several bars independently. Dragging a row onto another row creates a group preserving strip order, and dropping onto a group card joins that group; group member chips drag out to a lane to leave the group or onto another group card to move between groups, with remove-member and ungroup controls on every group card. A one-member group stays visible as a one-member group card so it can grow. `Groups` lists every configured group of the selected bar unconditionally — even when all members are disabled or unavailable, with availability and disabled badges — plus a `Not in a group` palette of enabled ungrouped modules and a `New group` target/button; members can be added, reordered, moved between groups, removed from their group, or ungrouped. Every row, group member, and palette chip is keyboard-operable through a focusable overflow actions menu (move up/down, move or add to zone, group with, remove from bar, group reorder/move/remove, ungroup) and drag-handle shortcuts. Availability is display metadata only; unavailable modules keep their row, reason note, gear, remove control, and actions while not dragging. Modules, placement, groups, and per-bar reset apply only to that bar, while module options remain global. The `default` bar's module edits also mirror the top-level module keys.

The Apps module always renders one unified pill at its configured position and zone: system-tray icons, a single visible accent-colored twin-crescent divider, then one apps segment holding pinned launchers in config order (running or idle) followed by unpinned running windows. The divider appears only when the tray and apps sides are both non-empty, so an empty tray or apps side disappears with no gap; there is no second divider. The divider is two slender accent-colored crescents tilted on opposite diagonals (±40°) whose centers overlap and visibly cross at the middle into an X-like mark, centered in the 22 px band (rotated for vertical strips). Every running app cell carries a crescent-moon indicator with a clear ~2 px gap: a pinned app that is running stays in place with the accent crescent wrapping the bottom of its icon (thickest at bottom center, pointed tips up the sides); each unpinned running window wraps the right side (vertically oriented, thickest at right middle, pointed tips top and bottom); tray items represent running tray apps and wrap the inverted top crescent (thickest at top center, pointed tips down the sides). App and tray cells are 22 px with 10 px icons so the gap holds; the attention dot on a tray item sits at bottom center, clear of the top crescent. Clicking an idle pin launches it immediately while one crescent pendulum plays; a newly shown running indicator plays one slow 360° orbit (800 ms) and settles back to its static bottom/right crescent. Attention and urgency loop the crescent as a pendulum: it rocks from 3/4 amplitude on one side to 3/4 on the other, swings a little further each time (growing amplitude/sweep), reverses, and loops smoothly. Tray items with `Needs attention` pendulum the top crescent (with a static bottom-center dot fallback when animations are disabled), while an urgent unpinned window pendulum its right crescent and an urgent window matching a pin pendulum the pin's bottom crescent (an urgent window is preferred as the pin's running match). Window urgency is read from Hyprland `urgent`, Sway `urgent`, and niri `is_urgent` and carried in `WindowInfo.urgent`. Hovering an app or tray icon pops a 2x copy (150 ms ease-out) above sibling cells and the pill card chrome in the pill's unclipped overlay so nothing cuts it off, while the fixed 22x22 cell keeps layout, neighbours, crescent geometry, and hit targets unchanged (20 px fits the 32 px strip band). `MediaQuery.disableAnimations` skips orbit/pendulum motion and hover scaling without hiding static indicators. A running pin is not duplicated as a running icon; clicking the pin focuses its focused or first matching window, while an idle pin launches. Closing the last matching window clears the crescent. Unpinned running windows keep their focus, close, send-to-workspace, and pin actions. A tray item representing an app hides both that app's pin and its running windows (the tray icon wins). Matching normalizes app identities (pin desktop-id basename, name, and `wmClass`; window `appId` plus matched desktop name, desktop id, and `wmClass`) and tray identities (title, icon name, and non-unique StatusNotifier id parts, ignoring `:1.23` unique bus names and generic SNI bus names); exact matches win, and containment matches require at least four normalized characters on both sides so short generic names do not collide. A tray item's own D-Bus menu gets a separator and a Trickster pin/unpin footer appended after its entries when the item matches a current pin (Unpin removes it) or an installed desktop entry (Pin adds one); no match omits the footer, no duplicate pin is written, and an item with no D-Bus menu keeps its native context menu, with Settings → Modules → Apps as the fallback pin editor. The single Apps module controls the whole cluster: disabling it removes tray icons, pins, and running windows together; enabling it restores them.

Legacy settings that name a separate `tray` module are migrated on load: `apps` takes the tray position when absent, a document listing both keeps one `apps` entry and drops `tray`, and a legacy `tray` placement moves to `apps` only when `apps` has no explicit placement. The settings Modules page shows at most one Apps row per bar (with the pin editor under its gear) and no Tray row.

The automatic volume OSD belongs to the `media` module: it appears on the output that hosts the strip, reads the same default-sink `SinkVolumeBloc` as the volume readout, ignores startup/first readings and active-only changes, never takes keyboard focus, and passes pointer input through. Its card is a centered column — accent-colored volume glyph, percentage, optional muted label, and an accent-filled level track. Turning the `media` module off or setting `media.volume_osd` to `false` disables it without adding a second sink watcher. Production sink-volume handles share one reference-counted process-wide core: the native watcher starts on the first handle, stops on the last, and replays its latest reading to a new listener, so an overlapping retiring media bloc cannot stop or clear a live replacement. Its surface is hidden and reused like other overlays, never destroyed.

The settings application keeps this same zone order and probes the machine for modules it cannot run: no battery, no dedicated GPU memory, no readable temperature sensor, a missing configured disk path (a mount directory or a file inside the mount), no physical or pinned network interface, no supported keyboard-layout backend with an active layout, or no readable backlight. A running bar's control status answers keyboard availability first, and a backend with no active layout stays unavailable just as the pill renders nothing; the settings process environment is only the fallback. Availability is display metadata, never a visibility filter: an unavailable module keeps its lane row, availability note, options gear, remove control, and overflow actions; a palette chip shows its reason with a warning badge and is not draggable but still adds through click or keyboard; group members and configured group cards remain visible with availability badges. A module never appears twice, and a disabled module stays addable regardless of the current probe. The probe refreshes when `disk.path` or `network.interface` settles after an edit and again when the save completes, so fixing a path or interface clears the note without reopening the page; a failed probe keeps the last good answer and never prunes an open options inspector. Availability is machine-wide and probes the union of every bar's configured modules.

The `apps` options gear lists the current pins with their icons and move-up, move-down, and remove controls. Searching the installed desktop entries by name or desktop-file id adds a pin for an application that is not running; the catalog loads once when the panel opens and the search filters in memory.

<Info>
The `ram`, `vram`, `temperature`, `disk`, `keyboard_layout`, `brightness`,
`network`, and `weather` modules are user-requested additions. Denial has no
memory, temperature, disk, brightness, network, or weather module, and owns
keyboard input directly; do not describe these modules as Denial parity.

`network` never spawns `nmcli` or `iw`: NetworkManager or iwd is read directly
over the system bus when one owns it, and a name-owner change switches or
clears the metadata plane. A kernel-only link keeps the generic state label
and no fabricated SSID, signal, or band. A virtual interface can only be
sampled by pinning it in `network.interface`.

`keyboard_layout` follows the keyboard Hyprland marks `main`; Sway uses the
first keyboard that publishes layout data, falling back to the first keyboard
in compositor order, and niri follows its reported active keyboard. Other
keyboards are ignored because the bar has one global layout pill.
</Info>

`vram` renders one pill per GPU that publishes dedicated memory. It is not an
aggregate across devices, and it never fabricates a zero reading for a GPU
whose memory is unavailable.

<Info>
The tray segment of Apps is StatusNotifier only. Denial's XEmbed merge came from owning Xwayland, which a guest cannot borrow.
</Info>

## Building a new module

Every module follows the same three-file pattern. For a hypothetical `stocks` pill:

**1. Service** (`lib/src/services/stocks.dart`) — a sampler exposing a broadcast `snapshots` stream with `start()`/`dispose()`, shaped like `CpuSampler`:

```dart
class StocksSampler {
  StocksSampler({this.interval = const Duration(minutes: 10)});

  final Duration interval;
  final _controller = StreamController<Stocks>.broadcast();

  Stream<Stocks> get snapshots => _controller.stream;

  void start() {
    _sample();
    _timer = Timer.periodic(interval, (_) => _sample());
  }

  void dispose() {
    _timer?.cancel();
    _controller.close();
  }
}
```

**2. Pill** (`lib/src/bar/stocks.dart`) — a `StatelessWidget` taking `accent` + state, wrapped in `SystemBarCard`, text in `ShellText.systemBarValue`, and every visible string from the arb catalogs:

```dart
class StocksPill extends StatelessWidget {
  const StocksPill({required this.accent, required this.stocks, super.key});

  final WallpaperAccent accent;
  final Stocks stocks;

  @override
  Widget build(BuildContext context) {
    return SystemBarCard(
      accent: accent,
      child: Text(
        context.l10n.stockPrice(stocks.price),
        style: ShellText.systemBarValue,
      ),
    );
  }
}
```

<Warning>
No hardcoded UI text. Strings live in `lib/l10n/app_en.arb` and
`lib/l10n/app_zh.arb` and are read through `context.l10n`
(`lib/src/locale.dart`); add new keys to both catalogs. This includes
accessible labels, values, and hints.
</Warning>

**3. Wiring** — a `StocksBloc` in `lib/src/state/stocks_bloc.dart` following `CpuBloc` (explicit `Started`/`Stopped`/`Sampled` events, sampler owned by the bloc, `toJson`/`fromJson` on the state from day one), one conditional `BlocProvider` in `ModuleScope` (nothing built when the module is not listed), plus one guarded `BlocBuilder` block in `TricksterBarStrip` with a `SystemBarEntrance` wrapper and `RepaintBoundary`:

```dart
// ModuleScope: no bloc, no subscription, no timer when disabled.
if (settings.includes('stocks'))
  BlocProvider<StocksBloc>(
    create: (_) => StocksBloc()..add(const StocksStarted()),
  ),
```

```dart
// TricksterBarStrip: empty state hides the pill until data arrives.
if (settings.includes('stocks'))
  BlocBuilder<StocksBloc, StocksState>(
    builder: (context, state) {
      if (state.current == null) {
        return const SizedBox.shrink();
      }
      return SystemBarEntrance(
        index: 3,
        horizontal: horizontal,
        child: Padding(
          padding: horizontal
              ? const EdgeInsets.only(right: _cardGap)
              : const EdgeInsets.only(bottom: _cardGap),
          child: RepaintBoundary(
            child: StocksPill(accent: accent, stocks: state),
          ),
        ),
      );
    },
  ),
```

Then add `'stocks'` to the defaults in `settings.dart`, its copy to both arb catalogs, and a mapping test in `test/` mirroring the existing ones. The bar, theme, and config layers never change — that is the point of the seams.
