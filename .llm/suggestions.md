# Trickster suggestions

Agent-proposed, user-reviewed findings. If you see something the queue, the
constitution, or the code gets wrong — a missed Denial parallel, a performance
trap, a memory risk, a lifecycle miss, a config wart, a docs gap — propose it
here so the next session sees it. Standing rules belong in `AGENTS.md`, not
here.

Non-authoritative: entries inform decisions but bind nothing until the user
escalates them to `.llm/todo.md` (see `AGENTS.md` → Instruction precedence).
Nothing in this file authorizes performance work.

## Rules

- Entries must be **absolutely needed**: they prevent a future mistake,
  unblock queued work, or record a decision with its reason.
- One entry per issue. Keep it to five lines: what, where, why, action.
- Cite symbols and files, never source line numbers.
- Append after every change when a finding meets the bar; findings never live
  only in the transcript.
- Remove an entry in the same change that resolves it.
- At a phase boundary, walk every open entry with the user and settle it —
  keep, condense, move, escalate, or dismiss.

## Lifecycle and ownership

- **Flutter 3.50.2 + NVIDIA: every FlView after the first is black.** `#198260`
  (`87209c93024`) moved the subsurface EGL context to the raster thread;
  `eglMakeCurrent` fails, the strip's Flutter layer paints nothing (blur only).
  3.50.1 renders; per-view engine avoids but breaks one-engine; Mesa EGL masks
  then SIGSEGVs; not fonts/Impeller. https://github.com/flutter/flutter/issues/198260#issuecomment-7583294953

- **3.50 hide/show can leave a black strip.** `#196862`: after
  `gtk_widget_hide`/`show`, GTK replaces the toplevel `wl_surface` and the
  subsurface is not recreated. Trickster hides/shows strips for
  `outputs.conf=hidden` and overlays on map/unmap. Exercise both on 3.50.1;
  fix by destroy/recreate if it reproduces, never speculatively.

- **Hidden overlays stay resident; this engine cannot destroy a FlView.**
  `menuClose`/`tooltipClose`/`osdClose` hide and reuse one surface per (output,
  edge, kind); destroying the view finalizes it with no current GL context and
  libepoxy aborts (cores 3642484/3657022). Measured cost of opening all five
  menu kinds once on one 4K/scale-2 monitor: **+32 MB RSS / +37 MB PSS total
  (~6 MB per kind)**; hidden surfaces release their buffers on unmap. The
  volume OSD adds one retained click-through kind per output edge on top of the
  tooltip; its live delta is unmeasured, so re-measure after first use and
  before adding more kinds. Coalesce kinds or restore destroy-on-close once
  upstream fixes FlView teardown.

- **`pickImageFile` runs a nested GTK main loop.** `gtk_dialog_run` makes the
  settings process re-entrant while the chooser is open. Keep it modal and
  preview-free; move to `GtkFileChooserNative`/portal with a callback if
  flicker or double-open reports appear.

- **gtk-layer-shell 0.10 `respect_close` needs a reproduction.** Since 0.10.0
  compositor `closed` events are ignored unless `gtk_layer_set_respect_close`
  is set. Do not patch speculatively: reproduce a stale strip on output
  removal first, then guard the fix for older installed libraries.

- **The settings output list only loads at startup.**
  `SettingsAppBloc._onLoad` reads `_layerShell.outputs()` once and no resume,
  focus, or metrics path refreshes `availableOutputs`; a monitor plugged in
  while the window is open gets no displays row or appearance chip until
  reopen. Probe on focus/resume or expose a refresh.

## Performance and refresh

- **Settings lifecycle refresh has no widget-level test.** `wallpaperAccentEventFor`
  and the bloc refresh paths are covered, but `TricksterSettingsApp`
  constructs its own blocs, so no test drives `didChangeViewFocus` or app
  resume into a `status` probe. Add injectable seams or a binding test.

- **Enabled-but-unavailable modules still start their blocs and samplers.**
  `BarSettings` defaults to `knownModules`, and `ModuleScope` gates providers
  only on `settings.includes`, so battery, GPU, keyboard, and backlight samplers
  run on machines the settings page marks unavailable. Gate providers on the
  same predicates or seed only available modules.

