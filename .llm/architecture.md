# Trickster architecture

Domain knowledge subordinate to `AGENTS.md` and `.llm/workflow.md` (see
`AGENTS.md` → Instruction precedence); on a conflict the higher document wins
and this file is corrected.

## How to read this base

Every statement carries one of three states:

- **Current** — verified in the tree at the commit that wrote this file.
- **Gap** — a known divergence, tracked in `.llm/suggestions.md`.
- **Aspiration** — design intent; never cite it as shipped behavior.

The base is intentionally small:

- `architecture.md` — process, surface, state, capability, workspace, and
  transport shape.
- `performance.md` — frame ceiling, cost model, rebuild algebra, cadence,
  memory, assets, measurement.
- `configuration.md` — file grammar, reload, CLI, and control socket.
- `porting.md` — the Denial boundary and the divergences that are deliberate.
- `workflow.md` — branches, slices, proof, commits, build environment.
- `docs.md` — documentation index and verification rules.
- `todo.md` — authorized work only.
- `suggestions.md` — open findings and proposed constitution corrections.

There is no phase ledger. Git history is the record.

## Guest contract

**Current.** The bar is one Linux process with one Flutter engine, one UI
isolate, and one raster thread. The engine hosts several `FlView`s: a
bootstrap view, one strip per configured bar × hosted output (keyed by
`(barId, connector)`), and transient overlay views. The settings application
is a separate process with its own engine and no strip surfaces. Frame cost is
process-wide and additive, not per-output; see `performance.md`.

Dart owns visual policy, module state, and configuration. The host compositor
owns KMS, input seats, presentation, and every other surface. Trickster never
holds a Wayland resource, DRM fd, or client buffer.

## Surface graph

**Bootstrap.** The runner creates the first view with `fl_view_new(project)`
and retrieves the implicit engine with `fl_view_get_engine`. There is no
`fl_engine_new` call. The bootstrap window is a 1×1 background-layer
layer-shell window: transparent, click-through, never meant to be seen. It
hosts the engine's implicit view (`viewId` 0), which keeps the engine alive
when no strip is mapped. View 0 is never destroyed; unhosted outputs hide it
through `surfaceVisible` instead.

**Startup order.** The engine starts on the bootstrap view as soon as that
view is shown and plugins are registered. Strips are created and mapped in the
same GTK activate turn, before Dart IPC begins. The earlier claim that the
engine waits for the first strip's initial configure was wrong; the one-turn
Hyprland write rule is still required because a silent command connection can
block the compositor.

**Strips.** Every active configured bar (`side != hidden`, thickness > 0) on
each hosted monitor it selects gets one `fl_view_new_for_engine(engine)` view
inside its own layer-shell window, keyed by `(barId, connector)`; several bars
may share one output and edge. Each bar carries its own side, thickness, module
list, placement, and groups (`BarDefinition`), while module options remain
global. A document without `bars` synthesizes one legacy `default` bar from
`outputs.conf` and the top-level module keys; `bars: []` renders no strip
views. `configureBar` stores each bar's side/thickness/layer/namespace/keyboard
and applies it to every strip of that bar, including retained detached ones.
The exclusive zone equals the laid-out strip. Strips are the only surfaces
that may receive the native backdrop effect. When a monitor disappears, its
strips are hidden and detached (blur released, monitor cleared) but their
FlViews are retained; a returning monitor with the same connector reattaches
and remaps those same views, so screen off/on does not finalize a strip
FlView. One strip is retained per `(barId, connector)`, not per event.
`apply_layer_shell` syncs the FlView's cross-axis size request with the strip
band. Reattach and a visible show resize the window to 1×1 before showing,
queue resize down to the FlView leaves plus a draw, and arm a per-map 3 s
watchdog; hide or detach cancels it and resets `first_frame_seen`. Because the
engine's `first-frame` signal fires once per FlView, native sends
`frameRequested` with the view id and map generation; Dart forces a frame and
replies `framePresented`, and native clears the watchdog only when the
generation matches and both window and FlView allocations exceed 1 px.

