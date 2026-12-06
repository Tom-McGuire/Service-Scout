import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:service_scout/data/repositories/network_services_repository.dart';
import 'package:service_scout/data/services/dns/dns_packet_parser.dart';
import 'package:service_scout/data/services/mdns/mdns_discovery_service.dart';
import 'package:service_scout/data/services/mdns/mdns_packet_parser.dart';
import 'package:service_scout/data/services/storage/settings_storage_service.dart';
import 'package:service_scout/data/services/wol/wol_storage_service.dart';
import 'package:service_scout/domain/models/mdns_service_entry.dart';
import 'package:service_scout/domain/models/network_interface_info.dart';
import 'package:service_scout/ui/features/dashboard/view_models/network_services_view_model.dart';
import 'package:service_scout/ui/features/mdns/views/mdns_discovery_panel.dart';
import 'package:service_scout/ui/theme/app_theme.dart';

Uint8List _uint16(int v) => Uint8List.fromList([(v >> 8) & 0xFF, v & 0xFF]);
Uint8List _uint32(int v) => Uint8List.fromList([
      (v >> 24) & 0xFF,
      (v >> 16) & 0xFF,
      (v >> 8) & 0xFF,
      v & 0xFF,
    ]);

Uint8List _buildMdnsAnnouncementPacket({
  required String serviceType,
  required String instanceFqn,
  required String hostname,
  required List<int> ipv4,
  required int port,
  required List<String> txtStrings,
}) {
  final b = BytesBuilder();
  // Header: ID=0, Flags=0x8400 (Response + AA), QD=0, AN=4, NS=0, AR=0
  b.add(_uint16(0));
  b.add(_uint16(0x8400));
  b.add(_uint16(0));
  b.add(_uint16(4));
  b.add(_uint16(0));
  b.add(_uint16(0));

  // 1. PTR record: serviceType -> instanceFqn
  final ptrRdata = DnsPacketParser.encodeDomainName(instanceFqn);
  b.add(DnsPacketParser.encodeDomainName(serviceType));
  b.add(_uint16(MdnsRecordType.ptr));
  b.add(_uint16(1)); // IN
  b.add(_uint32(120));
  b.add(_uint16(ptrRdata.length));
  b.add(ptrRdata);

  // 2. SRV record: instanceFqn -> priority 0, weight 0, port, hostname
  final targetBytes = DnsPacketParser.encodeDomainName(hostname);
  final srvRdata = BytesBuilder()
    ..add(_uint16(0))
    ..add(_uint16(0))
    ..add(_uint16(port))
    ..add(targetBytes);
  final srvBytes = srvRdata.toBytes();
  b.add(DnsPacketParser.encodeDomainName(instanceFqn));
  b.add(_uint16(MdnsRecordType.srv));
  b.add(_uint16(0x8001)); // IN + cache-flush bit
  b.add(_uint32(120));
  b.add(_uint16(srvBytes.length));
  b.add(srvBytes);

  // 3. TXT record: instanceFqn -> txtStrings
  final txtRdata = BytesBuilder();
  for (final s in txtStrings) {
    final encoded = s.codeUnits;
    txtRdata.addByte(encoded.length);
    txtRdata.add(encoded);
  }
  final txtBytes = txtRdata.toBytes();
  b.add(DnsPacketParser.encodeDomainName(instanceFqn));
  b.add(_uint16(MdnsRecordType.txt));
  b.add(_uint16(0x8001));
  b.add(_uint32(120));
  b.add(_uint16(txtBytes.length));
  b.add(txtBytes);

  // 4. A record: hostname -> ipv4
  b.add(DnsPacketParser.encodeDomainName(hostname));
  b.add(_uint16(MdnsRecordType.a));
  b.add(_uint16(0x8001));
  b.add(_uint32(120));
  b.add(_uint16(4));
  b.add(ipv4);

  return b.toBytes();
}

