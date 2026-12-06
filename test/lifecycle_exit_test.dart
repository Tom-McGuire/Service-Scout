import 'package:flutter_test/flutter_test.dart';
import 'package:service_scout/data/repositories/network_services_repository.dart';
import 'package:service_scout/data/services/wol/wol_storage_service.dart';
import 'package:service_scout/domain/models/service_status.dart';
import 'package:service_scout/ui/features/dashboard/view_models/network_services_view_model.dart';

void main() {
  group('Lifecycle and Shutdown Verification Tests', () {
    test('stopAll cleanly shuts down all services', () async {
      final repository = NetworkServicesRepository(
        customStorage: WolStorageService(inMemory: true),
      );
      final vm = NetworkServicesViewModel(repository: repository);

      // Start all on unprivileged non-conflicting test ports (avoiding 5353 mDNS conflict)
      await repository.startDns(port: 15353);
      await repository.startNtp(port: 11123);
      await repository.startDhcp(port: 16767);

      expect(repository.dnsStatus.isRunning, isTrue);
      expect(repository.ntpStatus.isRunning, isTrue);
      expect(repository.dhcpStatus.isRunning, isTrue);

      // Trigger shutdown
      await vm.stopAll();

      // Verify all are stopped
      expect(repository.dnsStatus.state, equals(ServiceState.stopped));
      expect(repository.ntpStatus.state, equals(ServiceState.stopped));
      expect(repository.dhcpStatus.state, equals(ServiceState.stopped));
      expect(vm.isAnyServiceRunning, isFalse);

      vm.dispose();
    });
  });
}