**Overlays.** Tray menus, tray tooltips, the clock calendar, the weather
forecast panel, the volume slider, and the automatic volume OSD each get an
independent
`fl_view_new_for_engine(engine)` view on its own fullscreen layer-shell
surface. A surface is anchored to the edge opposite the strip so the strip band
remains clickable. It stays hidden until its Dart session is ready, so no
default frame is shown. Menus take exclusive keyboard and the full input
region; tooltips and the volume OSD take no keyboard and an empty input region,
so hovering or showing one cannot steal the pointer or focus. Overlays never
take the native blur effect: an effect on a hidden overlay black-screens it.

**Overlay lifetime.** An overlay surface is hidden, never destroyed: destroying
one finalizes its FlView and this engine releases renderer GL objects without a
current context, so libepoxy aborts (cores 3642484 and 3657022, inside
`tooltipClose`; `menuClose` shares the path). Native keeps one hidden menu
surface per (output, edge, `MenuSurfaceKind`), one hidden tooltip per (output,
edge), and one hidden click-through volume OSD per (output, edge), returning
the same view id on the next open. `MenuSurfaceKind` is required so a view id
never migrates between overlay blocs, and precedence depends on that; the OSD
uses its own `"osd"` kind in the click-through array so it never shares a view
id with a tooltip. Monitor removal hides and detaches only that output's
overlays and monitor add reattaches them by connector; FlViews are never
destroyed while the bar runs. The cost is up to six retained menu views plus
one tooltip and one volume OSD per output, tracked as a memory risk in
`performance.md`.

**Overlay coordination.** One app-owned `OverlayCoordinator` arbitrates the
modal menu blocs, calendar, weather forecast, and volume slider, plus the
tooltip. Those are
modal except for the tooltip: at most one modal owns the slot, and an open
modal excludes tooltips. A modal request closes the active tooltip first, then
the previous modal; a tooltip request behind a modal is refused. Same-kind
requests retarget or replace their own surface without touching another kind.
Dismissals are generation-safe and bounded by a short timeout; failed opens,
dismissals, closes, and retained-view clears release the claim. The automatic
volume OSD is non-modal and click-through, so it stays outside the coordinator:
it has its own surface kind, appears over other surfaces without dismissing
menus or tooltips, and never takes keyboard focus.

**Settings.** The settings process creates its window with
`fl_view_new(project)`, registers plugins on that view, and builds one `View`
for the single reported view. It has no bootstrap surface, no strips, and no
bar engine. Settings mode registers as `org.trickster.settings` (the bar stays
`G_APPLICATION_NON_UNIQUE`); a second `--settings` launch activates the live
window and exits instead of starting another engine.

## Surface reconciliation

**Current.** `didChangeMetrics` rebuilds the root and schedules a reconcile;
`outputsChanged` and monitor hotplug do the same. Overlay views stay hosted
independently of strip surfaces. `_synchronize` is serialized with
`_scheduleApply`: a request that arrives mid-pass keeps only the latest config
or reconcile flag and runs once after the in-flight pass.

The desired surfaces are every active bar × every live monitor it hosts,
keyed by `(barId, connector)`. Reconcile diffs that against native
`stripSurfaces`:

- desired and present → keep the surface and its view;
- present but its bar was removed, hidden, stopped hosting that connector, or
  duplicated → destroy it;
- desired but missing → create it with `surfaceCreate {barId, connector}`;
- a detached strip retained for a returning monitor stays until its bar is
  removed, hidden, or stops hosting the connector.

`configureBar` is issued for every configured bar on each apply. A bar whose
own side or thickness changed (or every active bar when session layer,
namespace, or keyboard changed) takes the disruptive path: its live strips
are destroyed before configureBar recreates them, because applying a new size
to a mapped strip makes GTK wait for a frame at the new size while Flutter
still renders the old one, which aborts; the engine survives on the bootstrap
view. Unrelated bars keep their surfaces. Each Flutter view maps back to its
`(barId, connector)` surface, and the strip renders that bar's `BarDefinition`
(modules, placement, groups) while module options remain global.

The strip grows past its configured thickness when the zones wrap, and asks
for a new surface thickness once per distinct target. A hidden bar sets
thickness 0 (and is not given surfaces); its exclusive zone is released before
the surface is destroyed.

