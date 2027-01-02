# Trickster performance, refresh rate, and memory

Domain knowledge subordinate to `AGENTS.md` and `.llm/workflow.md` (see
`AGENTS.md` → Instruction precedence); on a conflict the higher document wins
and this file is corrected.

Status words: **Current** is verified in the tree; **Gap** is a known
divergence tracked in `.llm/suggestions.md`; **Aspiration** is intent, never
shipped behavior.

## The frame is process-wide

**Current.** The bar is one process with one Flutter engine, one UI isolate,
and one raster thread. The engine hosts the bootstrap view, one strip view per
hosted output, and independent fullscreen overlay views for tray menus,
tooltips, the calendar, the volume slider, and the automatic volume OSD. The
settings application is a separate process with its own engine.

Frame cost is therefore process-wide and additive, not per-output:

- a 30 Hz visualizer on one strip spends part of the same raster budget as
  every other strip;
- a 220 ms entrance on one output schedules frames for the whole engine;
- a mapped overlay adds a fullscreen surface to compositing even when its
  visible content is small;
- there is no per-output frame scheduler, no per-output vsync, and no way for
  one output to run at a different cadence than another.

The 60 Hz ceiling below is a property of the whole process, not of a monitor.

## Refresh ceiling and provenance

**Current.** The tree builds on the pinned upstream Flutter master commit
`7913026acf`, recorded in `.flutter-version` and built from an unmodified SDK at
`/home/daze/.local/opt/flutter-master` (3.52.0-1.0.pre-37, Dart 3.15, engine
`03ccc9a1`). The global SDK at `/home/daze/.local/opt/flutter` stays 3.50.2 for
other projects and is untouched by this repository. The pin is a pre-release
commit, not a patched engine, and holds until Flutter 3.53 or later ships
upstream fix `#198295`. Flutter's Linux GTK embedder still has no vsync
callback. The engine ticks on a fixed 60 Hz `VsyncWaiterFallback` and never
reads the output's refresh rate. The current host is 3840×2160 at 164.991 Hz,
scale 2, and the bar still presents at the fallback cadence. There is no
per-output frame scheduling, no >60 fps claim, no VRR, and no presentation
feedback.

Upstream watch: `flutter/flutter#191245`, `#183703`, and `#196776`. The GTK
parent-redraw fix `#195287` is merged on `master` and labeled for stable
cherry-pick, but it was not in 3.50.1; re-check it on each stable.
`#196776` (display-refresh vsync) is an open, unmerged pull request. Do not
fork, patch, or vendor an engine: the pin is an unmodified upstream commit, not
a patched build. App-side rebuild and raster cost is still ours to fix. 3.50.2
carried the Linux subsurface synchronization/locking fix and the Dart AOT
pattern-switch crash fix; the pinned master also carries `#198295` (merged as
`7913026acf`), which removes the platform OpenGL context that made every FlView
after the first black under plain NVIDIA EGL.

The 3.50 series — the toolchain this tree used until the pin — carries open
hide/show and resize risks:
`#196862` (black window after hide/show), `#196529` (startup freeze), and
`#196663` (second-resize deadlock). Exercise those paths on the pinned engine
before trusting them; they are unretested above 3.50.2 and must not be patched
speculatively.

**Recorded runtime proof (2026-12-14, pinned master, plain NVIDIA EGL).** The
installed bar runs from `/usr/lib/trickster` with **no** EGL/GL/Mesa variables
in its environment, so this is the normal launch path, not the Mesa workaround.
Proof from the install and launch: `libapp.so` `40047e68…` 8,438,824 B and
`libflutter_linux_gtk.so` `4a5038f3…` match the bundle; bar pid `3577707`;
layer `trickster` 1920×32 alpha 1 on HDMI-A-2 (3840×2160 at scale 2); the
control socket answers ok with 14 modules; a grim strip of 3840×64 device
pixels measured 3302 bright / 2161 very-bright pixels; `trickster --check`
exits 0 with blur advertised; the log since launch carries only the known
`2x2`/`2x64` subsurface timeouts — zero `Failed to setup compositor shaders`,
zero ERROR/FATAL. 3.50.2 under the same plain-EGL launch had 0 very-bright
pixels and logged the shader failure. Re-read only (2026-12-14T03:56Z): the
same pid alive at 414,084 kB RSS, zero EGL/GL/Mesa environment entries, control
status ok with the same 14 modules.

**Unproven.** Post-resume rendering and post-reboot autostart on the pinned
engine have not been exercised. Autostart still execs `trickster`, which now
resolves to the pinned build, so a reboot should restore the fixed path — but
"should" is not a measurement, and the 3.50 post-resume presentation loss
(`suggestions.md`) has no known status above 3.50.2.

**Aspiration.** A future Flutter stable may expose compositor frame timing.
Until then, a motion that "looks 165 Hz" is a 60 Hz animation with less work,
not a faster clock.

## Cost model and recorded measurement

The frame budget is 16.7 ms at 60 Hz. The engine cadence dominates; the app
must still keep build and raster work well below the budget so a busy output
does not starve the others.

Last recorded app-side measurement (2026-09, profile build, 4K@60 output at
scale 2, accent-wheel drag, `SchedulerBinding.addTimingsCallback` plus
temporary rebuild and pointer counters):

- build average 0.7–1.1 ms, p95 ≤1.7 ms;
- raster average ~1 ms, p95 ≤1.9 ms;
- `vsyncOverhead` average 2.3–3.0 ms against 16.7 ms;
- after the drag fix, the shell rebuilt twice and the nav once over ~250
  frames, while the active page and wheel rebuilt about once per frame.

This is a regression reference, not a current-host measurement. Re-measure
before quoting it for a new Flutter or output.

