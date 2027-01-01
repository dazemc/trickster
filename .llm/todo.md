# Trickster TODO

The work list, in build order. `AGENTS.md` is the constitution; this file is
the queue. Remove items as they land — do not check them off, do not let it
rot.

Authorized work only: the queue grants exactly the steps it lists, top-down,
and never overrides the constitution, `.llm/workflow.md`, or the domain notes
(see `AGENTS.md` → Instruction precedence).

Every step is one action with its own done-criterion. Work top-down, one step
at a time: implement it, prove it with `flutter analyze` + `flutter test`
(plus a release build when native code changes), then remove it. Never remove
an untested step; never batch multiple steps into one change.

The `.llm/` reinitialization does **not** authorize performance, refresh,
memory, or lifecycle work. Findings in `.llm/suggestions.md` remain proposals
until the user escalates them here.

Sizes: S <1 day, M 1–3 days, L 3+ days.

## Multi-bar

1. **M — Native: multi-strip surfaces keyed by (barId, connector).** Extend
   the platform channel with `surfaceCreate {barId, connector}`,
   `configureBar {barId, side, thickness, layer, namespace, keyboard}`, and
   `stripSurfaces → [{barId, connector, viewId}]`; key native strips by
   `(barId, connector)`, allow several strips per output/edge, and keep
   overlays keyed by `(monitor, edge, kind)` but taking the edge from the
   triggering bar. Done with native runner tests plus a release build proving
   two strips on one output/edge configure and destroy independently and
   overlays follow the triggering bar's edge.

2. **M — Dart: reconcile strip surfaces and render each bar independently.**
   Drive `surfaceCreate`/`configureBar`/`destroyBar` from `RuntimeConfig.bars`
   keyed by `(barId, connector)`, render each strip from its own
   `BarDefinition.modules`/`modulePlacement`/`moduleGroups` while module options
   stay global, and reconcile reloads per bar so a change to one bar does not
   recreate unrelated strips. Done with widget/bloc tests and runtime proof of
   two independent bars (different sides, thicknesses, outputs, and module
   lists).

3. **M — Settings: manage bars on the Displays page.** Add, remove, reorder,
   and edit bar id, side, thickness, and output connectors from the Displays
   page; saving writes canonical `bars`, existing documents without `bars`
   start from the synthesized legacy bar, and `bars: []` is expressible.
   Done with settings widget tests covering create/remove/reorder/validation
   and persistence through the existing revision-checked store.

4. **M — Settings: per-bar modules on the Modules page.** Select which bar the
   Modules page edits and change that bar's module list, placement, and groups
   without changing other bars; global module options remain shared. Done with
   settings widget tests proving two bars keep independent module layouts
   across save/reload while options stay global.

5. **S — Docs and control status for multi-bar.** Document the `bars` document
   and legacy synthesis on the docs site and expose the effective bars and
   strip surfaces in `tricksterctl status`. Done with control-handler tests
   and docs build/links verified against the tree.