## State graph

**Current.** `flutter_bloc` carries every piece of observable state in both
processes: explicit events and states, one `BlocProvider` per seam, reads
through `watch`, `select`, or `BlocBuilder`. Cubits, `ChangeNotifier`,
`InheritedNotifier`, and `setState` for state another widget or the control
socket can observe are forbidden. Only per-frame widget-local details
(animation controllers, hover and press flags) stay in `State`.

`ModuleScope` builds one provider per module enabled by any effective bar
(`BarSettings.bars` when defined, else the legacy top-level module keys) and
nothing for a disabled one; `bars: []` creates no module blocs. GPU and VRAM
are the exception: they share one `GpuBloc`, with the sampler reading only the
fields any bar enables. Shared services — settings document, wallpaper accent,
tray menus, tooltips, calendar, weather forecast, volume slider, automatic
volume OSD — are blocs too. The settings application carries its own blocs under the same rule.

`BarSettings.moduleStations` resolves `module_groups` against `modules`:
enabled members keep stored order, a group takes the first enabled member's
zone and the earliest enabled member's position, and groups with fewer than
two enabled members dissolve to ordinary stations. The strip renders a group
as one `ModuleGroupPill` with a single `SystemBarEntrance`, a `PillCardScope`
that makes member `SystemBarCard`s bare inside the shared card, and
`CrossedCrescentDivider` marks between adjacent currently non-empty members
(empty members are resolved before the card so they leave no gap). The
settings modules page edits the same list through `ModulesGroupCreated`,
`ModulesGroupJoined`, `ModulesGroupMemberRemoved`, and
`ModulesGroupUngrouped`, which preview and save through the shared
`DebouncedSaver`; `ModulesReset` clears groups too. A one-member group is
stored so the New group drop target can keep a freshly created group open for
its next drop, while the station resolver still dissolves it to an ordinary
module. Group rows and the New group target are DragTargets that own the drop,
suppress the zone insertion preview while hovered, and reject disabled-origin
drags.

Measurement metric pills share a caption slot: `metric_icons.dart` maps each
supported module to a Lucide glyph (clock and workspaces keep their text/rail
presentation), `networkMetricIcon` and `batteryMetricIcon` select state-aware
variants, and `LoadMeter.icon`/`showLabel` paints the glyph alone for generic
captions or beside configured device/custom text. Tooltips and semantics
always retain the full readable label.

States that cross a process, control-socket, or diagnostic boundary are
JSON-shaped. The convention lives on the state's model type
(`BatteryStatus`, `CpuSample`, `RamSample`, `TemperatureSample`, `DiskSample`,
`NetworkSample`, `KeyboardLayoutState`, `GpuState`, `WorkspacesState`, and
peers), not on every bloc class.

Debug and profile builds trace every bloc event, transition, error, and
lifecycle to stderr through `TricksterObserver`; release stays silent. Read
the transcript to verify behavior, not pixels.

## Capability contracts

**Layer shell.** The strip is a `zwlr_layer_shell_v1` client through
`gtk-layer-shell`. Without the protocol there is no bar surface; never fall
back to an X11 or managed toplevel.

**Backdrop blur.** The host must advertise `ext-background-effect-v1` **and**
the blur capability bit. A manager global alone is not enough. The effect is
set per strip as a region of pill rectangles; overlays are excluded. Without
the capability the pills paint a translucent gradient and no native effect.
The registry stays alive: removing the manager destroys every strip, overlay,
and settings effect, drops the proxy, and announces `blurChanged` false; a
re-advertised manager rebinds and re-announces support so Dart re-sends its
cached regions. The settings toplevel sets its RGBA visual and requests the
effect as soon as its Wayland surface exists; it does not gate that setup on
the one-shot capability probe, because the probe can return before the
manager's `capabilities` event. Without a manager or compositor support the
apply call no-ops.

**Seat idle.** Native binds every advertised `wl_seat` at version 1 and
creates one inhibitor-aware `ext-idle-notify-v1` notification per seat with a
60 s timeout. The observer reads no input devices and never installs an
inhibitor. The aggregate is idle only when at least one seat is bound and
every seat has a live notification reporting idle; any resume, seat removal
or reset, or notifier loss falls back to false. Late seats bind, removed
seats are destroyed, and a new notifier recreates notifications for the bound
seats. A missing protocol means samplers keep their normal cadence. The
settings process does not install the observer.

