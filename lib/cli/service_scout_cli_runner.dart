import 'dart:async';
import 'dart:io';

import 'package:network_suite_shared/network_suite_shared_core.dart';

import '../data/repositories/network_services_repository.dart';
import '../data/services/mdns/mdns_discovery_service.dart';
import '../data/services/network/network_interface_service.dart';
import '../data/services/storage/settings_storage_service.dart';
import '../data/services/wol/wol_service.dart';
import '../data/services/wol/wol_storage_service.dart';
import '../domain/models/dhcp_config.dart';
import '../domain/models/dhcp_lease.dart';
import '../domain/models/dns_record.dart';
import '../domain/models/mdns_service_entry.dart';
import '../domain/models/service_log_record.dart';

/// Canonical Service Scout version constant shared across CLI and Control Server.
const String serviceScoutVersion = '0.9.0+1';

/// Pure-Dart CLI runner for **Service Scout** (`service_scout_cli`), exposing
/// headless DHCP/DNS/NTP servers, `serve` daemon mode with [SuiteControlServer]
/// on port `44111`, passive mDNS discovery, Wake-on-LAN, lease inspection,
/// adapter discovery, and `gui` control commands.
class ServiceScoutCliRunner extends SuiteCliRunner {
  ServiceScoutCliRunner({
    super.outSink,
    super.errSink,
    super.hasTerminal,
    super.environment,
  }) : _shutdownHook = _ShutdownHook(),
       super(
         appId: 'service-scout',
         appName: 'Service Scout',
         version: serviceScoutVersion,
         executableName: 'service_scout_cli',
         description:
             'Service Scout pure-Dart CLI worker — standalone DHCP, DNS, NTP, '
             'Wake-on-LAN, passive mDNS discovery, and headless serve daemon.',
         defaultControlPort: SuiteControlPorts.serviceScout,
         supportedModes: const ['headless', 'serve', 'connect'],
         onShutdown: null,
       ) {
    addCommand(_StartCommand(_shutdownHook));
    addCommand(_ServeCommand(_shutdownHook));
    addCommand(_StopCommand());
    addCommand(_LeasesCommand());
    addCommand(_MdnsDiscoverCommand(_shutdownHook));
    addCommand(_WolCommand());
    addCommand(_AdaptersCommand());
    addCommand(_GuiCommand());
  }

  final _ShutdownHook _shutdownHook;

  @override
  Future<void> Function()? get onShutdown => _shutdownHook.trigger;

  /// Triggers any active long-running command (`start`, `serve`, `mdns-discover`)
  /// to stop gracefully. Exposed for tests and OS signal handling.
  Future<void> requestGracefulShutdown() => _shutdownHook.trigger();
}

class _ShutdownHook {
  Future<void> Function()? _handler;

  void register(Future<void> Function()? handler) {
    _handler = handler;
  }

  Future<void> trigger() async {
    final fn = _handler;
    if (fn != null) {
      await fn();
    }
  }
}

/// Converts a [DhcpLease] into the canonical CLI JSON map.
Map<String, dynamic> dhcpLeaseToCliJson(DhcpLease lease) => {
  'ipAddress': lease.ipAddress,
  'macAddress': lease.macAddress,
  'hostname': lease.hostname,
  if (lease.friendlyName != null) 'friendlyName': lease.friendlyName,
  'leaseStartUtc': lease.leaseStart.toUtc().toIso8601String(),
  'leaseDurationSeconds': lease.leaseDurationSeconds,
  'expiresAtUtc': lease.leaseStart
      .add(Duration(seconds: lease.leaseDurationSeconds))
      .toUtc()
      .toIso8601String(),
  'isExpired': lease.isExpired,
};

/// Converts a [ServiceLogRecord] into the canonical CLI JSON map.
Map<String, dynamic> serviceLogToCliJson(ServiceLogRecord log) => {
  'id': log.id,
  'timestampUtc': log.timestamp.toUtc().toIso8601String(),
  'service': log.serviceName,
  'severity': log.severity.name,
  'action': log.action,
  'summary': log.summary,
  if (log.clientAddress != null) 'clientAddress': log.clientAddress,
  if (log.details != null) 'details': log.details,
};

/// Converts an [MdnsServiceEntry] into the canonical CLI JSON map.
Map<String, dynamic> mdnsEntryToCliJson(MdnsServiceEntry entry) => {
  'id': entry.id,
  'instanceName': entry.instanceName,
  'serviceType': entry.serviceType,
  'hostname': entry.hostname,
  if (entry.ipAddress != null) 'ipAddress': entry.ipAddress,
  if (entry.port != null) 'port': entry.port,
  'txtRecords': entry.txtRecords,
  'firstSeenUtc': entry.firstSeen.toUtc().toIso8601String(),
  'lastSeenUtc': entry.lastSeen.toUtc().toIso8601String(),
  'packetCount': entry.packetCount,
  if (entry.ttl != null) 'ttl': entry.ttl,
};

