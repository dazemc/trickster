import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:trickster/src/config/settings.dart';
import 'package:trickster/src/services/network.dart';
import 'package:trickster/src/services/temperature.dart';
import 'package:trickster/src/settings/availability.dart';
import 'package:trickster/src/settings/availability_loader.dart';

List<String> _modules(List<ModuleAvailability> list) => [
  for (final entry in list) entry.module,
];

void main() {
  test('probe reports every missing reason in strip order', () {
    final unavailable = probeModuleAvailability(
      settings: const BarSettings(
        disk: DiskOptions(path: '/definitely/missing'),
        network: NetworkOptions(interface: 'missing0'),
      ),
      hasBattery: () => false,
      hasGpuUsage: () => false,
      hasVram: () => false,
      hasTemperature: () => false,
      hasDisk: () => false,
      hasNetwork: () => false,
      hasKeyboardLayoutBackend: () => false,
      hasBacklight: () => false,
    );
    expect(_modules(unavailable), [
      'gpu',
      'vram',
      'temperature',
      'disk',
      'keyboard_layout',
      'brightness',
      'battery',
      'network',
    ]);
    expect(unavailable.map((entry) => entry.reason), [
      ModuleUnavailableReason.noGpu,
      ModuleUnavailableReason.noVram,
      ModuleUnavailableReason.noTemperature,
      ModuleUnavailableReason.noDisk,
      ModuleUnavailableReason.noKeyboardLayoutBackend,
      ModuleUnavailableReason.noBacklight,
      ModuleUnavailableReason.noBattery,
      ModuleUnavailableReason.noNetwork,
    ]);
  });

  test('availability answers with the same fields compare equal', () {
    List<ModuleAvailability> probe() => probeModuleAvailability(
      hasBattery: () => false,
      hasGpuUsage: () => true,
      hasVram: () => true,
      hasTemperature: () => true,
      hasDisk: () => true,
      hasNetwork: () => true,
      hasKeyboardLayoutBackend: () => true,
      hasBacklight: () => true,
    );

    final first = probe();
    final second = probe();
    expect(first, second);
    expect(first.single, second.single);
    expect(first.single.hashCode, second.single.hashCode);
    expect(
      first.single,
      isNot(
        const ModuleAvailability(
          module: 'battery',
          reason: ModuleUnavailableReason.noNetwork,
        ),
      ),
    );
  });

  test('probe is empty when every seam reports available', () {
    expect(
      probeModuleAvailability(
        hasBattery: () => true,
        hasGpuUsage: () => true,
        hasVram: () => true,
        hasTemperature: () => true,
        hasDisk: () => true,
        hasNetwork: () => true,
        hasKeyboardLayoutBackend: () => true,
        hasBacklight: () => true,
      ),
      isEmpty,
    );
  });

  test('probe isolates a single missing sensor', () {
    final unavailable = probeModuleAvailability(
      hasBattery: () => true,
      hasGpuUsage: () => true,
      hasVram: () => true,
      hasTemperature: () => false,
      hasDisk: () => true,
      hasNetwork: () => true,
      hasKeyboardLayoutBackend: () => true,
      hasBacklight: () => true,
    );
    expect(_modules(unavailable), ['temperature']);
    expect(unavailable.single.reason, ModuleUnavailableReason.noTemperature);
  });

  test('a machine without GPU usage reports the GPU row, not VRAM', () {
    final unavailable = probeModuleAvailability(
      hasBattery: () => true,
      hasGpuUsage: () => false,
      hasVram: () => true,
      hasTemperature: () => true,
      hasDisk: () => true,
      hasNetwork: () => true,
      hasKeyboardLayoutBackend: () => true,
      hasBacklight: () => true,
    );
    expect(_modules(unavailable), ['gpu']);
    expect(unavailable.single.reason, ModuleUnavailableReason.noGpu);
  });

  test('a usage-only GPU is available and does not report VRAM missing', () {
    final unavailable = probeModuleAvailability(
      hasBattery: () => true,
      hasGpuUsage: () => true,
      hasVram: () => false,
      hasTemperature: () => true,
      hasDisk: () => true,
      hasNetwork: () => true,
      hasKeyboardLayoutBackend: () => true,
      hasBacklight: () => true,
    );
    expect(_modules(unavailable), ['vram']);
    expect(unavailable.single.reason, ModuleUnavailableReason.noVram);
  });

  test('GPU usage probe reads a busy file but not VRAM-only memory files', () {
    final root = Directory.systemTemp.createTempSync('trickster-drm');
    addTearDown(() => root.deleteSync(recursive: true));
    final card = Directory('${root.path}/card0')..createSync();
    final device = Directory('${card.path}/device')..createSync();
    File('${device.path}/vendor').writeAsStringSync('0x1002\n');
    File('${device.path}/mem_info_vram_total').writeAsStringSync('1024');
    File('${device.path}/mem_info_vram_used').writeAsStringSync('512');
    expect(
      hasGpuUsageSource(
        drmRoot: root.path,
        nvidiaDriverPath: '${root.path}/absent-nvidia',
      ),
      isFalse,
    );

    File('${device.path}/gpu_busy_percent').writeAsStringSync('42\n');
    expect(
      hasGpuUsageSource(
        drmRoot: root.path,
        nvidiaDriverPath: '${root.path}/absent-nvidia',
      ),
      isTrue,
    );

    File('${device.path}/gpu_busy_percent').deleteSync();
    File('${device.path}/vendor').writeAsStringSync('0x10de\n');
    expect(
      hasGpuUsageSource(
        drmRoot: root.path,
        nvidiaDriverPath: '${root.path}/absent-nvidia',
      ),
      isTrue,
    );
  });

  test('a probe read failure is reported as unavailable, never thrown', () {
    final unavailable = probeModuleAvailability(
      hasBattery: () => throw const FileSystemException('permission denied'),
      hasGpuUsage: () => true,
      hasVram: () => true,
      hasTemperature: () => true,
      hasDisk: () => true,
      hasNetwork: () => true,
      hasKeyboardLayoutBackend: () => true,
      hasBacklight: () => true,
    );
    expect(_modules(unavailable), ['battery']);
    expect(unavailable.single.reason, ModuleUnavailableReason.noBattery);
  });

  test('bar status overrides the ambient keyboard probe', () async {
    const offlineProbe = <ModuleAvailability>[
      ModuleAvailability(
        module: 'keyboard_layout',
        reason: ModuleUnavailableReason.noKeyboardLayoutBackend,
      ),
    ];
    final online = await loadModuleAvailability(
      settings: const BarSettings(),
      probe: (_) => offlineProbe,
      request: () async => <String, Object?>{
        'ok': true,
        'state': {
          'keyboard_layout': {'available': true, 'active': 'US'},
        },
      },
    );
    expect(online, isEmpty);

    final offline = await loadModuleAvailability(
      settings: const BarSettings(),
      probe: (_) => const <ModuleAvailability>[],
      request: () async => <String, Object?>{
        'ok': true,
        'state': {
          'keyboard_layout': {'available': false},
        },
      },
    );
    expect(_modules(offline), ['keyboard_layout']);

    final fallback = await loadModuleAvailability(
      settings: const BarSettings(),
      probe: (_) => offlineProbe,
      request: () async => throw StateError('no bar'),
    );
    expect(fallback, offlineProbe);
  });

  test('bar status applies only a well-formed keyboard state', () {
    const offline = <ModuleAvailability>[
      ModuleAvailability(
        module: 'keyboard_layout',
        reason: ModuleUnavailableReason.noKeyboardLayoutBackend,
      ),
    ];
    expect(
      _modules(
        applyBarAvailability(offline, {
          'ok': true,
          'state': {
            'keyboard_layout': {'available': true, 'active': 'US'},
          },
        }),
      ),
      isEmpty,
    );
    expect(
      _modules(
        applyBarAvailability(const <ModuleAvailability>[], {
          'ok': true,
          'state': {
            'keyboard_layout': {'available': false},
          },
        }),
      ),
      ['keyboard_layout'],
    );
    expect(applyBarAvailability(const <ModuleAvailability>[], null), isEmpty);
  });

  test('an available keyboard backend with no active layout stays hidden', () {
    final result = applyBarAvailability(const <ModuleAvailability>[], {
      'ok': true,
      'state': {
        'keyboard_layout': {'available': true, 'active': null},
      },
    });
    expect(_modules(result), ['keyboard_layout']);
    expect(
      result.single.reason,
      ModuleUnavailableReason.noKeyboardLayoutBackend,
    );

    expect(
      _modules(
        applyBarAvailability(const <ModuleAvailability>[], {
          'ok': true,
          'state': {
            'keyboard_layout': {'available': true, 'active': ''},
          },
        }),
      ),
      ['keyboard_layout'],
    );
  });

  test('temperature probe reads a hwmon input', () {
    final root = Directory.systemTemp.createTempSync('trickster-hwmon');
    addTearDown(() => root.deleteSync(recursive: true));
    final chip = Directory('${root.path}/hwmon0')..createSync();
    expect(TemperatureSampler.hasReadableSensor(hwmonRoot: root.path), isFalse);
    File('${chip.path}/temp1_input').writeAsStringSync('42000');
    expect(TemperatureSampler.hasReadableSensor(hwmonRoot: root.path), isTrue);
  });

  test('brightness probe reads an injectable backlight root', () {
    final root = Directory.systemTemp.createTempSync('trickster-backlight');
    addTearDown(() => root.deleteSync(recursive: true));
    List<ModuleAvailability> probe() => probeModuleAvailability(
      hasBattery: () => true,
      hasGpuUsage: () => true,
      hasVram: () => true,
      hasTemperature: () => true,
      hasDisk: () => true,
      hasNetwork: () => true,
      hasKeyboardLayoutBackend: () => true,
      backlightRoot: root.path,
    );

    expect(_modules(probe()), ['brightness']);
    expect(probe().single.reason, ModuleUnavailableReason.noBacklight);

    final panel = Directory('${root.path}/intel_backlight')..createSync();
    File('${panel.path}/brightness').writeAsStringSync('63\n');
    File('${panel.path}/max_brightness').writeAsStringSync('100\n');
    File('${panel.path}/type').writeAsStringSync('firmware\n');
    expect(probe(), isEmpty);

    File('${panel.path}/max_brightness').writeAsStringSync('0\n');
    expect(_modules(probe()), ['brightness']);
  });

  test('disk probe distinguishes a reachable and missing mount', () {
    final root = Directory.systemTemp.createTempSync('trickster-disk');
    addTearDown(() => root.deleteSync(recursive: true));
    expect(hasDiskMount(root.path), isTrue);
    final file = File('${root.path}/inside-mount')..writeAsStringSync('x');
    expect(hasDiskMount(file.path), isTrue);
    expect(hasDiskMount('${root.path}/missing'), isFalse);
    expect(hasDiskMount('relative'), isFalse);
  });

  test('network probe accepts physical and pinned interfaces', () {
    final root = Directory.systemTemp.createTempSync('trickster-net');
    addTearDown(() => root.deleteSync(recursive: true));
    expect(hasNetworkInterface(netRoot: root.path), isFalse);

    final physical = Directory('${root.path}/enp1s0')..createSync();
    Directory('${physical.path}/device').createSync();
    expect(hasNetworkInterface(netRoot: root.path), isTrue);
    expect(hasNetworkInterface(netRoot: root.path, pinned: 'enp1s0'), isTrue);
    expect(hasNetworkInterface(netRoot: root.path, pinned: 'tun0'), isFalse);
    Directory('${root.path}/tun0').createSync();
    expect(hasNetworkInterface(netRoot: root.path, pinned: 'tun0'), isTrue);
  });
}
