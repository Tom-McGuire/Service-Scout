import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:network_suite_shared/network_suite_shared.dart';
import 'package:service_scout/data/repositories/network_services_repository.dart';
import 'package:service_scout/data/services/wol/wol_storage_service.dart';
import 'package:service_scout/domain/models/dhcp_static_reservation.dart';
import 'package:service_scout/domain/models/service_log_record.dart';
import 'package:service_scout/main.dart';
import 'package:service_scout/ui/features/dashboard/views/top_control_bar.dart';
import 'package:service_scout/ui/features/shared/device_library_dialog.dart';
import 'package:service_scout/ui/features/shared/log_detail_panel.dart';

NetworkServicesRepository _createIsolatedRepo() =>
    NetworkServicesRepository(customStorage: WolStorageService(inMemory: true));

void main() {
  setUp(() async {
    await SharedDeviceDatabase.instance.init(dbPath: ':memory:');
  });

  testWidgets('NetworkServicesApp smoke test renders TopControlBar and service tabs', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(NetworkServicesApp(repository: _createIsolatedRepo()));
    await tester.pumpAndSettle();

    // Verify top title and main control bar render
    expect(find.byType(TopControlBar), findsOneWidget);
    expect(find.text('SERVICE SCOUT'), findsOneWidget);
    expect(find.text('DHCP • DNS • NTP • WOL • mDNS'), findsOneWidget);
    expect(find.byTooltip('User Manual (PDF)'), findsOneWidget);
    expect(find.byIcon(Icons.help_outline), findsOneWidget);
    expect(find.byTooltip('Refresh Interfaces'), findsOneWidget);
    expect(find.text('Start All'), findsOneWidget);
    expect(find.text('Device Library'), findsOneWidget);
    expect(find.text('Load Demo'), findsOneWidget);
    expect(find.text('Clear'), findsOneWidget);
    expect(find.text('Export'), findsOneWidget);

    expect(find.text('DHCP Server'), findsWidgets);
    expect(find.text('NTP Time Server'), findsOneWidget);
    expect(find.text('DNS Server'), findsWidgets);
    expect(find.text('Wake-on-LAN'), findsWidgets);
    expect(find.byIcon(Icons.bolt_outlined), findsOneWidget);
    expect(find.text('Activity Logs'), findsOneWidget);
  });

  testWidgets('LogDetailPanel is vertically resizable via drag handle and maximize button', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final record = ServiceLogRecord(
      id: 'test_log_1',
      serviceType: ServiceType.wol,
      action: 'MAGIC_PACKET',
      summary: 'Sent Wake-on-LAN Magic Packet to "Server" (AA:BB:CC:DD:EE:FF)',
      details: 'Payload 102 bytes\nLine 2\nLine 3',
      timestamp: DateTime.now(),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              const Expanded(child: SizedBox()),
              LogDetailPanel(
                record: record,
                onClose: () {},
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Event Inspector: WOL - MAGIC_PACKET'), findsOneWidget);

    // Initial height check
    final initialSize = tester.getSize(find.byType(LogDetailPanel));
    expect(initialSize.height, equals(260.0));

    // Drag the resize handle up to increase height
    final handleFinder = find.byKey(const Key('log_detail_resize_handle'));
    await tester.drag(handleFinder, const Offset(0, -100));
    await tester.pumpAndSettle();

    final draggedSize = tester.getSize(find.byType(LogDetailPanel));
    expect(draggedSize.height, equals(340.0));

    // Test maximize toggle button
    final maximizeButton = find.byIcon(Icons.unfold_more);
    expect(maximizeButton, findsOneWidget);
    await tester.tap(maximizeButton);
    await tester.pumpAndSettle();

    final maximizedSize = tester.getSize(find.byType(LogDetailPanel));
    expect(maximizedSize.height, greaterThan(500.0));
  });

  testWidgets('DHCP Service Panel renders sub-tabs and preserves Static Reservations on Apply Changes', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final repo = _createIsolatedRepo();
    repo.addStaticReservation(const DhcpStaticReservation(
      macAddress: 'AA:BB:CC:DD:EE:99',
      ipAddress: '192.168.1.150',
      deviceName: 'Core Switch',
    ));

    await tester.pumpWidget(NetworkServicesApp(repository: repo));
    await tester.pumpAndSettle();

    // Verify Active Leases and Static Reservations sub-tabs
    expect(find.textContaining('Active Leases'), findsOneWidget);
    expect(find.textContaining('Static Reservations (1)'), findsOneWidget);

    // Click Apply Changes and ensure static reservation is NOT wiped (Bug 1.1 regression check)
    await tester.tap(find.text('Apply Changes'));
    await tester.pumpAndSettle();
    expect(repo.dhcpConfig.staticReservations.length, equals(1));
    expect(find.textContaining('Static Reservations (1)'), findsOneWidget);

    // Switch to Static Reservations tab
    await tester.tap(find.textContaining('Static Reservations'));
    await tester.pumpAndSettle();

    expect(find.text('Configured Static IP Reservations'), findsOneWidget);
    expect(find.text('Add Reservation'), findsOneWidget);
  });

  testWidgets('Wake-on-LAN panel renders Import from Shared Devices button', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(NetworkServicesApp(repository: _createIsolatedRepo()));
    await tester.pumpAndSettle();

    // Switch to WOL tab
    await tester.tap(find.text('Wake-on-LAN'));
    await tester.pumpAndSettle();

    // Verify presence of "Import from Shared Devices" button
    expect(find.text('Import from Shared Devices'), findsWidgets);
    expect(find.text('Add Device'), findsOneWidget);
  });

  testWidgets('TopControlBar Device Library dialog opens and Load Demo populates data', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final repo = _createIsolatedRepo();
    await tester.pumpWidget(NetworkServicesApp(repository: repo));
    await tester.pumpAndSettle();

    // Tap Device Library while tour overlay is inactive
    await tester.tap(find.text('Device Library'));
    await tester.pumpAndSettle();

    // Verify DeviceLibraryDialog opens
    expect(find.byType(DeviceLibraryDialog), findsOneWidget);
    expect(find.text('Shared Device Library'), findsOneWidget);

    // Close dialog
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(DeviceLibraryDialog), findsNothing);

    // Tap Load Demo to populate data and start guided tour
    await tester.tap(find.text('Load Demo'));
    await tester.pumpAndSettle();

    // Verify demo DNS records, DHCP leases, WOL devices, logs, and tour overlay
    expect(repo.dnsRecords.any((r) => r.domain == 'router.lab'), isTrue);
    expect(repo.dhcpLeases.any((l) => l.hostname == 'MacBook-Pro'), isTrue);
    expect(repo.wolDevices.any((d) => d.name == 'Studio Workstation'), isTrue);
    expect(repo.logs, isNotEmpty);
    expect(find.text('DEMO WALKTHROUGH • STEP 1 OF 5'), findsOneWidget);
    expect(find.text('End Demo'), findsOneWidget);

    // Tap End Demo and confirm all demo data auto-clears
    await tester.tap(find.text('End Demo'));
    await tester.pumpAndSettle();

    expect(repo.dnsRecords, isEmpty);
    expect(repo.dhcpLeases, isEmpty);
    expect(repo.wolDevices, isEmpty);
    expect(repo.logs, isEmpty);
    expect(find.text('Load Demo'), findsOneWidget);
  });
}