**Settings wallpaper preference (2026-11, headless A/B).** A release settings
process under headless gamescope at 1280×720, with a fake bar control socket,
the host's 268,902,170-byte GIF cache present, and `accent_source=wallpaper`:

- before (`0f1cb80`): 210,792 kB RSS / 136,905 kB PSS; commands
  `settings.read`, `outputs.read`; two `magick` decodes and a `grim` probe plus
  capture;
- after (`168275a`): 203,904 kB RSS / 132,525 kB PSS; commands
  `settings.read`, `outputs.read`, `status`; no decoder, grim, or wallpaper
  cache open.

The RSS difference is one observation, not a budget. The reproducible claim is
the command/exec trace: a usable `status.state.wallpaper` replaces local
decode. The settings process still falls back to its own sampler when the bar
is unreachable, or after a bounded settle when the bar is reachable but has not
published a usable state.

**StatusNotifier parse cost (2026-11, headless benchmark).** The real
`StatusNotifierService`/`DBusClient` path was driven by a fake-bus exporter
isolate under `flutter test`, one `PropertiesChanged` per update carrying
`Title`/`Status`/`IconPixmap`, with a 1 ms event-loop grid probe. The
in-process `DBusServer` in `dbus 0.8.1` corrupts signals above roughly 64 KiB
(a 262144-byte pixmap arrived as 65536, then the stream failed), so only 64²
loads ran end to end; 128² and larger were measured at the exact client parse
layer (`DBusReadBuffer` + `DBusPropertiesChangedSignal` + the product pixmap
decode) and cross-checked with an AOT `dart compile exe` of the same path.
AOT is within ~7% of the `flutter test` JIT numbers, so these are not
debug-build artifacts.

Per update, AOT: 64² (16 KiB wire) ≈1.1 ms; 128² (64 KiB) ≈5.3 ms p50, p95
5.9; 256² (256 KiB) ≈21.8 ms; 512² (1 MiB) ≈90.5 ms, p95 108. Cost is linear
at ~80–86 µs per KiB of pixmap bytes and is dominated by `dbus` materializing
one `DBusByte` per input byte; the pure-Dart downscale, premultiply, and digest
add only 0.08–0.14 ms. The `dart:ui` PNG decode (512² → 24²) is ~1.56 ms mean
with 0.69 ms event-loop p95, so it is not the bottleneck.

Sustained 8×64² at 10 Hz (1.3 MB/s) held p95 at 1.0 ms (max 7.4 ms, 15 samples
>4 ms in 5 s) at 15% UI CPU. 32×64² at 10 Hz (5.2 MB/s) took 54% UI CPU with
p99 5.1 ms (max 7.4 ms, 101 samples >4 ms) and grew process RSS by ~19 MB over
the window, allocator churn from parsed pixmap trees rather than a leak
signal. Each update is one synchronous burst: 128² already spends 32% of a
16.7 ms frame, 256² 1.3 frames, 512² 5.4 frames. Decision: move the D-Bus
backend and pixmap conversion to a worker isolate and keep the
`dart:ui`/flutter_svg icon-file decoder on the UI isolate. Deferral is
defensible only if the accepted pixmap domain were capped at 64² and a few Hz,
which it is not (512² input is accepted). Snapshot-driven tray rebuilds remain
a separate coalescing follow-up.

## Rebuild algebra

**Current.** The strip paints nothing. Every pill sits inside its own
`RepaintBoundary`; module state is read with `BlocBuilder` or `select`; a
clock tick rebuilds only the clock pill; the visualizer rebuilds only its
equalizer mark. A pointer move must not rebuild the shell or every pill.

The clock is minute-aligned by default. It runs at 1 Hz only while the seconds
field is painted, then returns to minute alignment. The `ClockBloc` is shared,
but only the clock pill listens to its state.

The visualizer is active only while a player is playing **and** the pill paints
the equalizer. Its native PipeWire pump delivers every 33 ms (~30 Hz), the FFT
runs on a widget-free worker isolate, and the mark repaints inside its own
boundary. When either condition clears, the capture and isolate are stopped.

A terminal worker exit is generation-guarded: `BandAnalyzer` cancels the frame
subscription, tears down the worker ports/isolate, stops the capture, emits zero
levels, and signals failure once. Explicit `stop()` invalidates the generation
first, so it stays silent. `VisualizerBloc` drops the level subscription, emits
inactive/empty, and retries only while playing and visible with 1 s→30 s capped
exponential backoff; the delay resets only after real non-zero levels. Late
levels from an older generation are ignored. Dispose/close cancels the retry
timer and both subscriptions and waits for capture cleanup.

Per-view overlay keys keep a menu, tooltip, or volume OSD on one output from
rebuilding the strips on another.

**Current cost caveats:**

- the strip watches the whole `SettingsBloc` and `WallpaperAccentBloc`, so a
  settings preview or accent change rebuilds the strip even when only one
  module option changed;
- the entrance `Opacity`/`Transform` sits outside the pill's
  `RepaintBoundary`; the cached pill is composited rather than repainted, but
  the animation still schedules frames for its full duration.

## Settings application

**Current.** The settings window is a separate process and engine; its page
work never rebuilds a strip. The modules page caps content at 1120 logical
pixels, paints one `Scrollbar`, and scrolls a single `SingleChildScrollView`.
Dragging a module starts a 16 ms edge-scroll timer that jumps the page only
while a drag session exists; the timer is cancelled on drop, drag end, and
dispose. Opening options mounts a right-edge inspector over a modal scrim:
the module page keeps its scroll offset and width, the inspector owns its own
scrollable/scrollbar, and focus returns to the gear on close. Inspector state
is pruned when its module is disabled or becomes unavailable. None of these
timers or animations run while the modules page is idle.