int _parsePort(String? raw, String flagName, int fallback) {
  if (raw == null || raw.trim().isEmpty) return fallback;
  final parsed = int.tryParse(raw.trim());
  if (parsed == null || parsed < 1 || parsed > 65535) {
    throw SuiteCliException(
      exitCode: SuiteExitCode.usageError,
      code: 'INVALID_PORT',
      message: '--$flagName must be an integer between 1 and 65535 (got "$raw").',
    );
  }
  return parsed;
}

double? _parseOptionalPositiveDouble(String? raw, String flagName) {
  if (raw == null || raw.trim().isEmpty) return null;
  final parsed = double.tryParse(raw.trim());
  if (parsed == null || parsed <= 0) {
    throw SuiteCliException(
      exitCode: SuiteExitCode.usageError,
      code: 'INVALID_ARGUMENT',
      message: '--$flagName must be a positive number (got "$raw").',
    );
  }
  return parsed;
}

Set<String> _parseServices(String? raw) {
  if (raw == null || raw.trim().isEmpty) {
    throw const SuiteCliException(
      exitCode: SuiteExitCode.usageError,
      code: 'MISSING_SERVICES',
      message: '--services is required (comma-separated: dns, ntp, dhcp).',
    );
  }
  const allowed = {'dns', 'ntp', 'dhcp'};
  final selected = <String>{};
  for (final token in raw.split(',')) {
    final clean = token.trim().toLowerCase();
    if (clean.isEmpty) continue;
    if (!allowed.contains(clean)) {
      throw SuiteCliException(
        exitCode: SuiteExitCode.usageError,
        code: 'INVALID_SERVICE',
        message: 'Unknown service "$clean". Allowed values: dns, ntp, dhcp.',
      );
    }
    selected.add(clean);
  }
  if (selected.isEmpty) {
    throw const SuiteCliException(
      exitCode: SuiteExitCode.usageError,
      code: 'MISSING_SERVICES',
      message: 'At least one service must be specified (dns, ntp, dhcp).',
    );
  }
  return selected;
}

List<DnsRecord> _parseDnsRecords(List<String> rawRecords) {
  final records = <DnsRecord>[];
  for (final entry in rawRecords) {
    final idx = entry.indexOf('=');
    if (idx <= 0 || idx == entry.length - 1) {
      throw SuiteCliException(
        exitCode: SuiteExitCode.usageError,
        code: 'INVALID_DNS_RECORD',
        message:
            'Invalid --dns-record "$entry". Expected format: <host=ipv4> (e.g. console.show.local=10.10.10.50).',
      );
    }
    final domain = entry.substring(0, idx).trim();
    final ip = entry.substring(idx + 1).trim();
    final parsedIp = InternetAddress.tryParse(ip);
    if (parsedIp == null || parsedIp.type != InternetAddressType.IPv4) {
      throw SuiteCliException(
        exitCode: SuiteExitCode.usageError,
        code: 'INVALID_DNS_RECORD',
        message: 'Invalid IPv4 address "$ip" in --dns-record "$entry".',
      );
    }
    records.add(DnsRecord(domain: domain, ip: ip));
  }
  return records;
}

DhcpConfig _buildDhcpConfig({
  required String bindIp,
  String? poolRange,
}) {
  final base = DhcpConfig.defaultConfig;
  if (poolRange == null || poolRange.trim().isEmpty) {
    final bindNum = DhcpConfig.ipToNum(bindIp);
    final startIp = bindNum != 0 ? DhcpConfig.numToIp(bindNum + 1) : base.startIp;
    return base.copyWith(
      startIp: startIp,
      gatewayIp: bindIp == '0.0.0.0' ? base.gatewayIp : bindIp,
      dnsServerIp: bindIp == '0.0.0.0' ? base.dnsServerIp : bindIp,
    );
  }

  final parts = poolRange.split('-').map((p) => p.trim()).toList();
  if (parts.length != 2) {
    throw SuiteCliException(
      exitCode: SuiteExitCode.usageError,
      code: 'INVALID_DHCP_POOL',
      message:
          'Invalid --dhcp-pool "$poolRange". Expected format: <startIp-endIp> (e.g. 192.168.10.100-192.168.10.150).',
    );
  }
  final startNum = DhcpConfig.ipToNum(parts[0]);
  final endNum = DhcpConfig.ipToNum(parts[1]);
  if (startNum == 0 || endNum == 0 || endNum < startNum) {
    throw SuiteCliException(
      exitCode: SuiteExitCode.usageError,
      code: 'INVALID_DHCP_POOL',
      message:
          'Invalid --dhcp-pool "$poolRange": start and end must be valid IPv4 addresses with end >= start.',
    );
  }
  final poolSize = (endNum - startNum + 1).clamp(1, 65534);
  return base.copyWith(
    startIp: parts[0],
    poolSize: poolSize,
    gatewayIp: bindIp == '0.0.0.0' ? base.gatewayIp : bindIp,
    dnsServerIp: bindIp == '0.0.0.0' ? base.dnsServerIp : bindIp,
  );
}