**Sink volume.** The default sink is watched over PipeWire while the media
module is configured. Production `PipeWireVolume` handles share one
process-wide core and reference-count it: the native watcher starts on the
first handle and stops on the last, so an overlapping retiring media bloc
cannot stop a live replacement or clear its method-channel handler, and a new
listener receives the core's latest reading; an explicit channel keeps an
isolated core for tests. The watcher tracks the bound metadata, node, and
device global ids; every proxy carries removed/destroy watches, so a global
removal clears its reading and a re-advertised default binds a fresh proxy.
There is no second volume watcher: `VolumeOsdBloc` is driven by the same
`SinkVolumeBloc` transitions around each strip when `media.volume_osd` is
enabled, ignores the first reading, startup/active-only changes, and
non-change samples, shows or refreshes a click-through bottom-centered OSD
card with a centered column — accent-colored volume glyph, percentage, optional
muted label, and accent-filled level track — and auto-hides it after about
1.5 s.

**Control socket.** One server owns
`$XDG_RUNTIME_DIR/trickster/control.sock`. A live socket is probed before
binding; only a socket this server owns is unlinked on dispose. An accept
stream that errors or closes is rebound after a capped 500 ms–30 s backoff;
dispose cancels the retry, and a live foreign owner is never stolen.

**Network link.** The kernel slice owns one selected interface. Identity and
medium come from `/sys/class/net` (a `device` link marks a physical interface;
auto mode excludes loopback, bridges, bonds, container veths, and tunnels),
IPv4/IPv6 default routes come from `/proc/net/route` and
`/proc/net/ipv6_route`, and counters come from `/proc/net/dev`. A pinned
`network.interface` bypasses auto selection, including for a virtual interface.
The sampler runs at 1 Hz, pauses with the seat, rebaselines on resume, and
reports null rates on the first sample, a counter reset, or an interface/link
change. It never aggregates interfaces and never spawns `nmcli`/`iw`.
NetworkManager (preferred) or iwd is read directly over the system D-Bus when
it owns the bus, adding SSID, signal, band, and connectivity state; owner
changes rebuild or clear that metadata plane, and the kernel reading remains
the fallback when neither service is present.

**Wallpaper accent.** When `accent_source` is `wallpaper`, the bar samples each
output's awww/swww cache image and falls back to a bounded `grim` strip capture
for outputs without one. `vibrantCandidates` filters near-gray and dark
pixels, groups them in RGB with deterministic farthest-point initialization
and bounded k-means, scores clusters by saturation/value vibrancy and contrast
against the dominant background rather than raw population, dedupes by
weighted RGB distance, and returns up to five canonical seeds strongest-first;
an animated GIF contributes its first frame. Setting
`appearance.accent_image` samples that one bounded image for every output and
skips the cache watcher and `grim`; clearing it returns to wallpaper/screenshot
sampling. Settings reads the bar's control `status` for candidates on focus,
resume, save, and cache changes (no interval poll) and sends a new image path
through `WallpaperAccentEnabled`.

## Workspaces

**Current.** The workspace rail is an honest replacement for Denial's native
workspace state. Three backends are implemented and auto-detected:

- Sway/i3 IPC over the Unix socket: event stream plus one-shot commands.
- Hyprland: `.socket.sock` for one-turn commands, `.socket2.sock` for events.
- niri: the JSON event stream and one-shot action connections.

All three are event-driven; there is no interval poll. The rail mirrors the
workspaces the compositor places on each output. Focus requests use a
dedicated one-shot connection so the event stream stays subscribed.

**Decision.** `ext-workspace-v1` is deferred. The protocol gives event-driven
workspace state, but it exposes no occupied bit while the rail renders
occupied and empty pips. Switching Hyprland off the JSON IPC backend would
regress the rail. Revisit only if the protocol gains occupancy or the pip
model stops needing it.

**Gap.** River and COSMIC are layer-shell hosts, not implemented workspace
backends. Do not describe them as supported rails.

