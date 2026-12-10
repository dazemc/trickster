import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:trickster/src/app.dart';
import 'package:trickster/src/bootstrap.dart';
import 'package:trickster/src/cli.dart';
import 'package:trickster/src/config/store.dart';
import 'package:trickster/src/logging.dart';
import 'package:trickster/src/platform/layer_shell.dart';
import 'package:trickster/src/settings/app.dart';
import 'package:trickster/src/state/capabilities_bloc.dart';
import 'package:trickster/src/state/observer.dart';
import 'package:trickster/src/state/outputs_bloc.dart';
import 'package:trickster/src/state/seat_idle_bloc.dart';
import 'package:trickster/src/state/session_bloc.dart';
import 'package:trickster/src/state/settings_bloc.dart';

Future<void> main(List<String> args) async {
  // First action: a logger exists before CLI parsing, binding, or config load,
  // so a startup failure can never be lost with stderr.
  final log = RuntimeLog.install(tag: runtimeLogTag(args));
  installRuntimeErrorHandlers(log);

  // Compile-time only: holds one glyph of each Lucide weight font so the icon
  // tree shaker subsets all seven in a release build instead of bundling the
  // unused stroke weights whole. No runtime work; must stay reachable so the
  // references survive tree shaking.
  LucideIcons.forceCompileTimeTreeShaking();

  // The zone catches synchronous and unhandled asynchronous errors; framework
  // errors arrive through FlutterError.onError and engine errors through
  // PlatformDispatcher.onError. The three sinks are disjoint, so a handled
  // error is not recorded twice.
  await runZonedGuarded(
    () async {
      await _run(args, log);
    },
    (error, stack) {
      log.error(error, stack: stack);
    },
  );
}

Future<void> _run(List<String> args, RuntimeLog log) async {
  final cli = Cli.parse(args);
  // Correct the raw-argument tag once parsing has succeeded.
  log.tag = cli.settings ? 'settings' : 'bar';
  if (cli.help) {
    stdout.write(Cli.usage);
    // The native GTK loop outlives main(), so CLI answers must exit the
    // process rather than return into it.
    exit(0);
  }
  if (cli.version) {
    stdout.writeln(Cli.versionText);
    exit(0);
  }
  if (cli.check) {
    await _check(cli);
    return;
  }
  // One line names the file (or stderr fallback) the human should read.
  log.announce();
  WidgetsFlutterBinding.ensureInitialized();
  installObserver();
  if (cli.settings) {
    // Resolve once here: the settings process must edit the exact outputs
    // document the bar read, whether that path came from `--config`, the
    // process environment, or session.conf.
    runWidget(
      TricksterSettingsApp(
        paths: Bootstrap.resolvePaths(configPath: cli.configPath),
      ),
    );
    return;
  }
  // Native caches the last idle event; seed the bloc from it so CPU/GPU never
  // take an unpaused sample while the seat is already idle.
  final initialSeatIdle = await _probeSeatIdle();
  final runtime = Bootstrap.load(configPath: cli.configPath, edge: cli.edge);
  // One settings transport for the whole bar: the control socket serves the
  // settings application from it, and the media pill persists its mode
  // through the same instance so revisions never race each other.
  final settingsTransport = FileSettingsTransport(File(runtime.paths.settings));
  final settingsStore = NativeSettingsStore(settingsTransport);
  // Config blocs live above the app; ModuleScope (inside TricksterApp)
  // builds one provider per enabled module below SettingsBloc so live
  // reloads can add and remove module blocs with the module list.
  //
  // runWidget, not runApp: the native runner creates one FlutterView per
  // layer surface and TricksterApp builds a View for each.
  runWidget(
    MultiBlocProvider(
      providers: [
        BlocProvider(
          create: (_) => SettingsBloc(
            runtime.settings,
            (settings) async {
              await persistMediaMode(settingsStore, settings.media.mode);
            },
            (settings) async {
              await persistAppsPins(settingsStore, settings.apps.pins);
            },
          ),
        ),
        BlocProvider(create: (_) => SessionBloc(runtime.session)),
        BlocProvider(create: (_) => OutputsBloc(runtime.outputs)),
        BlocProvider(
          create: (_) =>
              CapabilitiesBloc()..add(const CapabilitiesProbeRequested()),
        ),
        BlocProvider(
          create: (_) =>
              SeatIdleBloc(initial: SeatIdleState(idle: initialSeatIdle))
                ..add(const SeatIdleProbeRequested()),
        ),
      ],
      child: TricksterApp(
        initial: runtime,
        settingsTransport: settingsTransport,
      ),
    ),
  );
}

Future<bool> _probeSeatIdle() async {
  try {
    return await LayerShell().seatIdle().timeout(
      const Duration(seconds: 1),
      onTimeout: () => false,
    );
  } on Object {
    return false;
  }
}

Future<void> _check(Cli cli) async {
  var failed = false;
  void ok(String name, String detail) => stdout.writeln('ok    $name: $detail');
  void bad(String name, String detail) {
    failed = true;
    logError('fail  $name: $detail');
  }

  final display = Platform.environment['WAYLAND_DISPLAY'];
  if (display == null || display.isEmpty) {
    bad('wayland', 'WAYLAND_DISPLAY is unset');
  } else {
    ok('wayland', display);
  }

  try {
    // Strict: a preflight must fail on an unparseable file, while the bar
    // itself starts lenient and keeps last-good state.
    final runtime = Bootstrap.load(
      configPath: cli.configPath,
      edge: cli.edge,
      strict: true,
    );
    if (runtime.outputsError case final error?) {
      bad('outputs.conf', error);
    } else if (runtime.outputsWarning case final warning?) {
      bad(
        'outputs.conf',
        'live document invalid ($warning); recovered from outputs.conf.prev',
      );
    } else {
      ok(
        'outputs.conf',
        '${runtime.outputs.side.name},${runtime.outputs.thickness.round()}',
      );
    }
    if (runtime.settingsError case final error?) {
      bad('settings.json', error);
    } else {
      ok('settings.json', 'revision ${runtime.settings.revision}');
    }
  } on Object catch (error) {
    bad('config', '$error');
  }

  try {
    WidgetsFlutterBinding.ensureInitialized();
    final layer = LayerShell();
    final supported = await layer.isSupported();
    if (supported) {
      ok('layer-shell', 'zwlr_layer_shell_v1 advertised');
    } else {
      bad('layer-shell', 'compositor does not advertise zwlr_layer_shell_v1');
    }
    if (await layer.blurSupported()) {
      ok('blur', 'ext-background-effect blur capability advertised');
    } else {
      ok('blur', 'not advertised (translucent fill)');
    }
    var idle = false;
    try {
      idle = await layer.idleSupported();
    } on Object {
      idle = false;
    }
    if (idle) {
      ok('idle-notify', 'ext-idle-notify-v1 advertised');
    } else {
      ok('idle-notify', 'not advertised (samplers keep running)');
    }
    final outputs = await layer.outputs();
    if (outputs.isEmpty) {
      bad('outputs', 'no monitors reported');
    } else {
      ok('outputs', outputs.map((output) => output.name).join(', '));
    }
  } on Object catch (error) {
    bad('layer-shell', '$error');
  }

  // The native GTK loop outlives main(), so the check must end the process.
  exit(failed ? 1 : 0);
}