/// Validates mandatory DHCP safety guardrails:
/// 1. Starting `dhcp` requires `--yes` (exits with [SuiteExitCode.permissionDenied] / `4`).
/// 2. Starting `dhcp` requires a specific `--bind <ip>` (refuses `0.0.0.0` or
///    omitted bind unless `--allow-any-bind` is explicitly passed; exits with `4`).
void _enforceDhcpGuardrails({
  required Set<String> services,
  required String? rawBind,
  required bool confirmedYes,
  required bool allowAnyBind,
}) {
  if (!services.contains('dhcp')) return;

  final trimmedBind = rawBind?.trim() ?? '';
  if (!allowAnyBind && (trimmedBind.isEmpty || trimmedBind == '0.0.0.0')) {
    throw const SuiteCliException(
      exitCode: SuiteExitCode.permissionDenied,
      code: 'DHCP_BIND_GUARDRAIL',
      message:
          'Refusing to start DHCP without a specific --bind <ipv4> address (0.0.0.0 is blocked to prevent rogue DHCP broadcasts). '
          'Pass --bind <adapter-ip> or override explicitly with --allow-any-bind.',
    );
  }

  if (!confirmedYes) {
    throw const SuiteCliException(
      exitCode: SuiteExitCode.permissionDenied,
      code: 'CONFIRMATION_REQUIRED',
      message:
          'Refusing to start DHCP server without --yes safety confirmation. '
          'Verify the target network is isolated and re-run with --yes.',
    );
  }
}

InternetAddress _resolveBindAddress(String? rawBind, {String fallback = '127.0.0.1'}) {
  final ipStr = (rawBind == null || rawBind.trim().isEmpty)
      ? fallback
      : rawBind.trim();
  final parsed = InternetAddress.tryParse(ipStr);
  if (parsed == null || parsed.type != InternetAddressType.IPv4) {
    throw SuiteCliException(
      exitCode: SuiteExitCode.usageError,
      code: 'INVALID_BIND_ADDRESS',
      message: 'Invalid IPv4 address for --bind: "$ipStr".',
    );
  }
  return parsed;
}

Future<Map<String, dynamic>> _startSelectedServices({
  required NetworkServicesRepository repo,
  required Set<String> services,
  required InternetAddress bindAddress,
  required int dnsPort,
  required int ntpPort,
  required int dhcpPort,
  required List<DnsRecord> dnsRecords,
  String? dhcpPool,
}) async {
  if (dnsRecords.isNotEmpty) {
    repo.setDnsRecords(dnsRecords);
  }

  if (services.contains('dns')) {
    await repo.startDns(port: dnsPort, bindAddress: bindAddress);
    if (!repo.dnsStatus.isRunning) {
      throw SuiteCliException(
        exitCode: SuiteExitCode.runtimeError,
        code: 'DNS_START_FAILED',
        message: 'Failed to start DNS server on ${bindAddress.address}:$dnsPort: '
            '${repo.dnsStatus.lastError ?? "unknown error"}',
      );
    }
  }

  if (services.contains('ntp')) {
    await repo.startNtp(port: ntpPort, bindAddress: bindAddress);
    if (!repo.ntpStatus.isRunning) {
      await repo.stopAll();
      throw SuiteCliException(
        exitCode: SuiteExitCode.runtimeError,
        code: 'NTP_START_FAILED',
        message: 'Failed to start NTP server on ${bindAddress.address}:$ntpPort: '
            '${repo.ntpStatus.lastError ?? "unknown error"}',
      );
    }
  }

  if (services.contains('dhcp')) {
    final config = _buildDhcpConfig(
      bindIp: bindAddress.address,
      poolRange: dhcpPool,
    );
    repo.updateDhcpConfig(config);
    await repo.startDhcp(
      port: dhcpPort,
      bindAddress: bindAddress,
      serverIp: bindAddress.address,
    );
    if (!repo.dhcpStatus.isRunning) {
      await repo.stopAll();
      throw SuiteCliException(
        exitCode: SuiteExitCode.runtimeError,
        code: 'DHCP_START_FAILED',
        message: 'Failed to start DHCP server on ${bindAddress.address}:$dhcpPort: '
            '${repo.dhcpStatus.lastError ?? "unknown error"}',
      );
    }
  }

  return {
    'bind': bindAddress.address,
    'services': services.toList()..sort(),
    'dns': {
      'running': repo.dnsStatus.isRunning,
      'port': dnsPort,
      'recordCount': repo.dnsRecords.length,
    },
    'ntp': {
      'running': repo.ntpStatus.isRunning,
      'port': ntpPort,
    },
    'dhcp': {
      'running': repo.dhcpStatus.isRunning,
      'port': dhcpPort,
      'leaseCount': repo.dhcpLeases.length,
    },
  };
}

