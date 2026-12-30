import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:network_suite_shared/network_suite_shared_core.dart';
import 'package:service_scout/cli/service_scout_cli_runner.dart';

Future<int> _pickFreeUdpPort() async {
  final sock = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = sock.port;
  sock.close();
  return port;
}

Future<int> _pickFreeTcpPort() async {
  final srv = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = srv.port;
  await srv.close();
  return port;
}

Future<({int exitCode, Map<String, dynamic> json, String stdout, String stderr})>
_runCli(
  List<String> args, {
  ServiceScoutCliRunner? runner,
}) async {
  final outBuf = StringBuffer();
  final errBuf = StringBuffer();
  final r = runner ??
      ServiceScoutCliRunner(
        outSink: outBuf,
        errSink: errBuf,
        hasTerminal: false,
      );
  final code = await r.run(args);
  final outStr = outBuf.toString().trim();
  Map<String, dynamic> decoded = {};
  if (outStr.isNotEmpty) {
    try {
      final parsed = jsonDecode(outStr);
      if (parsed is Map<String, dynamic>) {
        decoded = parsed;
      }
    } catch (_) {}
  }
  return (
    exitCode: code,
    json: decoded,
    stdout: outStr,
    stderr: errBuf.toString().trim(),
  );
}

void main() {
  tearDown(() {
    SuitePaths.resetOverrides();
  });

  group('ServiceScoutCliRunner built-in commands', () {
    test('version returns ok JSON envelope with service-scout metadata', () async {
      final res = await _runCli(['--json', 'version']);
      expect(res.exitCode, SuiteExitCode.ok);
      expect(res.json['ok'], isTrue);
      final data = res.json['data'] as Map<String, dynamic>;
      expect(data['appId'], 'service-scout');
      expect(data['version'], serviceScoutVersion);
    });

    test('capabilities reports defaultControlPort 44111 and supported modes', () async {
      final res = await _runCli(['--json', 'capabilities']);
      expect(res.exitCode, SuiteExitCode.ok);
      expect(res.json['ok'], isTrue);
      final data = res.json['data'] as Map<String, dynamic>;
      expect(data['defaultControlPort'], SuiteControlPorts.serviceScout);
      expect(data['defaultControlPort'], 44111);
    });

    test('adapters returns local IPv4 interfaces list', () async {
      final res = await _runCli(['--json', 'adapters']);
      expect(res.exitCode, SuiteExitCode.ok);
      expect(res.json['ok'], isTrue);
      final data = res.json['data'] as Map<String, dynamic>;
      expect(data['adapters'], isA<List<dynamic>>());
    });
  });

  group('DHCP Safety Guardrails (Exit Code 4)', () {
    test('refuses dhcp without --bind with exit code 4', () async {
      final res = await _runCli(['--json', 'start', '--services', 'dhcp', '--yes']);
      expect(res.exitCode, SuiteExitCode.permissionDenied);
      expect(res.exitCode, 4);
      expect(res.json['ok'], isFalse);
      expect((res.json['error'] as Map<String, dynamic>)['code'], 'DHCP_BIND_GUARDRAIL');
    });

    test('refuses dhcp with --bind 0.0.0.0 unless --allow-any-bind (exit code 4)', () async {
      final res = await _runCli([
        '--json',
        'start',
        '--services',
        'dhcp',
        '--bind',
        '0.0.0.0',
        '--yes',
      ]);
      expect(res.exitCode, 4);
      expect((res.json['error'] as Map<String, dynamic>)['code'], 'DHCP_BIND_GUARDRAIL');
    });

    test('refuses dhcp with specific --bind but missing --yes (exit code 4)', () async {
      final res = await _runCli([
        '--json',
        'start',
        '--services',
        'dhcp',
        '--bind',
        '127.0.0.1',
      ]);
      expect(res.exitCode, 4);
      expect((res.json['error'] as Map<String, dynamic>)['code'], 'CONFIRMATION_REQUIRED');
    });

    test('allows dhcp --dry-run when specific --bind and --yes are provided', () async {
      final res = await _runCli([
        '--json',
        'start',
        '--services',
        'dhcp',
        '--bind',
        '127.0.0.1',
        '--dhcp-pool',
        '192.168.50.10-192.168.50.25',
        '--yes',
        '--dry-run',
      ]);
      expect(res.exitCode, SuiteExitCode.ok);
      expect(res.json['ok'], isTrue);
      final data = res.json['data'] as Map<String, dynamic>;
      expect(data['dryRun'], isTrue);
      expect(data['bind'], '127.0.0.1');
      final cfg = data['dhcpConfig'] as Map<String, dynamic>;
      expect(cfg['startIp'], '192.168.50.10');
      expect(cfg['poolSize'], 16);
    });

    test('allows dhcp --bind 0.0.0.0 --allow-any-bind --yes --dry-run', () async {
      final res = await _runCli([
        '--json',
        'start',
        '--services',
        'dhcp',
        '--bind',
        '0.0.0.0',
        '--allow-any-bind',
        '--yes',
        '--dry-run',
      ]);
      expect(res.exitCode, SuiteExitCode.ok);
      expect(res.json['ok'], isTrue);
    });

    test('serve also enforces DHCP guardrail exit code 4', () async {
      final res = await _runCli([
        '--json',
        'serve',
        '--services',
        'dns,dhcp',
        '--bind',
        '127.0.0.1',
      ]);
      expect(res.exitCode, 4);
      expect((res.json['error'] as Map<String, dynamic>)['code'], 'CONFIRMATION_REQUIRED');
    });
  });

  group('Headless start, serve & SuiteControlServer E2E', () {
    test('start runs DNS + NTP on unprivileged ports for fixed duration', () async {
      final dnsPort = await _pickFreeUdpPort();
      final ntpPort = await _pickFreeUdpPort();

      final res = await _runCli([
        '--json',
        'start',
        '--services',
        'dns,ntp',
        '--bind',
        '127.0.0.1',
        '--dns-port',
        '$dnsPort',
        '--ntp-port',
        '$ntpPort',
        '--dns-record',
        'console.show.local=10.10.10.50',
        '--duration',
        '0.15',
      ]);

      expect(res.exitCode, SuiteExitCode.ok);
      expect(res.json['ok'], isTrue);
      final data = res.json['data'] as Map<String, dynamic>;
      expect(data['dnsPort'], dnsPort);
      expect(data['ntpPort'], ntpPort);
    });

    test('serve starts DNS + NTP + SuiteControlServer and responds to gui status/results/leases/stop/shutdown', () async {
      final tempDir = await Directory.systemTemp.createTemp('service_scout_cli_test_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final dnsPort = await _pickFreeUdpPort();
      final ntpPort = await _pickFreeUdpPort();
      final controlPort = await _pickFreeTcpPort();

      final serveOut = StringBuffer();
      final serveErr = StringBuffer();
      final serveRunner = ServiceScoutCliRunner(
        outSink: serveOut,
        errSink: serveErr,
        hasTerminal: false,
      );

      final serveFuture = serveRunner.run([
        '--json',
        '--data-dir',
        tempDir.path,
        '--control-port',
        '$controlPort',
        'serve',
        '--services',
        'dns,ntp',
        '--bind',
        '127.0.0.1',
        '--dns-port',
        '$dnsPort',
        '--ntp-port',
        '$ntpPort',
        '--dns-record',
        'console.show.local=10.10.10.50',
      ]);

      // Wait briefly for SuiteControlServer to bind and write runtime file
      final runtimeFile = File('${tempDir.path}/run/service-scout.json');
      for (var i = 0; i < 40; i++) {
        if (await runtimeFile.exists()) break;
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(await runtimeFile.exists(), isTrue);

      // Query status via gui status
      final statusRes = await _runCli([
        '--json',
        '--data-dir',
        tempDir.path,
        'gui',
        'status',
      ]);
      expect(statusRes.exitCode, SuiteExitCode.ok);
      final statusData = statusRes.json['data'] as Map<String, dynamic>;
      expect((statusData['dns'] as Map<String, dynamic>)['running'], isTrue);
      expect((statusData['dns'] as Map<String, dynamic>)['port'], dnsPort);
      expect((statusData['ntp'] as Map<String, dynamic>)['running'], isTrue);
      expect((statusData['ntp'] as Map<String, dynamic>)['port'], ntpPort);

      // Query results via gui results
      final resultsRes = await _runCli([
        '--json',
        '--data-dir',
        tempDir.path,
        'gui',
        'results',
      ]);
      expect(resultsRes.exitCode, SuiteExitCode.ok);
      final resultsData = resultsRes.json['data'] as Map<String, dynamic>;
      final recs = resultsData['dnsRecords'] as List<dynamic>;
      expect(
        recs.any((r) => (r as Map<String, dynamic>)['domain'] == 'console.show.local'),
        isTrue,
      );

      // Query leases via leases subcommand
      final leasesRes = await _runCli([
        '--json',
        '--data-dir',
        tempDir.path,
        'leases',
      ]);
      expect(leasesRes.exitCode, SuiteExitCode.ok);
      expect((leasesRes.json['data'] as Map<String, dynamic>)['count'], 0);

      // Stop services via stop subcommand
      final stopRes = await _runCli([
        '--json',
        '--data-dir',
        tempDir.path,
        'stop',
      ]);
      expect(stopRes.exitCode, SuiteExitCode.ok);

      // Shutdown serve daemon cleanly via gui shutdown
      final shutdownRes = await _runCli([
        '--json',
        '--data-dir',
        tempDir.path,
        'gui',
        'shutdown',
      ]);
      expect(shutdownRes.exitCode, SuiteExitCode.ok);

      final serveExit = await serveFuture.timeout(const Duration(seconds: 5));
      expect(serveExit, SuiteExitCode.ok);
    });
  });

  group('WoL CLI command', () {
    test('rejects missing or invalid MAC with usageError (exit code 2)', () async {
      final missing = await _runCli(['--json', 'wol']);
      expect(missing.exitCode, SuiteExitCode.usageError);

      final invalid = await _runCli(['--json', 'wol', '--mac', 'not-a-mac']);
      expect(invalid.exitCode, SuiteExitCode.usageError);
    });

    test('sends 102-byte magic packet to loopback test target', () async {
      final port = await _pickFreeUdpPort();
      final res = await _runCli([
        '--json',
        'wol',
        '--mac',
        'aa:bb:cc:dd:ee:ff',
        '--broadcast',
        '127.0.0.1',
        '--port',
        '$port',
      ]);
      expect(res.exitCode, SuiteExitCode.ok);
      final data = res.json['data'] as Map<String, dynamic>;
      expect(data['sent'], isTrue);
      expect(data['payloadBytes'], 102);
      expect(data['mac'], 'AA:BB:CC:DD:EE:FF');
    });
  });
}