## Apps

**Current.** The `apps` module reuses the same compositor backends as
`workspaces` for window identity, focus, close, and workspace moves, and reads
freedesktop desktop entries from the XDG `applications` roots for pins and
launcher metadata. `ModuleScope` builds one `WorkspaceMonitor` and shares it
between `WorkspacesBloc` and `WindowsBloc`: `start` is idempotent, and the
host — not either bloc — disposes it. Pins are `AppPin` entries (`desktop_id`
plus a cached name, icon, and `wm_class`) in `apps.pins`; the bar's overlay
menu and the settings pin editor write the same list through the settings
document. Icons resolve through the XDG icon roots using deterministic
theme-path probes before the recursive scan (that scan's 20,000-entity budget
can exhaust before `hicolor` on a large theme set), with a window-class
fallback for unmatched entries, and decode through `PipArtworkCache`. The
settings editor loads the catalog once when its panel opens and filters in
memory; already-pinned desktop ids are excluded from its candidates.

**Unified Apps module.** `apps` is the single module for system-tray items,
pinned launchers, and running windows; there is no separate `tray` module
in the catalog. `ModuleScope` provides one `TrayBloc` whenever `apps` is
enabled, and the strip always renders `AppsTrayPill`: tray items, then one
apps segment, separated by a single accent-colored tray|apps divider rendered
only when both sides are non-empty. The divider is a genuinely crossed
twin-crescent X: two slender, pointed accent crescents tilted on opposite
diagonals (±40 degrees) with coincident bounding centers overlapping at the
middle, so the strokes visibly intersect like an X (16x22 px centered in the
22 px band on a horizontal strip, rotated to 22x16 px on a vertical strip,
keyed `apps-tray-divider`). The apps
segment contains every visible pinned launcher in config order, whether idle
or running, followed by unpinned running windows with no second divider. Every
running app cell paints an accent-colored crescent-moon running indicator with
a clear ~2 px gap, using the pill's `accent.color`: a running pin uses
`apps-running-<desktopId>`, stays in place, and wraps the bottom (thick at
bottom center, pointed tips up the sides) while its windows are not duplicated
as separate running icons; each unpinned running window uses
`apps-window-running-<windowId>` and wraps the right side (vertically oriented,
thick at right-middle, pointed tips top and bottom). All app cells are 22x22
with a 10x10 icon. Each tray item represents a running tray app and paints the
inverted top crescent (thick at top center, pointed tips down the sides, keyed
`tray-running-<itemId>`) in the same 22x22 cell; tray icons shrink from 18 px
to 10 px to keep the same ~2 px inner gap (11 px would leave ~1.3 px and 12 px
~0.6 px at the top corners). Each `_AppCell` owns a per-cell
`AnimationController` (single ticker, disposed on unmount) with three motions.
Clicking an idle pin to launch fires `AppsLaunchRequested` immediately, never
awaiting the animation, while one pendulum plays and settles back to idle.
A newly shown running indicator (idle pin becoming running, a running window
cell appearing) plays one 800 ms circular 360-degree orbit and settles to its
static bottom/right crescent. Attention/urgency loops a pendulum: the crescent
rocks from 3/4 amplitude on one side to 3/4 on the other, grows through 5/6 and
full 3/4-pi sweep, then reverses back to 3/4 on a smooth cosine envelope.
Tray `SystemTrayStatus.needsAttention` pendulums its top crescent (keyed
`tray-attention-<itemId>` over `tray-running-<itemId>`); an urgent unpinned
window pendulums the right crescent, and an urgent window matching a pin
pendulums the bottom crescent. `resolveAppsTraySegments` prefers an urgent
window as the running-pin match (then focused) so that state reaches the pin.
`WindowInfo.urgent` is populated by Hyprland `j/clients` (`urgent`), Sway
`get_tree` (`urgent`), and niri windows (`is_urgent`), serialized in
`toJson`/`fromJson`, while workspace urgency stays derived from the existing
compositor joins. MediaQuery `disableAnimations` skips orbit and pendulum
motion while keeping static crescents; tray attention then falls back to the
bottom-center static dot clear of the top crescent. Icons in both app and tray
cells pop out at 2x on hover (150 ms ease-out) through the pill's own
unclipped sizing `Overlay` and `OverlayPortal`/`CompositedTransformFollower`:
the enlarged copy paints above sibling cells and card chrome at highest
z-order, unclipped by the cell or pill, while the original icon stays in the
fixed 22x22 layout so neighbours and hit targets never move; 2x of the 10 px
icon is 20 px, inside the 32 px strip band. `disableAnimations` suppresses the
pop-out scale. Clicking an
idle pin launches it; clicking a running pin focuses its focused or first
matching window; right-click keeps the pin menu. Closing the last matching
window clears the indicator, and unpinned windows keep focus-workspace, close,
send-to-workspace, and pin menus. Tray preference hides both the matching pin
and its running windows. Dedupe uses `trayItemIdentities` (title, icon
name, and non-unique StatusNotifier id parts; `:1.23` unique bus names and
generic SNI bus names are ignored) against normalized app identities, with
exact matches or containment on both sides of at least four characters. The
shared identity helpers live in `lib/src/services/tray_app_match.dart`;
`AppsBloc.desktopForTrayItem` and `AppsBloc.pinForTrayItem` reuse them
synchronously once the catalog has loaded (null before that and on no match).
`TrayMenuSurface` appends a separator and a keyed pin/unpin footer after the
tray item's own D-Bus entries when a current pin matches (Unpin removes it via
`SettingsAppsPinsChanged`) or an installed desktop entry matches (Pin appends
without duplicating a desktop id, then dismisses the menu); no match omits the
footer, and items with no D-Bus menu keep the native context menu, leaving the
settings pin editor as the fallback. Disabling Apps removes the entire
tray/pins/running cluster and disposes the tray bloc; enabling it restores all
three. Legacy `settings.json` documents listing `tray` migrate on decode:
`apps` takes the tray position when absent, a document listing both keeps
`apps` once and drops `tray`, and a legacy tray `module_placement` maps to
`apps` only when `apps` has no explicit placement. `defaultModuleZone('apps')`
leads the strip. The standalone `TrayPill` and `AppsPill` widgets remain only
for direct component tests; `AppsPill` follows the same stable-pin
indicator/no-divider model.