// =============================================================================
// start
// =============================================================================

class _StartCommand extends SuiteCliCommand {
  _StartCommand(this._shutdownHook) {
    argParser
      ..addOption(
        'services',
        defaultsTo: 'dns,ntp',
        help: 'Comma-separated services to start (dns, ntp, dhcp).',
      )
      ..addOption(
        'bind',
        help: 'Local IPv4 address to bind (required for DHCP unless --allow-any-bind).',
      )
      ..addOption(
        'duration',
        help: 'Optional duration in seconds before stopping cleanly.',
      )
      ..addOption('dns-port', defaultsTo: '53', help: 'UDP port for DNS server.')
      ..addOption('ntp-port', defaultsTo: '123', help: 'UDP port for NTP server.')
      ..addOption('dhcp-port', defaultsTo: '67', help: 'UDP port for DHCP server.')
      ..addOption(
        'dhcp-pool',
        help: 'DHCP IPv4 pool range (<startIp-endIp>, e.g. 192.168.10.100-192.168.10.150).',
      )
      ..addMultiOption(
        'dns-record',
        help: 'Static DNS A record (<host=ipv4>). May be specified multiple times.',
      )
      ..addFlag(
        'dry-run',
        negatable: false,
        help: 'Validate configuration and guardrails without binding sockets.',
      )
      ..addFlag(
        'yes',
        negatable: false,
        help: 'Required safety confirmation when starting DHCP.',
      )
      ..addFlag(
        'allow-any-bind',
        negatable: false,
        help: 'Allow binding DHCP to 0.0.0.0 (not recommended on shared networks).',
      );
  }

  final _ShutdownHook _shutdownHook;

  @override
  String get name => 'start';

  @override
  String get description =>
      'Start standalone DNS, NTP, and/or DHCP services headlessly for a fixed duration or until interrupted.';

  @override
  Future<int> run() async {
    final res = argResults!;
    final services = _parseServices(res.option('services'));
    final rawBind = res.option('bind');
    final durationSec = _parseOptionalPositiveDouble(res.option('duration'), 'duration');
    final dnsPort = _parsePort(res.option('dns-port'), 'dns-port', 53);
    final ntpPort = _parsePort(res.option('ntp-port'), 'ntp-port', 123);
    final dhcpPort = _parsePort(res.option('dhcp-port'), 'dhcp-port', 67);
    final dhcpPool = res.option('dhcp-pool');
    final dnsRecords = _parseDnsRecords(res.multiOption('dns-record'));
    final dryRun = res.flag('dry-run');
    final confirmedYes = res.flag('yes');
    final allowAnyBind = res.flag('allow-any-bind');

    _enforceDhcpGuardrails(
      services: services,
      rawBind: rawBind,
      confirmedYes: confirmedYes,
      allowAnyBind: allowAnyBind,
    );

    final bindAddress = _resolveBindAddress(rawBind);
    final dhcpConfig = services.contains('dhcp')
        ? _buildDhcpConfig(bindIp: bindAddress.address, poolRange: dhcpPool)
        : null;

    if (dryRun) {
      return emitSuccess({
        'dryRun': true,
        'bind': bindAddress.address,
        'services': services.toList()..sort(),
        'dnsPort': dnsPort,
        'ntpPort': ntpPort,
        'dhcpPort': dhcpPort,
        'dnsRecords': dnsRecords.map((r) => r.toJson()).toList(growable: false),
        if (dhcpConfig != null) 'dhcpConfig': dhcpConfig.toJson(),
      });
    }

    final repo = NetworkServicesRepository(
      customStorage: WolStorageService(inMemory: true),
      customSettingsStorage: SettingsStorageService(inMemory: true),
    );
    final stopCompleter = Completer<void>();
    Timer? durationTimer;

    _shutdownHook.register(() async {
      if (!stopCompleter.isCompleted) {
        stopCompleter.complete();
      }
    });

    try {
      await _startSelectedServices(
        repo: repo,
        services: services,
        bindAddress: bindAddress,
        dnsPort: dnsPort,
        ntpPort: ntpPort,
        dhcpPort: dhcpPort,
        dnsRecords: dnsRecords,
        dhcpPool: dhcpPool,
      );

      if (durationSec != null) {
        durationTimer = Timer(
          Duration(milliseconds: (durationSec * 1000).round()),
          () {
            if (!stopCompleter.isCompleted) {
              stopCompleter.complete();
            }
          },
        );
      }

      await stopCompleter.future;

      final leases = repo.dhcpLeases.map(dhcpLeaseToCliJson).toList(growable: false);
      final logs = repo.logs.take(200).map(serviceLogToCliJson).toList(growable: false);

      return emitSuccess({
        'bind': bindAddress.address,
        'services': services.toList()..sort(),
        'dnsPort': dnsPort,
        'ntpPort': ntpPort,
        'dhcpPort': dhcpPort,
        'leaseCount': leases.length,
        'leases': leases,
        'logCount': repo.logs.length,
        'logs': logs,
      });
    } finally {
      durationTimer?.cancel();
      _shutdownHook.register(null);
      await repo.stopAll();
      repo.dispose();
    }
  }
}