- **StatusNotifier offload is justified by measured frame-scale stalls.** One
  conforming 128² pixmap parse costs ~5.3 ms p50 on the UI isolate (256²
  ~21.8 ms, 512² ~90.5 ms, AOT), and 32×64² at 10 Hz takes 54% UI CPU. The
  pure-Dart D-Bus parse dominates; `dart:ui`/flutter_svg icon-file decoding is
  ~1.56 ms and stays on the UI isolate. The worker proxy is now the production
  default; the local service remains for tests and injected use. Only live
  tray verification remains before closing this entry.

## Correctness and verification

- **Keyboard availability refreshes on config edits, not on a late backend.**
  `ModulesBloc` now re-probes after `disk.path`/`network.interface` edits and
  saves, but a bar-side keyboard backend that appears after the page opens
  still leaves the row unavailable until the page is reopened. Refresh on a
  control-status change or expose a retry.

- **Equatable 3.0 still compares `runtimeType` at the top level;**
  single-state-per-bloc architecture makes cross-class collisions inert.

- **OpenCode's usage API is experimental.** The module reads
  `$XDG_STATE_HOME/opencode/service.json` and
  `/api/experimental/usage/limits`, both internal OpenCode surfaces that may
  move between releases. If the pill disappears after an upgrade, re-check that
  document and route first.

- **Second-display live checks are still deferred.** The grim accent fallback
  and per-display appearance merged without their two-output checks. When a
  second monitor is available, confirm swatches come from the screencopy
  capture and per-display accents apply.

- **A first launch can still leave the strip invisible.** The 3840x200
  oversize transient is fixed (native thickness ignores requests before the
  measured axis is configured), and a 3 s first-frame watchdog now logs an
  unpresented strip instead of leaving it silent. The remaining risk is the
  3.50 subsurface presentation race: one relaunch of the installed batch
  stayed invisible with real output alpha 0, the next was healthy, and the
  watchdog did not fire in a clean run. Keep the watchdog; if it fires,
  capture the log and relaunch only the process.

- **The outputs watcher cannot match another symlink spelling.**
  `normalizeConfigPath` deliberately leaves links unresolved, so a custom
  outputs parent reported under a different spelling never equals
  `configDocumentFilter`'s live path; file edits and the file fallback miss
  reloads (socket saves still call `reload()`). Compare canonical parents.

## Constitution alignment

These are claims in `AGENTS.md` that the current tree contradicts. They are
proposed amendments only; do not edit `AGENTS.md` without the user's explicit
sign-off.

- **UPower battery.** AGENTS lists battery as UPower in the module set, the
  D-Bus services, and the port list. Current code is a 5 s sysfs sampler with
  no UPower client. Either amend the constitution or queue the UPower port.

- **Per-output frame scheduling.** AGENTS says frame scheduling follows the
  output that hosts the surface. The GTK embedder has one 60 Hz fallback for
  the whole engine and no per-output vsync. Amend the claim to match the
  process-wide frame path.

- **Spring motion.** AGENTS describes a "spring entrance" and "motion springs".
  Current motion is 220 ms `easeOutCubic` with 12 px travel and a 60 ms
  stagger, plus the workspace lens timings; there is no spring simulation.
  Amend the wording.

- **Blanket package stripping.** AGENTS says release packages are stripped and
  that `options=('!strip')` is not the default. Both PKGBUILDs set
  `options=('!strip' '!debug')` and strip only the C++ runner; Dart AOT payloads
  must not be stripped. Amend the policy, not the package.

- **Overlay count.** AGENTS says one transient overlay surface while a tray
  menu is open. The bar creates independent fullscreen overlays for menus,
  tooltips, the calendar, the weather forecast, the volume slider, and the
  automatic click-through volume OSD. Amend the surface description.

- **`LayershellWindowController` does not exist.** AGENTS names it as a
  disposable resource. The tree uses `LayerShell`; there is no such controller
  class. Replace the name with the real native/Dart owners or drop it.