## Motion inventory

**Current.** Motion is finite and one-shot. There are no spring simulations
and no repeating tickers.

| Motion | Timing | Behavior |
| --- | --- | --- |
| Pill entrance | 220 ms `easeOutCubic`, 12 px travel | 60 ms stagger per pill index; once per pill creation |
| Workspace lens takeoff | 72 ms | Only on workspace change |
| Workspace lens travel | 168 ms | Continues from the current deformation |
| Workspace lens settle | 80 ms | Returns to rest |
| Clock | minute-aligned | 1 Hz only while seconds are painted |
| Equalizer | 33 ms native pump | Only playing and visible |

The old "spring entrance" and "motion springs" language is **not current**.
The spring references are a constitution correction in `suggestions.md`.

**Current.** Reduced motion reaches every timed transition through
`MediaQuery.maybeDisableAnimationsOf`. The entrance settles its controller and
schedules no stagger timer; the clock switcher, meter text style, media control
fill, and settings transitions take zero duration and land on their first
frame. The settings process installs `MediaQuery.fromView`, so the platform
flag reaches both processes. Widget tests pin the reduced path.

## Backdrop blur

**Current.** Native blur is opt-in twice: the host must advertise
`ext-background-effect-v1` and the manager must report the blur capability.
A manager global alone is not enough. The effect is set per strip as a region
of pill rectangles; each stadium card is approximated with one-pixel
horizontal strips so the region follows the rounded ends. The fallback is a
translucent gradient at alpha .92/.88 with no resting border — not a
fill-plus-border card.

The Dart side registers each pill's live bounds with a `BlurRegionController`.
Each provider caches its scanline rows by `(bounds, radius)`. `refresh(id)`
marks one provider dirty, no-arg `refresh()` marks all, and `resend()` marks all
for a remap/scroll while reusing every unchanged row set. Structural
register/unregister schedules a combined rebuild. A flush runs only when
something is dirty or structural, compares the final list with `listEquals`,
and sends only on change. Dispose clears providers/cache and ignores any
callback already in flight. Native caches the last region so a remap can
re-apply it, creates the effect object once, and commits the surface so
region-only changes apply without a new frame.

Overlay surfaces never take the native effect; an effect on a hidden overlay
black-screens it.

**Settings toplevel (2026-12-09).** The settings window gated its whole
RGBA/app-paintable/realize/apply setup on one `trickster_probe_blur()` call.
That probe returned before the manager's capabilities event, so the toplevel
stayed opaque and never requested the effect, even though Hyprland 0.57
advertised blur. The fix makes the Wayland RGBA/apply setup unconditional
(apply still no-ops without manager or compositor), and the probe now
dispatches until capabilities arrive. The deployed batch reports
`blur: ext-background-effect blur capability advertised` from
`trickster --check`; the bar path is unchanged. The earlier 2026-11-20
`blur: not advertised` line was that one-roundtrip probe, not proof the host
lacked the capability. A compositor blur setting alone is still not proof;
re-check after a compositor or Flutter update.

## Idle and sampling cadence

Seat idle is observed through one inhibitor-aware `ext-idle-notify-v1`
notification per advertised seat, each with a 60 s timeout. The observer reads
no input devices and installs no inhibitor. The aggregate is idle only when at
least one seat is bound and every seat with a live notification is idle; any
resume, seat removal/reset, or notifier loss falls back to false. Late seats
bind and a new notifier recreates every notification. Without the protocol,
samplers keep their normal cadence.

| Service | Cadence | While seat idle |
| --- | --- | --- |
| CPU | 1 Hz `/proc/stat` plus `/proc/loadavg` and online CPU count | Paused; one 100 ms prime sample on resume; 45-sample history; reused buffers |
| RAM | 1 Hz `/proc/meminfo` | Paused; one fresh immediate sample on resume; 45-sample history; reused 8 KiB buffer |
| Temperature | 1 Hz `/sys/class/hwmon` | Paused; one fresh immediate sample on resume; 45-sample Celsius history; CPU-sensor priority with hottest fallback |
| Disk | 30 s statvfs on a worker isolate | Paused; one fresh immediate sample on resume; no history; bounded native buffers reused |
| Network | 1 Hz `/proc/net/dev` + IPv4/IPv6 route tables; sysfs identity cache 10 s; NetworkManager/iwd D-Bus signals | Paused counters; metadata signals stay live; rebaselined on resume; no history; one selected interface, no aggregation; no process spawn |
| Keyboard layout | Hyprland `j/devices`/`.socket2.sock`, Sway `get_inputs`/`input` events, or niri keyboard events | Event-driven; no idle pause; coalesced re-query; capped reconnect backoff |
| Brightness | 1 Hz `/sys/class/backlight` | Paused; one fresh sample on resume; preferred firmware/platform/raw device; identical samples deduplicated |
| GPU / VRAM | 1 Hz sysfs/NVML; usage and memory flags | Paused; in-flight generation dropped; 45-sample histories; one timer and one NVML worker whether either or both modules are configured |
| Battery | 5 s sysfs | Paused; one fresh sample on resume; async sysfs I/O; equal status deduplicated |
| OpenCode | 60 s HTTP | Paused; one fresh request on resume; in-flight generation dropped |
| MPRIS | Worker isolate; D-Bus signals + 60 s recovery | Recovery scan paused; signals and current state stay live; one scan on resume; 16-player cap |
| StatusNotifier | Worker isolate; UI icon decode; 45 ms coalesce | Worker starts with the Apps module's tray bloc; event-driven |
| Workspaces | Sway/Hyprland/niri events | Event-driven; Hyprland 32 ms debounce |
| Clock | minute-aligned / 1 Hz | Continues |
| Wallpaper accent | wall-clock cache change, 300 ms debounce; settings focus/resume/save/cache refresh | Only when source is wallpaper or explicit accent image; accent image skips the cache watcher and grim and samples once for all outputs; settings asks the bar first, bounded settle when reachable but unusable, local sampler fallback; no interval poll |
| Visualizer | 33 ms PipeWire pump | Only playing and visible |
| Sink volume | PipeWire watch | While the media module is configured; one shared reference-counted core starts native on 0→1 and stops on 1→0, latest reading replayed |