// =============================================================================
// serve
// =============================================================================

class _ServeCommand extends SuiteCliCommand {
  _ServeCommand(this._shutdownHook) {
    argParser
      ..addOption(
        'services',
        defaultsTo: 'dns,ntp',
        help: 'Comma-separated services to start (dns, ntp, dhcp).',
      )
      ..addOption(
        'bind',
        help: 'Local IPv4 address to bind (defaults to 127.0.0.1; specific IP required for DHCP).',
      )
      ..addOption('dns-port', defaultsTo: '53', help: 'UDP port for DNS server.')
      ..addOption('ntp-port', defaultsTo: '123', help: 'UDP port for NTP server.')
      ..addOption('dhcp-port', defaultsTo: '67', help: 'UDP port for DHCP server.')
      ..addOption(
        'dhcp-pool',
        help: 'DHCP IPv4 pool range (<startIp-endIp>).',
      )
      ..addMultiOption(
        'dns-record',
        help: 'Static DNS A record (<host=ipv4>). May be specified multiple times.',
      )
      ..addFlag(
        'yes',
        negatable: false,
        help: 'Required safety confirmation when starting DHCP.',
      )
      ..addFlag(
        'allow-any-bind',
        negatable: false,
        help: 'Allow binding DHCP to 0.0.0.0.',
      );
  }

  final _ShutdownHook _shutdownHook;

  @override
  String get name => 'serve';

  @override
  String get executionMode => 'serve';

  @override
  String get description =>
      'Run headless lab services alongside SuiteControlServer on port 44111 (writes run/service-scout.json).';