## Logging

**Current.** Both processes install a process-wide `RuntimeLog` before CLI
parsing, binding, or config load, and the native runner installs a `g_log`
writer plus a Wayland client log handler at the top of `main.cc`. Both write
the same append-only file, one `O_APPEND` record per line, so neither
truncates the other: `TRICKSTER_LOG_FILE`, then
`$XDG_STATE_HOME/trickster/trickster.log`, then
`$HOME/.local/state/trickster/trickster.log`, with
`$XDG_RUNTIME_DIR/trickster.log` and `/tmp/trickster.log` as fallbacks before
stderr. Each file caps at 1 MiB with one `.1` backup; rotation happens before
an append that would cross the cap. Dart routes `FlutterError`,
`PlatformDispatcher.onError`, zone errors, and explicit `logError`/`logWarn`
sites through it; native routes GLib/GTK/Wayland records. Records are tagged
`[bar]`, `[settings]`, or `[native]`, and one startup INFO line names the
chosen path. The logger is intentionally alive until process exit and owns no
subscription, timer, or D-Bus name. Debug/profile transcripts still go to
stderr through `TricksterObserver`; release writes only state changes and
errors.

## Transport

**Current.** The bar's control server speaks one JSON request line and one
JSON reply line. It serves `version`, `status`, `reload`, settings read/write,
and outputs read/write. The settings application prefers the socket and falls
back to the file transport on the first `ControlSocketException`, including a
save after the bar exits. The fallback is sticky for the session; there is no
mid-session re-probe. Both paths implement the same transport interfaces and
the revision retry stays in `NativeSettingsStore`.

One settings revision line covers both processes and the bar's own writes (the
media pill's mode cycle). A revision mismatch is a `SettingsRevisionConflict`;
the store adopts the latest disk document and the editor asks the user to
retry, rather than resending a stale whole snapshot. It never keeps a document
history.