Rules that follow from the table:

- A disabled module owns zero blocs, subscriptions, timers, and D-Bus names.
- Prefer D-Bus signals and compositor IPC events over polling.
- `/proc` and sysfs samples are bounded and reuse buffers; do not allocate a
  new string per sample when a reused buffer will do.
- The network sampler selects exactly one physical interface at a time and
  divides counter deltas by measured elapsed time. It never aggregates
  interfaces, never samples a tunnel in auto mode, and reports null rates on
  the first sample, a counter reset, or an interface/link change.
- The visualizer capture and FFT isolate exist only while playing and visible.
- The sink volume is watched over one PipeWire connection, event-driven, never
  through `wpctl` or a poll. Production handles share a process-wide
  reference-counted core: the native watcher starts on the first handle, stops
  on the last, and replays its latest reading to new listeners, so a retiring
  media bloc cannot stop a live replacement.
- Battery is **not** UPower today. It is a 5 s asynchronous sysfs sampler,
  paused with the seat, with overlapping/post-pause reads generation-guarded
  and equal status deduplicated; the UPower migration is an open
  port/performance gap.
- MPRIS keeps its D-Bus signal subscriptions and selected player in its worker
  isolate while the seat is idle; only the 60 s recovery scan stops, and
  resume runs one scan before restoring the cadence.

**Current — one wall-clock edge for the 1 Hz samplers.** CPU, RAM,
temperature, network, brightness, and GPU/VRAM share
`lib/src/services/sample_clock.dart`, which aligns each sampler's first
periodic tick to one wall-clock boundary so their emissions share one vsync.
Immediate start/resume samples, pause, `resumePrime`, generation, idle gating,
and dedup are unchanged; the once-a-minute clock fade stays the only idle
frame source.

**Recorded baseline (2026-12-10, deployed batch).** Bar pid 1322545, 14
modules, 1920x32 strip at scale 2, blur configured, Firefox fullscreen; one
60 s `/proc` sample unless stated. Idle 0.050% of one core; seat-active 1.283%;
PSS 238 MB, RSS 407 MB, HWM 414 MB, 0 swap. Before phase alignment the same
seat-active regime measured ~2.8%, with independent 1 Hz emissions each
costing one 4–6 ms frame; true idle measured 0.067–0.138%, entirely the
minute fade. These are observations of one scenario, not a budget.

## Event-driven service contracts

**Hyprland IPC.** Commands use `.socket.sock`; events use `.socket2.sock`.
A command connection is dialed and written in one turn. Never hold an idle
`.socket.sock` connection: the compositor blocks in `poll()` waiting for the
command, which can stall the initial layer-shell configure and tear down the
first surface. Every request is a one-shot connection with a bounded read, a
timeout, and a close. A refused or reset connection retries once on a fresh
connection after a settle delay; event sockets reconnect with capped backoff.
Socket work runs on worker isolates. One workspace switch emits several
matching lines: debounce the burst (32 ms), coalesce events during a refresh
into one follow-up query, and dedup identical snapshots before emitting.

**Startup ordering correction.** The engine starts on the bootstrap
`fl_view_new(project)` view. Strips are created and mapped in the same GTK
activate turn, before Dart IPC begins. The earlier claim that the engine waits
for the first strip's initial configure was wrong. The one-turn write rule is
still required because a silent command connection can block the compositor.

**StatusNotifier and MPRIS.** D-Bus signals are primary; coalescing bounds
signal bursts, not parse cost. SNI caps 64 items, 256 icon paths, 64 decoded
icons, 512 px D-Bus pixmap input, 64 px output, 8 MiB per icon file, 4096 px
raster file dimension, and 4,194,304 raster file pixels. Raster decode targets
clamp both axes to a 24 px longest side; the SVG path stays vector-based. MPRIS
caps 16 players and keeps a 60 s recovery refresh, paused with the seat while
signals stay live. MPRIS parsing, discovery, and method calls run in its worker
isolate; only JSON-compatible snapshots and command replies cross back. An
isolate exit or startup failure is retried with 1 s→30 s capped backoff and
never more than one spawn in flight; the recovery-paused start is replayed and
a valid snapshot resets the backoff. A play/pause/next/previous that lands
while the command port is absent waits once for the respawned worker, bounded
at 1 s, then sends; a second control during that wait is refused rather than
queued, so retries never stack. StatusNotifier's default is the worker
path: it owns the only D-Bus client and watcher objects and crosses bounded
snapshot/menu/command payloads, while icon files stay UI-decoded. The worker
starts only with the Apps module's `TrayStarted`; the local service remains
for tests. Live tray verification remains deferred.

**Sink volume lifetime.** Production `PipeWireVolume` handles share one
process-wide core that owns the single method-channel handler and broadcast
stream. `start`/`stop` reference-count it: `volumeStart` runs only on 0→1 and
`volumeStop` only on 1→0, so an old media bloc closing during a provider swap
leaves the new watcher intact, and a new listener gets the cached latest
reading. `dispose` is idempotent; an explicit `channel` keeps an isolated core
for tests. No interval poll and no `wpctl` invocation.