  @override
  Future<int> run() async {
    final res = argResults!;
    final services = _parseServices(res.option('services'));
    final rawBind = res.option('bind');
    var dnsPort = _parsePort(res.option('dns-port'), 'dns-port', 53);
    var ntpPort = _parsePort(res.option('ntp-port'), 'ntp-port', 123);
    var dhcpPort = _parsePort(res.option('dhcp-port'), 'dhcp-port', 67);
    final dhcpPool = res.option('dhcp-pool');
    final dnsRecords = _parseDnsRecords(res.multiOption('dns-record'));
    final confirmedYes = res.flag('yes');
    final allowAnyBind = res.flag('allow-any-bind');

    _enforceDhcpGuardrails(
      services: services,
      rawBind: rawBind,
      confirmedYes: confirmedYes,
      allowAnyBind: allowAnyBind,
    );

    final bindAddress = _resolveBindAddress(rawBind);
    final repo = NetworkServicesRepository(
      customStorage: WolStorageService(inMemory: true),
      customSettingsStorage: SettingsStorageService(inMemory: true),
    );
    final shutdownCompleter = Completer<void>();
    SuiteControlServer? controlServer;

    _shutdownHook.register(() async {
      if (!shutdownCompleter.isCompleted) {
        shutdownCompleter.complete();
      }
    });

    try {
      await _startSelectedServices(
        repo: repo,
        services: services,
        bindAddress: bindAddress,
        dnsPort: dnsPort,
        ntpPort: ntpPort,
        dhcpPort: dhcpPort,
        dnsRecords: dnsRecords,
        dhcpPool: dhcpPool,
      );

      final controlPort =
          suiteRunner.controlPortOption ?? SuiteControlPorts.serviceScout;
      controlServer = SuiteControlServer(
        appId: 'service-scout',
        version: serviceScoutVersion,
        port: controlPort,
        host: suiteRunner.controlHost,
        mode: 'serve',
        authToken: suiteRunner.controlToken,
        runtimeRegistry: SuiteRuntimeRegistry(),
        onStatus: () => {
          'bind': bindAddress.address,
          'dns': {
            'running': repo.dnsStatus.isRunning,
            'port': dnsPort,
            'recordCount': repo.dnsRecords.length,
          },
          'ntp': {
            'running': repo.ntpStatus.isRunning,
            'port': ntpPort,
          },
          'dhcp': {
            'running': repo.dhcpStatus.isRunning,
            'port': dhcpPort,
            'leaseCount': repo.dhcpLeases.length,
          },
          'mdns': {
            'running': repo.mdnsStatus.isRunning,
            'serviceCount': repo.mdnsServices.length,
          },
          'logCount': repo.logs.length,
        },
        onCapabilities: () => {
          'appId': 'service-scout',
          'appName': 'Service Scout',
          'version': serviceScoutVersion,
          'mode': 'serve',
          'defaultControlPort': SuiteControlPorts.serviceScout,
          'actions': const ['start', 'stop', 'leases', 'wol', 'clear'],
        },
        onResults: () => {
          'leases': repo.dhcpLeases.map(dhcpLeaseToCliJson).toList(growable: false),
          'dnsRecords': repo.dnsRecords.map((r) => r.toJson()).toList(growable: false),
          'mdnsServices': repo.mdnsServices.map(mdnsEntryToCliJson).toList(growable: false),
          'logs': repo.logs.take(200).map(serviceLogToCliJson).toList(growable: false),
        },
        onAction: (actionName, params) async {
          switch (actionName) {
            case 'start':
              final reqServices = _parseServices(
                (params['services'] as String?) ?? 'dns,ntp',
              );
              final reqBind = (params['bind'] as String?) ?? bindAddress.address;
              final reqYes = params['yes'] == true;
              final reqAllowAny = params['allowAnyBind'] == true;
              _enforceDhcpGuardrails(
                services: reqServices,
                rawBind: reqBind,
                confirmedYes: reqYes,
                allowAnyBind: reqAllowAny,
              );
              dnsPort = (params['dnsPort'] as num?)?.toInt() ?? dnsPort;
              ntpPort = (params['ntpPort'] as num?)?.toInt() ?? ntpPort;
              dhcpPort = (params['dhcpPort'] as num?)?.toInt() ?? dhcpPort;
              final rawRecs = (params['dnsRecords'] as List<dynamic>?)
                      ?.map((e) => e.toString())
                      .toList() ??
                  const <String>[];
              return _startSelectedServices(
                repo: repo,
                services: reqServices,
                bindAddress: _resolveBindAddress(reqBind),
                dnsPort: dnsPort,
                ntpPort: ntpPort,
                dhcpPort: dhcpPort,
                dnsRecords: _parseDnsRecords(rawRecs),
                dhcpPool: params['dhcpPool'] as String?,
              );
            case 'stop':
              await repo.stopAll();
              return {'stopped': true};
            case 'leases':
              final leases =
                  repo.dhcpLeases.map(dhcpLeaseToCliJson).toList(growable: false);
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
              repo.clearLogs();
              return {'cleared': true};
            default:
              throw ArgumentError('Unknown action: $actionName');
          }
        },
        onShutdown: () async {
          if (!shutdownCompleter.isCompleted) {
            shutdownCompleter.complete();
          }
        },
      );

      await controlServer.start();
      await shutdownCompleter.future;

      return emitSuccess({
        'stopped': true,
        'controlPort': controlServer.boundPort,
        'bind': bindAddress.address,
        'services': services.toList()..sort(),
        'logCount': repo.logs.length,
      });
    } finally {
      _shutdownHook.register(null);
      try {
        await controlServer?.stop();
      } catch (_) {}
      await repo.stopAll();
      repo.dispose();
    }
  }
}

// =============================================================================
// stop
// =============================================================================

class _StopCommand extends SuiteCliCommand {
  @override
  String get name => 'stop';

  @override
  String get executionMode => 'connect';

  @override
  String get description =>
      'Stop running services on an active Service Scout GUI or serve instance.';

  @override
  Future<int> run() async {
    final client = SuiteControlClient.resolve(
      appIdOrAlias: 'service-scout',
      hostOverride: suiteRunner.controlHost,
      portOverride: suiteRunner.controlPortOption,
      tokenOverride: suiteRunner.controlToken,
      timeout: suiteRunner.timeoutDuration ?? const Duration(seconds: 5),
    );
    final response = await client.invokeAction('stop');
    if (!response.ok) {
      return emitFailure(
        exitCode: SuiteExitCode.runtimeError,
        code: response.error?.code ?? 'CONTROL_ERROR',
        message: response.error?.message ?? 'Control server returned error.',
        data: response.data,
      );
    }
    return emitSuccess(response.data);
  }
}

// =============================================================================
// leases
// =============================================================================

class _LeasesCommand extends SuiteCliCommand {
  @override
  String get name => 'leases';