void main() {
  group('MdnsPacketParser', () {
    test('decodes PTR, SRV, TXT, and A resource records from an mDNS packet', () {
      final raw = _buildMdnsAnnouncementPacket(
        serviceType: '_sacn._udp.local',
        instanceFqn: 'FOH Console._sacn._udp.local',
        hostname: 'foh-console.local',
        ipv4: [192, 168, 1, 40],
        port: 5568,
        txtStrings: ['model=MA3', 'fw=2.1'],
      );

      final packet = MdnsPacketParser.parse(raw);
      expect(packet, isNotNull);
      expect(packet!.isResponse, isTrue);
      expect(packet.records.length, 4);

      final ptr = packet.records[0];
      expect(ptr.type, MdnsRecordType.ptr);
      expect(ptr.name, '_sacn._udp.local');
      expect(ptr.ptrDomain, 'FOH Console._sacn._udp.local');

      final srv = packet.records[1];
      expect(srv.type, MdnsRecordType.srv);
      expect(srv.srvPort, 5568);
      expect(srv.srvTarget, 'foh-console.local');

      final txt = packet.records[2];
      expect(txt.type, MdnsRecordType.txt);
      expect(txt.txtValues, {'model': 'MA3', 'fw': '2.1'});

      final a = packet.records[3];
      expect(a.type, MdnsRecordType.a);
      expect(a.name, 'foh-console.local');
      expect(a.ipAddress, '192.168.1.40');
    });

    test('handles DNS name compression pointers safely and rejects pointer loops', () {
      // Craft a packet with a self-referencing pointer loop at offset 12 (0xC00C)
      final loopPacket = Uint8List.fromList([
        0x00, 0x00, 0x84, 0x00, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00,
        0xC0, 0x0C, // pointer to self
        0x00, 0x01, 0x00, 0x01, 0x00, 0x00, 0x00, 0x78, 0x00, 0x04,
        192, 168, 1, 1,
      ]);

      final parsed = MdnsPacketParser.parse(loopPacket);
      expect(parsed, isNotNull);
      expect(parsed!.records, isEmpty);

      // Truncated packet returns null
      expect(MdnsPacketParser.parse(Uint8List.fromList([1, 2, 3])), isNull);
    });
  });

  group('MdnsDiscoveryService', () {
    test('correlates PTR/SRV/TXT/A into unified MdnsServiceEntry and emits stream update', () async {
      final service = MdnsDiscoveryService();
      addTearDown(service.dispose);

      final raw = _buildMdnsAnnouncementPacket(
        serviceType: '_dante._udp.local',
        instanceFqn: 'Stagebox A._dante._udp.local',
        hostname: 'stagebox-a.local',
        ipv4: [10, 0, 5, 22],
        port: 4440,
        txtStrings: ['mf=Yamaha', 'rate=48000'],
      );

      service.ingestPacket(raw, sourceIp: '10.0.5.22');

      expect(service.services.length, 1);
      final entry = service.services.first;
      expect(entry.instanceName, 'Stagebox A');
      expect(entry.serviceType, '_dante._udp.local');
      expect(entry.hostname, 'stagebox-a.local');
      expect(entry.ipAddress, '10.0.5.22');
      expect(entry.port, 4440);
      expect(entry.txtRecords['mf'], 'Yamaha');
      expect(entry.txtRecords['rate'], '48000');
      expect(entry.canPromoteToDns, isTrue);

      service.clear();
      expect(service.services, isEmpty);
    });
  });

  group('MdnsDiscoveryPanel Widget & DNS Promotion', () {
    testWidgets('displays discovered services, filters by search, and promotes to DNS in 1 click', (tester) async {
      AppTheme.applyThemeMode('dark');
      final repo = NetworkServicesRepository(
        customStorage: WolStorageService(inMemory: true),
        customSettingsStorage: SettingsStorageService(inMemory: true),
        interfacesProvider: () async => const [
          NetworkInterfaceInfo(
            name: 'eth0',
            ip: '192.168.1.10',
            subnetMask: '255.255.255.0',
            prefixLength: 24,
          ),
        ],
      );
      final vm = NetworkServicesViewModel(repository: repo);
      addTearDown(vm.dispose);
      await vm.refreshInterfaces();

      final now = DateTime.now();
      repo.setMdnsServicesInMemory([
        MdnsServiceEntry(
          id: 'foh._sacn._udp.local',
          instanceName: 'FOH Lighting Console',
          serviceType: '_sacn._udp.local',
          hostname: 'foh-console.local',
          ipAddress: '192.168.1.40',
          port: 5568,
          txtRecords: const {'model': 'MA3-Compact'},
          firstSeen: now,
          lastSeen: now,
        ),
        MdnsServiceEntry(
          id: 'nas._smb._tcp.local',
          instanceName: 'Studio NAS',
          serviceType: '_smb._tcp.local',
          hostname: 'nas.local',
          ipAddress: '192.168.1.50',
          port: 445,
          txtRecords: const {'share': 'Media'},
          firstSeen: now,
          lastSeen: now,
        ),
      ]);

      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ChangeNotifierProvider<NetworkServicesViewModel>.value(
          value: vm,
          child: MaterialApp(
            theme: AppTheme.darkTheme(),
            home: const Scaffold(body: MdnsDiscoveryPanel()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('FOH Lighting Console'), findsOneWidget);
      expect(find.text('Studio NAS'), findsOneWidget);
      expect(find.text('foh-console.local'), findsOneWidget);
      expect(find.text('Import to DNS'), findsNWidgets(2));

      // Search filter narrows to FOH console
      await tester.enterText(find.byType(TextField), 'sacn');
      await tester.pumpAndSettle();
      expect(find.text('FOH Lighting Console'), findsOneWidget);
      expect(find.text('Studio NAS'), findsNothing);

      // Click 1-click "Import to DNS"
      await tester.tap(find.text('Import to DNS'));
      await tester.pumpAndSettle();

      expect(
        vm.dnsRecords.any(
          (r) => r.domain == 'foh-console.local' && r.ip == '192.168.1.40',
        ),
        isTrue,
      );
      expect(find.text('In DNS'), findsOneWidget);
    });
  });
}