**Workspaces.** Sway/i3 IPC, Hyprland sockets, and niri's event stream are
event-driven. All three dedup snapshots against the last emission; niri's
repeated `WorkspacesChanged` lines no longer repaint the rail, while a changed
snapshot or a reconnect replay with different state still emits. 1 MiB reply
caps and 32 ms Hyprland debounce bound the rest.

## Startup and shutdown cost

**Current startup order.** Native installs the method channel and idle
observer, then shows the bootstrap view; the engine starts there. Strips and
overlays use `fl_view_new_for_engine`. A monitor's connector name is resolved
once with a `wl_registry` attach and two `wl_display_roundtrip` calls, then
cached per `GdkMonitor`; repeated `outputs()`/`surfaceCreate` calls reuse it.
An empty cached string is the no-connector sentinel. Monitor add/remove
invalidates the entry and dispose frees the table. Dart probes idle once with a
1 s timeout before `runWidget`. The entrance animation starts with the first
pills.

**Current — startup thickness guard and per-map first-frame watchdog.** A
strip's layer surface starts 1 px wide, so the first Dart layout used to
resize the `FlView` to 3840x200; every zone overgrew, text wrapped, and the
strip asked for needed+10 px. Native now drops `surfaceThickness` requests
until the measured axis is configured, removing that tall transient on every
launch. A 3 s watchdog is armed on every map, not only the first: configure,
monitor reattach, and visible show queue a resize down to the FlView leaves
plus a draw; reattach resizes the window to 1×1 before showing; and
`apply_layer_shell` syncs the FlView cross-axis request. Because the engine's
`first-frame` signal fires once per FlView, native sends `frameRequested` with
view id and map generation after the queued allocation; Dart forces a frame
via `scheduleForcedFrame` and acknowledges `framePresented`, and native clears
the watchdog only on a matching generation with window and FlView allocations
both above 1 px. Hide and detach cancel the watchdog and reset
`first_frame_seen`. A clean map logs nothing; a still-blank strip logs one
watchdog line per map. The remaining first-launch risk is tracked in
`.llm/suggestions.md`.

**Current reload.** `_apply` reconciles native outputs on the first apply and
whenever `OutputsConfig` changed; a settings-only reload applies blocs without
calling `outputs()`. Disruptive edge/thickness/layer/keyboard changes still
recreate surfaces, and `didChangeMetrics` continues to reconcile when the bar
view set changes. Disruptive recreates are serialized like
`_reconcileOutputs`: a request that arrives mid-run replaces the pending config
and runs once after the in-flight pass, so two quick reloads cannot interleave
destroy and configure on one strip.

`--check` is a cold-process preflight; a warm run measured about 372 ms. It is
not a startup benchmark for the bar.

**Settings startup and save.** `SettingsAppBloc._onLoad` starts the settings
read, outputs read, and native output enumeration together, so a slow control
socket costs the slowest read rather than their sum; errors stay per field.
A save emits the document returned by `NativeSettingsStore.write` instead of
reading it back. `NativeSettingsStore.read` waits for an in-flight write, and
the settings config watcher accepts only `settings.json`/`outputs.conf` paths
or an atomic-replace destination, so `.tmp`/`.prev` events do not schedule a
reload.

