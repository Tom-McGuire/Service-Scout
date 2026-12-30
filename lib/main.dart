import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:material_ui/material_ui.dart';
import 'package:network_suite_shared/network_suite_shared.dart';
import 'package:provider/provider.dart';

import 'cli/service_scout_cli_runner.dart';
import 'data/repositories/network_services_repository.dart';
import 'data/services/wol/wol_service.dart';
import 'domain/models/launch_adapter_config.dart';
import 'ui/features/dashboard/view_models/network_services_view_model.dart';
import 'ui/features/dashboard/views/network_services_screen.dart';
import 'ui/theme/app_theme.dart';

String? _readArgValue(List<String> args, String flag) {
  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg == flag && i + 1 < args.length) {
      return args[i + 1].trim();
    }
    if (arg.startsWith('$flag=')) {
      return arg.substring(flag.length + 1).trim();
    }
  }
  return null;
}

Future<void> main([List<String> args = const []]) async {
  WidgetsFlutterBinding.ensureInitialized();

  final dataDir = _readArgValue(args, '--data-dir');
  if (dataDir != null && dataDir.isNotEmpty) {
    SuitePaths.setDataDirOverride(dataDir);
  }

  final launchAdapterConfig = LaunchAdapterConfig.fromArgs(args);
  final controlPortStr = _readArgValue(args, '--control-port');
  final controlPort =
      controlPortStr != null ? int.tryParse(controlPortStr) : null;
  final controlHost = _readArgValue(args, '--control-host') ?? '127.0.0.1';
  final controlToken =
      _readArgValue(args, '--control-token') ??
      Platform.environment['SCOUT_CONTROL_TOKEN'];

  // Safely initialize shared database.
  // Will create directory and table if launcher is not installed.
  try {
    await SharedDeviceDatabase.instance.init();
    final mode = await SharedDeviceDatabase.instance.getThemeMode();
    AppTheme.applyThemeMode(mode);
  } catch (e) {
    debugPrint('Shared device database fallback: $e');
  }

  runApp(
    NetworkServicesApp(
      launchAdapterConfig: launchAdapterConfig,
      controlPort: controlPort,
      controlHost: controlHost,
      controlToken: controlToken,
    ),
  );
}

class NetworkServicesApp extends StatefulWidget {
  final NetworkServicesRepository? repository;
  final LaunchAdapterConfig? launchAdapterConfig;
  final NetworkServicesViewModel? viewModel;
  final SharedDeviceDatabase? database;
  final int? controlPort;
  final String controlHost;
  final String? controlToken;

  const NetworkServicesApp({
    super.key,
    this.repository,
    this.launchAdapterConfig,
    this.viewModel,
    this.database,
    this.controlPort,
    this.controlHost = '127.0.0.1',
    this.controlToken,
  });

  @override
  State<NetworkServicesApp> createState() => _NetworkServicesAppState();
}