  @override
  String get executionMode => 'connect';

  @override
  String get description =>
      'List active DHCP leases from a running Service Scout GUI or serve instance.';

  @override
  Future<int> run() async {
    final client = SuiteControlClient.resolve(
      appIdOrAlias: 'service-scout',
      hostOverride: suiteRunner.controlHost,
      portOverride: suiteRunner.controlPortOption,
      tokenOverride: suiteRunner.controlToken,
      timeout: suiteRunner.timeoutDuration ?? const Duration(seconds: 5),
    );
    final response = await client.invokeAction('leases');
    if (!response.ok) {
      return emitFailure(
        exitCode: SuiteExitCode.runtimeError,
        code: response.error?.code ?? 'CONTROL_ERROR',
        message: response.error?.message ?? 'Control server returned error.',
        data: response.data,
      );
    }
    return emitSuccess(response.data);
  }
}

// =============================================================================
// mdns-discover
// =============================================================================

class _MdnsDiscoverCommand extends SuiteCliCommand {
  _MdnsDiscoverCommand(this._shutdownHook) {
    argParser
      ..addOption(
        'duration',
        defaultsTo: '5',
        help: 'Seconds to passively listen on 224.0.0.251:5353.',
      )
      ..addOption(
        'service-type',
        help: 'Optional substring filter on service type (e.g. _http._tcp, _sacn._udp).',
      )
      ..addOption(
        'bind',
        help: 'Optional local IPv4 interface address to join multicast on.',
      );
  }

  final _ShutdownHook _shutdownHook;

  @override
  String get name => 'mdns-discover';

  @override
  String get description =>
      'Passively listen on 224.0.0.251:5353 and list discovered mDNS / Bonjour services.';

  @override
  Future<int> run() async {
    final res = argResults!;
    final durationSec =
        _parseOptionalPositiveDouble(res.option('duration'), 'duration') ?? 5.0;
    final serviceTypeFilter = res.option('service-type')?.trim().toLowerCase();
    final rawBind = res.option('bind');
    final bindAddress = (rawBind != null && rawBind.trim().isNotEmpty)
        ? _resolveBindAddress(rawBind)
        : null;

    final mdns = MdnsDiscoveryService();
    final done = Completer<void>();
    Timer? timer;

    _shutdownHook.register(() async {
      if (!done.isCompleted) done.complete();
    });

    try {
      await mdns.start(bindAddress: bindAddress);
      if (!mdns.status.isRunning) {
        return emitFailure(
          exitCode: SuiteExitCode.runtimeError,
          code: 'MDNS_START_FAILED',
          message: 'Failed to start passive mDNS listener: '
              '${mdns.status.lastError ?? "unknown error"}',
        );
      }

      timer = Timer(Duration(milliseconds: (durationSec * 1000).round()), () {
        if (!done.isCompleted) done.complete();
      });

      await done.future;

      var entries = mdns.services;
      if (serviceTypeFilter != null && serviceTypeFilter.isNotEmpty) {
        entries = entries
            .where((e) =>
                e.serviceType.toLowerCase().contains(serviceTypeFilter))
            .toList(growable: false);
      }

      final rows = entries.map(mdnsEntryToCliJson).toList(growable: false);
      return emitSuccess({
        'durationSeconds': durationSec,
        if (serviceTypeFilter != null && serviceTypeFilter.isNotEmpty)
          'serviceTypeFilter': serviceTypeFilter,
        'count': rows.length,
        'services': rows,
      });
    } finally {
      timer?.cancel();
      _shutdownHook.register(null);
      await mdns.stop();
      mdns.dispose();
    }
  }
}

// =============================================================================
// wol
// =============================================================================

class _WolCommand extends SuiteCliCommand {
  _WolCommand() {
    argParser
      ..addOption(
        'mac',
        help: 'Target hardware MAC address (e.g. aa:bb:cc:dd:ee:ff).',
      )
      ..addOption(
        'broadcast',
        defaultsTo: '255.255.255.255',
        help: 'IPv4 broadcast address to send the Magic Packet to.',
      )
      ..addOption(
        'port',
        defaultsTo: '9',
        help: 'UDP destination port (typically 9 or 7).',
      );
  }

  @override
  String get name => 'wol';

  @override
  String get description =>
      'Broadcast a 102-byte Wake-on-LAN Magic Packet to wake a remote host.';