**D-Bus tray.** The StatusNotifier service owns one session client per
connection and still runs on the UI isolate. Its UI boundary is
`StatusNotifierClient`: tray models live in `status_notifier_models.dart`,
icon-file/SVG decoding lives in `tray_icon_decoder.dart`, and the service keeps
D-Bus pixmap decoding and icon-path resolution. Because Apps owns the tray,
tray items feed `AppsTrayPill`'s tray segment whenever `apps` is enabled; no
separate tray module or pill exists. `TrayBloc` depends on the
interface; production defaults to the worker proxy while the local service is
retained for tests and injected use. A transport failure discards that client,
recreates the watcher endpoint and signal subscriptions, re-registers the
preserved item addresses, and clears stale items and pending refreshes. A
cheap `GetId` heartbeat detects a silent bus drop.

**StatusNotifier worker.** `StatusNotifierWorkerProxy` spawns one
`trickster-sni-worker` isolate that owns the only `DBusClient`, watcher
endpoint, registrations, property/menu parsing, and heartbeat. Bounded
protocol payloads carry commands, replies, snapshots, menu entries, and icon
payloads; icon-name paths cross as paths and are decoded by `TrayIconDecoder`
on the UI isolate. The proxy spawns the worker only when the Apps module's
`TrayBloc` receives `TrayStarted`, respawns after isolate death with
1 s→30 s capped backoff, and sends a dispose command before killing it.
Disabling Apps creates no tray bloc or worker. Live tray verification remains
deferred.

**MPRIS worker.** MPRIS runs in a dedicated widget-free worker isolate: its
service and only DBusClient live there, snapshots cross back as JSON-compatible
`MprisPlaybackState` maps, and controls/recovery travel to the worker as
commands. A transport failure cancels its owner/properties subscriptions,
clears the active player, emits unavailable, then re-subscribes and
rediscovers on a fresh client inside the worker. Its 60 s refresh remains the
only discovery cadence. The UI proxy spawns the worker only when the media
module starts. If the isolate errors, exits, or fails during startup, the
proxy fails pending requests, tears down that connection, emits unavailable,
and respawns once per attempt with 1 s→30 s backoff and a single in-flight
spawn. It preserves the recovery-paused flag for the replayed `start`, resets
the backoff after a valid state snapshot, and never respawns for a normal
worker command or an in-worker D-Bus failure. Dispose cancels the retry and
kills the worker.

## Resource ownership

**Current.** Ownership is split so every long-lived object has one owner:

- Native runner: engine, bootstrap/strip/overlay views, layer-shell windows,
  blur effect and regions, idle registry/seats/notifier, PipeWire capture
  stream, and the single native sink-volume watcher.
- Dart bar app: config watcher, control server, overlay coordinator and blocs
  (tray menu, calendar, weather forecast, volume slider, volume OSD, tooltip),
  wallpaper accent
  bloc, the process-wide reference-counted sink-volume core, settings and
  outputs transports.
- MPRIS worker isolate: `MediaPlayerService`, its DBusClient, snapshots, and
  recovery timers; only JSON-compatible state and command replies cross back.
- Module blocs: their sampler, D-Bus client, socket, worker isolate, or timer.
- `PipArtworkCache`: process-wide bounded cache, intentionally alive until
  process exit.

The bar app's post-frame startup is mounted-guarded: a dispose before the
first callback constructs no config watcher or control server, so dispose owns
only resources that actually exist.

A service may be shared, but its dispose path must still be owned by the bloc
or scope that created it. The native runner owns resources Dart cannot see:
overlay surfaces are retained for reuse, and removing a monitor hides and
detaches only that output's overlays until a returning connector reattaches
them.

A module `*Stopped` event is terminal for its bloc: the bloc marks itself
stopped, cancels its snapshots subscription, and disposes its
sampler/service/monitor/worker exactly once. Later Started, Paused, Resumed,
sample, focus, or refresh events are ignored, and `close()` after a stop must
not dispose twice. Closing without a stop keeps the normal teardown. No
production path emits `Stopped` today.

## Non-goals

Not a compositor, not a Quickshell config, not a Denial component, not a
general Flutter application. See `AGENTS.md` for the authoritative list.