Flutter 3.50's embedder emitted a cursor-theme warning, `Timed out waiting for
subsurface frame` lines, and a non-fatal shader-context fallback at startup.
The pinned master still emits the timeouts but no longer the shader fallback:
its normal launch creates no platform GL context at all. The 2×2/2×64 views are
the empty bootstrap. The timeout costs about 100 ms per view and can also mark a
real resize stall, so never suppress the message. The deployed 3.50.2 cold start
showed only the known 2×2/2×64 timeouts and the shader fallback; the pinned
master cold start (2026-12-14, pid 3577707, no EGL env) showed the same two
timeouts, no shader fallback, zero 3840x200/232 lines, zero watchdog lines, and
zero ERROR/FATAL. Re-check on the next toolchain change.

**Current — overlays are retained, and destroying an FlView aborts.** On the
pinned master engine, finalizing an overlay's FlView releases renderer GL
objects from the GTK thread where no context is current; libepoxy asserts and
the process aborts (cores 3642484 and 3657022 both died inside `tooltipClose`;
`menuClose` shared the same destroy path). `menuClose` and `tooltipClose` now
hide instead: native keeps one hidden menu surface per (output, edge,
`MenuSurfaceKind`), one hidden tooltip per (output, edge), and one hidden
click-through volume OSD per (output, edge), and reuses the view id on the next
open. `menuShow` keeps the full modal input region; `tooltipShow` and `osdShow`
re-arm the empty click-through region because GTK makes a new `wl_surface` on
re-map. Monitor removal hides and detaches only that output's strip and
overlay surfaces (core 3786431: `monitor_removed_cb` destroying a strip FlView
segfaulted `io.flutter.rast` on screen off); monitor add reattaches them by
connector and rearms the strip's per-map frame request and watchdog, and the
retained arrays free at process exit. The OSD adds one
retained click-through kind per output edge, and the weather forecast adds a
sixth retained menu kind; neither live memory delta has been measured
separately from the five menu kinds measured below.

Live proof (2026-12-14, pinned master, installed build, one monitor/top edge):
ten open/close cycles — empty-bar menu, calendar, volume slider, tray menu, and
apps menu twice each — all left bar pid 3786431 alive, `coredumpctl` trickster
count unchanged at 10, and no overlay surface open. Retained cost measured:
417,220 kB RSS / 176,229 kB PSS before any menu, ~445–453 MB RSS / ~209–217 MB
PSS after all five kinds then present had opened once (median 449,762 /
213,790), i.e.
**+32 MB RSS / +37 MB PSS aggregate — about 6 MB per kind**, not the earlier
~33 MB-per-kind/165 MB worst-case arithmetic. Hidden surfaces release their
buffers on unmap and keep only view overhead; per-kind attribution is
noise-limited (tray the largest at +9–11 MB). One output edge only; post-reboot
autostart remains unverified. The weather forecast kind landed after this
measurement; re-measure before treating the six-kind figure as a budget.

**Shutdown.** Dispose every watcher, control server, overlay bloc, timer,
subscription, D-Bus client, IPC socket, and native surface in the scope that
created it. Known gaps:

- the app's post-frame startup callback has no mounted guard, so a dispose
  before the first frame can leave an orphan watcher and control server;
- background worker shutdown is generation-safe, but `invoke` has no
  per-request timeout.

Do not publish a shutdown RSS or latency budget from a single run.

## Memory and assets

**Current.** Resident size is process-wide. The settings process adds a second
engine only while open. Release builds are AOT; debug/profile engine artifacts
must not ship.

Bundle observations:

- clean release bundle after the dependency upgrade and compile-time tree
  shaking: 27,555,054 B (30,708,178 B before, −10.27%; delta derived from the
  two recorded bundle sizes);
- the deployed batch, which also carries the native startup guard:
  27,588,022 B on disk, `libapp.so` 8,422,360 B (installed payload
  `ecfde5eb…`);
- JetBrains Mono Medium + Bold 551,688 B;
- Lucide font assets 13,244 B (six variable weights plus the icon font), down
  from six unused variable-weight fonts totalling 3,160,400 B.
  `LucideIcons.forceCompileTimeTreeShaking()` holds one glyph per weight so the
  release tree shaker subsets all seven; without it the fonts ship whole.
  Adding a glyph still requires a clean release build.

Caps:

- tray: 64 items, 64 decoded icons, 256 paths, 8 MiB source file, 512 px D-Bus
  pixmap input dimension, 4096 px raster file dimension, 4,194,304 raster file
  pixels, 24 px preferred output dimension, 64 px hard output cap;
- pip artwork: 16 entries, 8 MiB, 14 px;
- CPU/GPU: 45 history samples each;
- settings: current + last-good + `.prev`, no history;
- OpenCode: 60 s poll, 1 MiB response cap;
- MPRIS: 16 players;
- workspaces: 1 MiB reply cap, 32 ms Hyprland debounce;
- control socket: 2 s client timeout;
- background worker: 10 s startup timeout, per-invoke deadline covering
  startup plus execution, NVML 2 s request timeout, 60 s NVML cooldown after a
  timeout.

**Current — wallpaper accent caps and oversized thumbnails.**
`readWallpaperSource` stats the file before opening, rejects anything over
64 MiB, and reads at most 64 MiB + 1 byte so a file that grew after the stat is
discarded rather than retained. `WallpaperSourceLimits` rejects sources over
16384 px on either side or 40 MP before a codec is instantiated; the codec
decodes only the first frame and scales the longest side to 64 px for the pixel
scan. `vibrantCandidates` runs deterministic farthest-point initialization and
at most 10 bounded k-means iterations over 16 RGB centers, scores clusters by
saturation/value vibrancy and contrast against the dominant background, and
dedupes by weighted RGB distance 40; a cluster needs at least 0.2% of pixels.
An explicit `appearance.accent_image` uses the same bounded
reader/thumbnailer path for one file and replicates its candidates to every
output, skipping the cache watcher and `grim`. The bloc debounces cache changes
by 300 ms and caches eight paths by mtime.

A source over the byte cap is not read into Dart. `ProcessWallpaperThumbnailer`
asks `magick` for `"path[0]"` at 64x64 with 64 MiB memory/map limits, or falls
back to `ffmpeg` with one frame and a 64x64 aspect-preserving scale. It uses
binary `Process.run` stdout, a 20 s timeout, an 8 MiB output cap, and probes
each binary once. If both are unavailable or the output is invalid/oversize,
the source is rejected and the output falls through to grim and then the
configured accent. Grim captures with global `-g` coordinates from
`LayerOutput.x/y`; it never combines `-o` and `-g` (this grim rejects that
pair).

**Current — settings wallpaper refresh.** The settings window re-reads the
bar's `status` when it regains platform focus or resumes, when a save changes
the document revision, and when the wallpaper cache changes; it never runs an
interval poll. While remote candidates are usable, none of those events starts
a local decode. A reachable bar with no usable state yet is retried at 100, 250,
and 500 ms before the local fallback; an unreachable bar falls back immediately.
Remote status probes and local sampling passes are single-flight, and disabling
the source invalidates both. A wallpaper-cache event clears the per-output grim
captures because the capture includes the wallpaper behind the strip; a
geometry-only refresh reuses them.

The VmHWM proof for `/home/daze/Personal/Pictures/night_city.gif` (268,902,170
bytes, 3840x2160) in an isolated hidden bar measured 167,452 kB with the GIF
opened only by external decoder child PIDs, not the bar; that run predates the
k-means palette and reported the single old seed `#636ea6`. The installed bar
on the same file now reports three vibrant candidates, `#a66f6c` (warm coral),
`#6473a6` (blue), and `#826ca6` (violet), strongest first. This is a fixed
scenario, not a memory budget; the earlier 269 MB/1.64 GiB observation remains
the reason for the cap.

**Current — tray decode and property caps.** `_decodeIconFile` reads intrinsic
dimensions through `ImageDescriptor.encoded`, rejects non-positive, over
4096 px, or over 4,194,304-pixel sources before creating a codec, scales both
target dimensions from one 24 px longest side, decodes one frame, and disposes
the buffer, descriptor, codec, and image. `retainStatusNotifierItemProperties`
keeps only `_knownItemProperties`, so arbitrary `GetAllProperties` values are
not retained; pixmaps are still removed from the map after decode. The SVG
path is unchanged. `SystemTrayIconPixmap` computes a 32-bit FNV-1a digest once
at construction; equality checks identity/dimensions/length then digest and
falls back to full bytes only on a digest match (collision safety), and
`hashCode` uses dimensions plus digest. `_RawTrayIcon.didUpdateWidget` compares
pixmaps instead of scanning RGBA itself.