  @override
  Future<int> run() async {
    final res = argResults!;
    final mac = res.option('mac')?.trim() ?? '';
    if (mac.isEmpty) {
      return emitFailure(
        exitCode: SuiteExitCode.usageError,
        code: 'MISSING_MAC',
        message: '--mac <aa:bb:cc:dd:ee:ff> is required.',
      );
    }
    final broadcast = res.option('broadcast')?.trim() ?? '255.255.255.255';
    final port = _parsePort(res.option('port'), 'port', 9);

    if (WolService.buildMagicPacket(mac) == null) {
      return emitFailure(
        exitCode: SuiteExitCode.usageError,
        code: 'INVALID_MAC',
        message: 'Invalid MAC address "$mac". Expected 6 hex octets (e.g. aa:bb:cc:dd:ee:ff).',
      );
    }

    final parsedBroadcast = InternetAddress.tryParse(broadcast);
    if (parsedBroadcast == null ||
        parsedBroadcast.type != InternetAddressType.IPv4) {
      return emitFailure(
        exitCode: SuiteExitCode.usageError,
        code: 'INVALID_BROADCAST',
        message: 'Invalid IPv4 broadcast address: "$broadcast".',
      );
    }

    final wol = WolService();
    final sent = await wol.sendWakePacket(
      macAddress: mac,
      broadcastAddress: broadcast,
      port: port,
    );
    if (!sent) {
      return emitFailure(
        exitCode: SuiteExitCode.runtimeError,
        code: 'WOL_SEND_FAILED',
        message: 'Failed to send Wake-on-LAN Magic Packet to $mac via $broadcast:$port.',
      );
    }

    return emitSuccess({
      'sent': true,
      'mac': SharedDevice.normalizeMac(mac),
      'broadcast': broadcast,
      'port': port,
      'payloadBytes': 102,
    });
  }
}

// =============================================================================
// adapters
// =============================================================================

class _AdaptersCommand extends SuiteCliCommand {
  @override
  String get name => 'adapters';

  @override
  String get description => 'List available local IPv4 network adapters.';

  @override
  Future<int> run() async {
    final service = NetworkInterfaceService();
    final interfaces = await service.getAvailableInterfaces();
    final rows = interfaces
        .map(
          (i) => {
            'name': i.name,
            'ipv4': i.ip,
            'subnetMask': i.subnetMask,
            'prefixLength': i.prefixLength,
            if (i.defaultGateway != null) 'defaultGateway': i.defaultGateway,
            'broadcastAddress': i.broadcastAddress,
          },
        )
        .toList(growable: false);

    return emitSuccess(
      {
        'count': rows.length,
        'adapters': rows,
      },
      tableRenderer: (_) {
        final buf = StringBuffer();
        buf.writeln('${'NAME'.padRight(24)} ${'IPV4'.padRight(18)} SUBNET');
        buf.writeln('-' * 60);
        for (final row in rows) {
          buf.writeln(
            '${(row['name'] as String).padRight(24)} '
            '${(row['ipv4'] as String).padRight(18)} '
            '${row['subnetMask']} (/${row['prefixLength']})',
          );
        }
        return buf.toString().trimRight();
      },
    );
  }
}

// =============================================================================
// gui status | results | shutdown
// =============================================================================

class _GuiCommand extends SuiteCliCommand {
  _GuiCommand() {
    addSubcommand(
      _GuiActionSubcommand('status', 'Query GET /status on running instance.'),
    );
    addSubcommand(
      _GuiActionSubcommand('results', 'Query GET /results on running instance.'),
    );
    addSubcommand(
      _GuiActionSubcommand('shutdown', 'Send POST /shutdown to running instance.'),
    );
  }

  @override
  String get name => 'gui';

  @override
  String get description =>
      'Inspect or shut down a running Service Scout GUI or serve instance.';
}

class _GuiActionSubcommand extends SuiteCliCommand {
  _GuiActionSubcommand(this.name, this.description);

  @override
  final String name;

  @override
  final String description;

  @override
  String get executionMode => 'connect';

  @override
  Future<int> run() async {
    final client = SuiteControlClient.resolve(
      appIdOrAlias: 'service-scout',
      hostOverride: suiteRunner.controlHost,
      portOverride: suiteRunner.controlPortOption,
      tokenOverride: suiteRunner.controlToken,
      timeout: suiteRunner.timeoutDuration ?? const Duration(seconds: 5),
    );

    final SuiteCliEnvelope response;
    switch (name) {
      case 'status':
        response = await client.getStatus();
      case 'results':
        response = await client.getResults();
      case 'shutdown':
        response = await client.shutdown();
      default:
        return emitFailure(
          exitCode: SuiteExitCode.usageError,
          code: 'UNKNOWN_SUBCOMMAND',
          message: 'Unknown gui subcommand: $name',
        );
    }

    if (!response.ok) {
      return emitFailure(
        exitCode: SuiteExitCode.runtimeError,
        code: response.error?.code ?? 'CONTROL_ERROR',
        message: response.error?.message ?? 'Control server returned error.',
        data: response.data,
      );
    }

    return emitSuccess(response.data);
  }
}