class _NetworkServicesAppState extends State<NetworkServicesApp>
    with WidgetsBindingObserver {
  late ThemeMode _themeMode;
  late final NetworkServicesViewModel _viewModel;
  late final bool _ownsViewModel;
  StreamSubscription<void>? _dbSubscription;
  Timer? _pollTimer;
  SuiteControlServer? _controlServer;

  SharedDeviceDatabase get _db =>
      widget.database ?? SharedDeviceDatabase.instance;

  ThemeMode get _currentThemeMode =>
      AppTheme.isDark ? ThemeMode.dark : ThemeMode.light;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ownsViewModel = widget.viewModel == null;
    _viewModel = widget.viewModel ??
        NetworkServicesViewModel(
          repository: widget.repository,
          initialAdapterConfig: widget.launchAdapterConfig,
        );
    _themeMode = _currentThemeMode;
    _syncTheme();
    _dbSubscription = _db.onDatabaseChanged.listen((_) => _syncTheme());
    if (!Platform.environment.containsKey('FLUTTER_TEST')) {
      _pollTimer = Timer.periodic(
        const Duration(seconds: 1),
        (_) => _syncTheme(),
      );
      unawaited(_startControlServer());
    }
  }

  Future<void> _startControlServer() async {
    final server = SuiteControlServer(
      appId: 'service-scout',
      version: serviceScoutVersion,
      port: widget.controlPort ?? SuiteControlPorts.serviceScout,
      host: widget.controlHost,
      mode: 'gui',
      authToken: widget.controlToken,
      runtimeRegistry: SuiteRuntimeRegistry(),
      onStatus: () => {
        'selectedAdapter': _viewModel.selectedInterface?.ip,
        'dns': {
          'running': _viewModel.dnsStatus.isRunning,
          'port': _viewModel.dnsPort,
          'recordCount': _viewModel.dnsRecords.length,
        },
        'ntp': {
          'running': _viewModel.ntpStatus.isRunning,
          'port': _viewModel.ntpPort,
        },
        'dhcp': {
          'running': _viewModel.dhcpStatus.isRunning,
          'port': _viewModel.dhcpPort,
          'leaseCount': _viewModel.dhcpLeases.length,
        },
        'mdns': {
          'running': _viewModel.mdnsStatus.isRunning,
          'serviceCount': _viewModel.mdnsServices.length,
        },
        'logCount': _viewModel.filteredLogs.length,
      },
      onCapabilities: () => {
        'appId': 'service-scout',
        'appName': 'Service Scout',
        'version': serviceScoutVersion,
        'mode': 'gui',
        'defaultControlPort': SuiteControlPorts.serviceScout,
        'actions': const ['start', 'stop', 'leases', 'wol', 'clear'],
      },
      onResults: () => {
        'leases':
            _viewModel.dhcpLeases.map(dhcpLeaseToCliJson).toList(growable: false),
        'dnsRecords':
            _viewModel.dnsRecords.map((r) => r.toJson()).toList(growable: false),
        'mdnsServices': _viewModel.mdnsServices
            .map(mdnsEntryToCliJson)
            .toList(growable: false),
        'logs': _viewModel.filteredLogs
            .take(200)
            .map(serviceLogToCliJson)
            .toList(growable: false),
      },
      onAction: (actionName, params) async {
        switch (actionName) {
          case 'start':
            await _viewModel.startAll();
            return {
              'dnsRunning': _viewModel.dnsStatus.isRunning,
              'ntpRunning': _viewModel.ntpStatus.isRunning,
              'dhcpRunning': _viewModel.dhcpStatus.isRunning,
            };
          case 'stop':
            await _viewModel.stopAll();
            return {'stopped': true};
          case 'leases':
            final leases = _viewModel.dhcpLeases
                .map(dhcpLeaseToCliJson)
                .toList(growable: false);
            return {'count': leases.length, 'leases': leases};
          case 'wol':
            final mac = (params['mac'] as String?)?.trim() ?? '';
            final broadcast =
                (params['broadcast'] as String?)?.trim() ?? '255.255.255.255';
            final port = (params['port'] as num?)?.toInt() ?? 9;
            final wol = WolService();
            final ok = await wol.sendWakePacket(
              macAddress: mac,
              broadcastAddress: broadcast,
              port: port,
            );
            return {
              'sent': ok,
              'mac': mac,
              'broadcast': broadcast,
              'port': port,
            };
          case 'clear':
            _viewModel.clearLogs();
            return {'cleared': true};
          default:
            throw ArgumentError('Unknown action: $actionName');
        }
      },
      onShutdown: () async {
        await _teardownRuntime();
        exit(0);
      },
    );

    try {
      await server.start();
      _controlServer = server;
    } catch (e) {
      debugPrint('SuiteControlServer startup warning: $e');
    }
  }

  Future<void> _teardownRuntime() async {
    try {
      await _controlServer?.stop();
      _controlServer = null;
    } catch (_) {}
    try {
      await _viewModel.stopAll();
    } catch (_) {}
  }

  @override
  Future<AppExitResponse> didRequestAppExit() async {
    await _teardownRuntime();
    return AppExitResponse.exit;
  }

  Future<void> _syncTheme() async {
    try {
      final modeStr = await _db.getThemeMode();
      AppTheme.applyThemeMode(modeStr);
      final nextMode = _currentThemeMode;
      if (mounted && _themeMode != nextMode) {
        setState(() {
          _themeMode = nextMode;
        });
      }
    } catch (_) {
      // Ignore if shared database is unavailable during initialization.
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _dbSubscription?.cancel();
    _pollTimer?.cancel();
    unawaited(_controlServer?.stop());
    if (_ownsViewModel) {
      _viewModel.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = MaterialApp(
      title: 'Service Scout',
      debugShowCheckedModeBanner: false,
      themeMode: _themeMode,
      theme: AppTheme.lightTheme(),
      darkTheme: AppTheme.darkTheme(),
      home: KeyedSubtree(
        key: ValueKey(_themeMode),
        child: const NetworkServicesScreen(),
      ),
    );

    return ChangeNotifierProvider<NetworkServicesViewModel>.value(
      value: _viewModel,
      child: app,
    );
  }
}