**Observation, not a budget.** One runtime snapshot measured ~162 MB RSS,
~93 MB PSS, and 313 MB swap. VmHWM reached ~1.64 GiB, which is not a baseline
and must not be published as one. Re-measure with the wallpaper caps in place
and a fixed scenario (5 min idle, one wallpaper change, two overlay cycles),
and record the scenario with the number.

**Current package policy.** `options=('!strip' '!debug')` is deliberate in the
Arch PKGBUILDs. Dart AOT payloads, including `tricksterctl`, degrade or break
under `strip`; only the C++ runner is stripped explicitly. The blanket claim
that "packages are stripped" is false.

No previous frames, screenshot bitmaps, or offscreen wallpaper copies are
kept unless a measured accent sampler is enabled, and then only a downscaled
working buffer freed after the accent is committed.

## Logging

**Current — persistent runtime log.** Both processes install a logger before
CLI parsing, binding, or config load, so a startup failure can never be lost
with stderr. One file receives Dart records and native GLib/GTK/Wayland
records:

- path: `TRICKSTER_LOG_FILE` from the process environment, else
  `$XDG_STATE_HOME/trickster/trickster.log`, else
  `$HOME/.local/state/trickster/trickster.log`. The key is not read from
  `session.conf`;
- fallbacks: `$XDG_RUNTIME_DIR/trickster.log`, then
  `$TMPDIR|/tmp/trickster.log`, then stderr. A failed path or write never
  drops the record; stderr already has it;
- 1 MiB cap per file with one `.1` backup, rotated before an append that
  would cross it. Each record is one `O_APPEND` write, so the bar and settings
  process never truncate or interleave each other's lines;
- records are UTC-stamped and tagged `[bar]`, `[settings]`, or `[native]`;
  one INFO line at real startup names the chosen file (or `stderr only`);
- Dart captures `FlutterError`, `PlatformDispatcher.onError`, and zone errors
  through `installRuntimeErrorHandlers`; native installs a `g_log` writer and
  a Wayland client log handler in `runner/trickster_log.cc`. The GLib writer
  never recurses through `g_log` and keeps stderr as an additional sink.

Release logs only state changes and errors. Debug/profile builds trace every
bloc event, transition, error, and lifecycle through `TricksterObserver`. No
per-frame or per-sample logging.

## Measurement protocol

Before changing a performance path, record the baseline; after, repeat the
same scenario and keep the numbers with their provenance.

- Use a profile build for frame timings, a release build for live behavior.
- Record Flutter version, output resolution, scale, refresh rate, scenario,
  and whether blur was active.
- Use `SchedulerBinding.addTimingsCallback` for build/raster/vsync; use
  temporary counters only to prove rebuild scope.
- Use `flutter run --trace-to-file=<path>` for a Perfetto-format timeline when
  frame ordering matters; keep the timings callback for summary numbers.
- Add `TimelineTask` or `Timeline.startSync` events around the scope under
  test (one pill, one overlay) so the trace names it instead of showing bare
  frames.
- Measure idle CPU over at least 60 s with no pointer or keyboard input, and
  confirm no frames are scheduled when nothing is animating.
- Measure RSS/PSS with `/proc/<pid>/status` or `ps -o rss=`; state the
  scenario and duration. Never turn one snapshot into a budget.
- Remove every temporary counter and log before committing.
- Hand visual verdicts to the user with exact run-and-look commands; never
  substitute screenshots, and never force X11.

## Claims ledger

| Claim | Status | Evidence |
| --- | --- | --- |
| One bar process, engine, UI isolate, raster thread | Current | Native runner; single `fl_view_new(project)` bootstrap |
| Multiple FlViews share one frame budget | Current | Bootstrap + per-output strips + overlays |
| Settings is a separate process/engine | Current | `--settings` path |
| 60 Hz fixed engine fallback, no output refresh read | Current | Pinned Flutter 3.52.0-1.0.pre-37 GTK embedder (framework `7913026acf`, engine `03ccc9a1`); upstream refs |
| Project toolchain is an unmodified upstream master pin | Current | `.flutter-version` `7913026acf`; SDK `/home/daze/.local/opt/flutter-master`; global 3.50.2 untouched; holds until 3.53 |
| No-Mesa normal launch renders on NVIDIA under the pin | Current | Installed bar pid 3577707, zero EGL/GL/Mesa env, 3302/2161 bright px, zero shader failures, `--check` exit 0 |
| Post-resume and post-reboot rendering on the pinned engine | Unknown | Not exercised; autostart execs `trickster`, which now resolves to the pinned build |
| No per-output scheduling, VRR, or >60 fps | Current | No native vsync/presentation path |
| 220/60 ms entrance, 72/168/80 ms lens, no springs | Current | Motion constants and controllers |
| Reduced motion zeroes every timed transition | Current | `Motion.duration`, entrance dependency gate, settings `MediaQuery.fromView`; reduced-motion widget tests |
| Clock only rebuilds its pill | Current | Shared `ClockBloc`, pill-local builder |
| Visualizer 30 Hz only playing+visible | Current | 33 ms pump, FFT isolate, visibility gate |
| Worker-exit capture teardown and visualizer restart | Current | `BandAnalyzer.failures`, generation guard, capped `VisualizerBloc` retry |
| CPU/GPU pause on seat idle | Current | `SeatIdleBloc` + samplers |
| Battery 5 s async sysfs, not UPower | Current | `battery.dart`; async reads, generation guard, dedup |
| Brightness 1 Hz sysfs, idle-gated | Current | `BrightnessSampler`; `ModuleScope` gate; preferred device, dedup |
| Battery/OpenCode idle gating | Current | `SeatIdleBloc` + sampler `start(paused:)`/`pause`/`resume` |
| MPRIS recovery idle gate | Current | `MediaPlayerService.pauseRecovery`/`resumeRecovery` + `SeatIdleBloc`; signals stay live |
| MPRIS worker crash recovery | Current | `MediaPlayerWorkerProxy`; 1 s→30 s capped single-flight respawn, paused-start replay, unavailable on failure |
| Blur capability-gated, per-pill region | Current | Runner + `BlurRegionController`; settings RGBA/apply unconditional; host advertises the capability |
| Blur region cache | Current | `(bounds, radius)` rows, dirty/structural flush; unchanged bounds do not rebuild |
| Tray 64/256/8 MiB caps plus 4096 px/4.2 MP raster, known-property retention, digest equality | Current | `_StatusNotifierLimits`, `_decodeIconFile`, `retainStatusNotifierItemProperties`, `SystemTrayIconPixmap` |
| Wallpaper caps, external 64 px thumbnail, and vibrant palette | Current | `readWallpaperSource`, `WallpaperSourceLimits`, `ProcessWallpaperThumbnailer`, `vibrantCandidates` (k-means/vibrancy); 269 MB GIF → `#a66f6c`/`#6473a6`/`#826ca6`; VmHWM 167,452 kB measured before k-means; `accent_image` skips cache watcher/grim |
| Settings prefers the bar's wallpaper state | Current | `loadBarWallpaperAccentProbe`, `WallpaperAccentBloc(remoteProbe:)`; focus/save/cache refresh, 100/250/500 ms bounded settle, single-flight probes; headless A/B removes decoder/grim execs |
| Settings initial reads are concurrent | Current | `_settle` in `SettingsAppBloc._onLoad`; gated transport test |
| Settings save reuses the write response | Current | `NativeSettingsStore.write` returns `SettingsDocument` |
| Settings watcher ignores temp/prev events | Current | `isEditedDocumentEvent`; atomic-replace destination accepted |
| Same-slot drag previews do not emit | Current | `ModulesBloc.lastPointer` outside reactive state |
| Connector lookup cached per monitor | Current | `connector_cache`; add/remove invalidation, dispose free |
| 1 Hz samplers share one wall-clock tick | Current | `sample_clock.dart` across CPU/RAM/temperature/network/brightness/GPU; 11 tests |
| Startup thickness guard and per-map 3 s frame watchdog | Current | Native ignores thickness before the measured axis; reattach/visible show resize, refresh leaves, request a frame round-trip, and rearm the generation-checked watchdog; clean cold start emits zero 3840x200 lines and zero watchdog lines |
| Settings glass requests the effect independently of the probe | Current | `my_application.cc` unconditional RGBA/apply; probe dispatches until capabilities; `--check` reports advertised |
| Persistent runtime log for both processes | Current | `logging.dart` + `runner/trickster_log.cc`; 1 MiB + `.1`, XDG state path, runtime/tmp/stderr fallbacks, one `O_APPEND` write per record |
| Clean release bundle 27,555,054 B; deployed 3.50.2 batch 27,588,022 B | Current | Dependency-upgrade bundle; 3.50.2 deployed `libapp.so` 8,422,360 B |
| Pinned-master install payload `libapp.so` 8,438,824 B | Current | `/usr/lib/trickster/lib/libapp.so` sha256 `40047e68…`; install root 35,342,982 B including `tricksterctl` |
| Lucide fonts tree-shaken | Current | 13,244 B after `forceCompileTimeTreeShaking`; six unused weights were 3,160,400 B |
| Seat-active CPU 1.283%, idle 0.050% | Current | One 60 s sample, pid 1322545, 14 modules, PSS 238 MB, 0 swap; scenario, not a budget |
| Overlays hide and reuse a retained view per (output, edge, kind) | Current | `trickster_overlay_reusable`; live pid 3786431 across two cycles each of bar menu, calendar, volume, tray, and apps, no new cores; volume OSD shares the click-through array with its own `"osd"` kind; weather forecast is a sixth `MenuSurfaceKind` added after that live run |
| Sink volume shared watcher core | Current | Production `PipeWireVolume` handles reference-count one native start/stop; latest reading replayed; explicit channel isolated for tests |
| Retained-overlay memory cost | Current | +32 MB RSS / +37 MB PSS for five menu kinds on one 4K/scale-2 output (~6 MB per kind); one snapshot, not a budget; weather forecast sixth kind unmeasured |
| Settings application is single-instance | Current | `org.trickster.settings` registration; a second launch exits after presenting the live window |
| `!strip` with runner-only strip | Current | Arch PKGBUILDs |
| Memory budget | Unknown | One snapshot only; do not publish |

## Invariants and anti-patterns

- Never rebuild the strip for a clock tick, a pointer move, or one pill's
  data.
- Never start a disabled module's bloc, timer, subscription, or D-Bus name.
- Never add an interval poll where the platform can push.
- Never run a repeating ticker for decoration; motion is one-shot.
- Never copy the full screen, the wallpaper, or previous frames for blur.
- Never assume a monitor's refresh rate drives Flutter; it does not.
- Never claim >60 fps or per-output pacing on this embedder.
- Never strip a Dart AOT payload.
- Never cache an image without a byte, dimension, and entry cap.
- Never log per frame or per sample in release.
- Never call `outputs()` on a settings-only reload unless output placement
  actually changed.
