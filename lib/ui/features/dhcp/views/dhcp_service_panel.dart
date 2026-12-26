import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:network_suite_shared/network_suite_shared.dart';
import '../../../../data/services/device/mac_address_helper.dart';
import '../../../../domain/models/dhcp_config.dart';
import '../../../../domain/models/dhcp_static_reservation.dart';
import 'package:provider/provider.dart';
import '../../../theme/app_theme.dart';
import '../../dashboard/view_models/network_services_view_model.dart';
import '../../shared/port_input_field.dart';
import '../../shared/service_start_confirmation_dialog.dart';
import '../../shared/service_status_badge.dart';

class DhcpServicePanel extends StatefulWidget {
  const DhcpServicePanel({super.key});

  @override
  State<DhcpServicePanel> createState() => _DhcpServicePanelState();
}

class _DhcpServicePanelState extends State<DhcpServicePanel> {
  late TextEditingController _portController;
  late TextEditingController _startIpController;
  late TextEditingController _poolSizeController;
  late TextEditingController _endIpController;
  late TextEditingController _subnetMaskController;
  late TextEditingController _gatewayController;
  late TextEditingController _dnsController;
  late TextEditingController _leaseHoursController;
  bool _useLocalDns = false;
  DhcpConfig? _lastSyncedConfig;
  String? _lastSyncedHostIp;
  int? _lastSyncedPort;

  static String _formatLeaseInput(int seconds) {
    if (seconds <= 0) return '24';
    if (seconds % 3600 == 0) return '${seconds ~/ 3600}';
    if (seconds % 60 == 0) return '${seconds ~/ 60}m';
    return '${seconds}s';
  }

  static int _parseLeaseInputToSeconds(String raw) {
    final s = raw.trim().toLowerCase();
    if (s.isEmpty) return 86400;
    if (s.endsWith('s')) {
      final v = double.tryParse(s.substring(0, s.length - 1).trim());
      return v != null ? v.round() : 0;
    }
    if (s.endsWith('m')) {
      final v = double.tryParse(s.substring(0, s.length - 1).trim());
      return v != null ? (v * 60).round() : 0;
    }
    if (s.endsWith('h')) {
      final v = double.tryParse(s.substring(0, s.length - 1).trim());
      return v != null ? (v * 3600).round() : 0;
    }
    final hours = double.tryParse(s);
    if (hours == null) return 0;
    return (hours * 3600).round();
  }

  @override
  void initState() {
    super.initState();
    final vm = context.read<NetworkServicesViewModel>();
    _portController = TextEditingController(text: vm.dhcpPort.toString());
    _startIpController = TextEditingController(text: vm.dhcpConfig.startIp);
    _poolSizeController = TextEditingController(text: vm.dhcpConfig.poolSize.toString());
    _endIpController = TextEditingController(text: vm.dhcpConfig.endIp);
    _subnetMaskController = TextEditingController(text: vm.dhcpConfig.subnetMask);
    _gatewayController = TextEditingController(text: vm.dhcpConfig.gatewayIp);
    _dnsController = TextEditingController(text: vm.dhcpConfig.dnsServerIp);
    _leaseHoursController = TextEditingController(
      text: _formatLeaseInput(vm.dhcpConfig.leaseTimeSeconds),
    );
    _useLocalDns = vm.dhcpConfig.useLocalDns;
    _lastSyncedConfig = vm.dhcpConfig;
    _lastSyncedHostIp = vm.selectedInterface?.ip;
    _lastSyncedPort = vm.dhcpPort;

    _startIpController.addListener(_recalculateEndIp);
    _poolSizeController.addListener(_recalculateEndIp);
  }

  void _recalculateEndIp() {
    final startIp = _startIpController.text.trim();
    final poolSize = int.tryParse(_poolSizeController.text.trim()) ?? 0;
    final startNum = DhcpConfig.ipToNum(startIp);
    if (startNum == 0 || poolSize <= 0) {
      if (_endIpController.text != startIp) {
        _endIpController.text = startIp;
      }
    } else {
      final computed = DhcpConfig.numToIp(startNum + poolSize - 1);
      if (_endIpController.text != computed) {
        _endIpController.text = computed;
      }
    }
  }

  @override
  void dispose() {
    _startIpController.removeListener(_recalculateEndIp);
    _poolSizeController.removeListener(_recalculateEndIp);
    _portController.dispose();
    _startIpController.dispose();
    _poolSizeController.dispose();
    _endIpController.dispose();
    _subnetMaskController.dispose();
    _gatewayController.dispose();
    _dnsController.dispose();
    _leaseHoursController.dispose();
    super.dispose();
  }

  void _syncControllersWithVm(DhcpConfig config, NetworkServicesViewModel vm) {
    if (_portController.text != vm.dhcpPort.toString()) {
      _portController.text = vm.dhcpPort.toString();
    }
    if (_startIpController.text != config.startIp) {
      _startIpController.text = config.startIp;
    }
    if (_poolSizeController.text != config.poolSize.toString()) {
      _poolSizeController.text = config.poolSize.toString();
    }
    if (_endIpController.text != config.endIp) {
      _endIpController.text = config.endIp;
    }
    if (_subnetMaskController.text != config.subnetMask) {
      _subnetMaskController.text = config.subnetMask;
    }
    if (_gatewayController.text != config.gatewayIp) {
      _gatewayController.text = config.gatewayIp;
    }
    final formattedLease = _formatLeaseInput(config.leaseTimeSeconds);
    if (_leaseHoursController.text != formattedLease) {
      _leaseHoursController.text = formattedLease;
    }
    _useLocalDns = config.useLocalDns;
    final expectedDns = _useLocalDns ? (vm.selectedInterface?.ip ?? config.dnsServerIp) : config.dnsServerIp;
    if (_dnsController.text != expectedDns) {
      _dnsController.text = expectedDns;
    }
    _lastSyncedConfig = config;
    _lastSyncedHostIp = vm.selectedInterface?.ip;
    _lastSyncedPort = vm.dhcpPort;
  }

  void _applyConfig(NetworkServicesViewModel vm) {
    final startIp = _startIpController.text.trim();
    final poolSize = int.tryParse(_poolSizeController.text.trim()) ?? 20;
    final mask = _subnetMaskController.text.trim();
    final gateway = _gatewayController.text.trim();
    final hostIp = vm.selectedInterface?.ip ?? '127.0.0.1';
    final dns = _useLocalDns ? hostIp : _dnsController.text.trim();
    final leaseSeconds = _parseLeaseInputToSeconds(_leaseHoursController.text);

    // Preserve staticReservations via copyWith (fixes Bug 1.1)
    final newConfig = vm.dhcpConfig.copyWith(
      startIp: startIp,
      poolSize: poolSize,
      subnetMask: mask,
      gatewayIp: gateway,
      dnsServerIp: dns,
      leaseTimeSeconds: leaseSeconds,
      useLocalDns: _useLocalDns,
    );

    final errors = newConfig.validate(serverIp: vm.selectedInterface?.ip);
    if (errors.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Invalid DHCP configuration:\n• ${errors.join('\n• ')}',
            style: const TextStyle(color: Colors.white),
          ),
          backgroundColor: AppTheme.error,
          duration: const Duration(seconds: 4),
        ),
      );
      return;
    }

    vm.updateDhcpConfig(newConfig);
    _lastSyncedConfig = newConfig;

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('DHCP Configuration updated'),
        duration: Duration(seconds: 1),
      ),
    );
  }

  Future<void> _confirmAndToggleDhcp(NetworkServicesViewModel vm) async {
    if (vm.dhcpStatus.isRunning) {
      await vm.toggleDhcp();
      return;
    }

    final ip = vm.selectedInterface?.ip ?? '0.0.0.0';
    final confirmed = await ServiceStartConfirmationDialog.show(
      context,
      serviceName: 'DHCP Server',
      confirmLabel: 'Confirm & Start DHCP',
      portSummary: 'UDP ${vm.dhcpPort}',
      selectedInterface: vm.selectedInterface,
      serviceRiskNotice:
          'Running a DHCP server on an existing network with another DHCP server or router can cause IP address conflicts and disconnect network clients.',
      extraNotice: _useLocalDns
          ? 'DNS Option: Clients will also receive this machine ($ip) as their DNS server, and the built-in DNS server will be started if not already running.'
          : null,
    );

    if (confirmed) {
      // If user enabled local DNS and DNS server isn't active, activate it as well
      if (_useLocalDns && !vm.dnsStatus.isRunning) {
        await vm.toggleDns();
      }
      await vm.toggleDhcp();
    }
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<NetworkServicesViewModel>();
    final isRunning = vm.dhcpStatus.isRunning;
    final config = vm.dhcpConfig;
    final hostIp = vm.selectedInterface?.ip ?? '127.0.0.1';

    if (!isRunning &&
        (_lastSyncedConfig != config ||
            _lastSyncedHostIp != vm.selectedInterface?.ip ||
            _lastSyncedPort != vm.dhcpPort)) {
      _syncControllersWithVm(config, vm);
    }

    return Column(
      children: [
        // Service Control Bar
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          color: Theme.of(context).colorScheme.surfaceContainer,
          child: Row(
            children: [
              Icon(Icons.router_outlined, size: 20, color: Theme.of(context).colorScheme.primary),
              const SizedBox(width: 8),
              const Text(
                'DHCP Server',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
              ),
              const SizedBox(width: 12),
              ServiceStatusBadge(status: vm.dhcpStatus),
              const Spacer(),
              PortInputField(
                controller: _portController,
                enabled: !isRunning,
                presets: const [67, 6767],
                onPortChanged: (port) => vm.setDhcpPort(port),
              ),
              const SizedBox(width: 16),
              FilledButton.icon(
                onPressed: () => _confirmAndToggleDhcp(vm),
                style: FilledButton.styleFrom(
                  backgroundColor: isRunning ? AppTheme.error : AppTheme.success,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                ),
                icon: Icon(isRunning ? Icons.stop : Icons.play_arrow, size: 16),
                label: Text(isRunning ? 'Stop DHCP' : 'Start DHCP'),
              ),
            ],
          ),
        ),
        const Divider(),

        // Configuration Inputs
        Container(
          padding: const EdgeInsets.all(16),
          color: Theme.of(context).colorScheme.surfaceContainerLow,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.tune, size: 16, color: AppTheme.textSecondary),
                  const SizedBox(width: 6),
                  const Text(
                    'Pool & Network Settings',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 16,
                runSpacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  // Start IP
                  SizedBox(
                    width: 140,
                    child: TextField(
                      controller: _startIpController,
                      enabled: !isRunning,
                      style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
                      decoration: const InputDecoration(
                        labelText: 'Start IP',
                        isDense: true,
                      ),
                    ),
                  ),
                  // Pool Size
                  SizedBox(
                    width: 90,
                    child: TextField(
                      controller: _poolSizeController,
                      enabled: !isRunning,
                      keyboardType: TextInputType.number,
                      style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
                      decoration: const InputDecoration(
                        labelText: 'Pool Size',
                        isDense: true,
                      ),
                    ),
                  ),
                  // End IP (styled consistently with the other text boxes)
                  SizedBox(
                    width: 140,
                    child: TextField(
                      controller: _endIpController,
                      readOnly: true,
                      style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
                      decoration: const InputDecoration(
                        labelText: 'End IP',
                        isDense: true,
                      ),
                    ),
                  ),
                  // Subnet Mask
                  SizedBox(
                    width: 140,
                    child: TextField(
                      controller: _subnetMaskController,
                      enabled: !isRunning,
                      style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
                      decoration: const InputDecoration(
                        labelText: 'Subnet Mask',
                        isDense: true,
                      ),
                    ),
                  ),
                  // Gateway IP
                  SizedBox(
                    width: 140,
                    child: TextField(
                      controller: _gatewayController,
                      enabled: !isRunning,
                      style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
                      decoration: const InputDecoration(
                        labelText: 'Default Gateway',
                        isDense: true,
                      ),
                    ),
                  ),
                  // DNS IP
                  SizedBox(
                    width: 140,
                    child: TextField(
                      controller: _dnsController,
                      enabled: !isRunning && !_useLocalDns,
                      readOnly: _useLocalDns,
                      style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
                      decoration: InputDecoration(
                        labelText: _useLocalDns ? 'DNS Server (This App)' : 'DNS Server',
                        isDense: true,
                      ),
                    ),
                  ),
                  // Lease Duration
                  SizedBox(
                    width: 110,
                    child: TextField(
                      controller: _leaseHoursController,
                      enabled: !isRunning,
                      style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
                      decoration: const InputDecoration(
                        labelText: 'Lease (e.g. 24, 30m)',
                        isDense: true,
                      ),
                    ),
                  ),
                  // Apply Button
                  FilledButton.icon(
                    onPressed: isRunning ? null : () => _applyConfig(vm),
                    icon: const Icon(Icons.check, size: 16),
                    label: const Text('Apply Changes'),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // Local DNS Server Option
              InkWell(
                borderRadius: BorderRadius.circular(6),
                onTap: isRunning
                    ? null
                    : () {
                        setState(() {
                          _useLocalDns = !_useLocalDns;
                          if (_useLocalDns) {
                            _dnsController.text = hostIp;
                          }
                        });
                        vm.setUseLocalDns(_useLocalDns);
                      },
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        height: 20,
                        width: 20,
                        child: Checkbox(
                          value: _useLocalDns,
                          onChanged: isRunning
                              ? null
                              : (val) {
                                  setState(() {
                                    _useLocalDns = val ?? false;
                                    if (_useLocalDns) {
                                      _dnsController.text = hostIp;
                                    }
                                  });
                                  vm.setUseLocalDns(_useLocalDns);
                                },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          'Hand out this machine\'s IP ($hostIp) as DNS server to resolve device names with the built-in DNS service',
                          style: TextStyle(
                            fontSize: 12,
                            color: isRunning ? AppTheme.textMuted : AppTheme.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        const Divider(),

        // Sub-tabs: Active Leases vs Static Reservations
        Expanded(
          child: DefaultTabController(
            length: 2,
            child: Column(
              children: [
                Container(
                  color: Theme.of(context).colorScheme.surfaceContainer,
                  child: Row(
                    children: [
                      TabBar(
                        isScrollable: true,
                        tabAlignment: TabAlignment.start,
                        labelColor: Theme.of(context).colorScheme.primary,
                        unselectedLabelColor: AppTheme.textSecondary,
                        indicatorColor: Theme.of(context).colorScheme.primary,
                        tabs: [
                          Tab(
                            child: Row(
                              children: [
                                const Icon(Icons.devices, size: 16),
                                const SizedBox(width: 8),
                                Text('Active Leases (${vm.dhcpLeases.length})'),
                              ],
                            ),
                          ),
                          Tab(
                            child: Row(
                              children: [
                                const Icon(Icons.bookmark_border, size: 16),
                                const SizedBox(width: 8),
                                Text('Static Reservations (${config.staticReservations.length})'),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const Spacer(),
                    ],
                  ),
                ),
                Expanded(
                  child: TabBarView(
                    children: [
                      _buildActiveLeasesView(context, vm, config),
                      _buildStaticReservationsView(context, vm, config),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildActiveLeasesView(BuildContext context, NetworkServicesViewModel vm, DhcpConfig config) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  const Text(
                    'Active Assigned Leases',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.primaryContainer,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      '${vm.dhcpLeases.length} / ${config.poolSize}',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: Theme.of(context).colorScheme.onPrimaryContainer,
                      ),
                    ),
                  ),
                ],
              ),
              OutlinedButton.icon(
                onPressed: vm.dhcpLeases.isEmpty ? null : () => vm.clearDhcpLeases(),
                icon: const Icon(Icons.clear_all, size: 16),
                label: const Text('Release All Leases'),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: vm.dhcpLeases.isEmpty
              ? Center(
                  child: Text(
                    'No active DHCP leases assigned yet.',
                    style: TextStyle(color: AppTheme.textSecondary, fontSize: 13),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  itemCount: vm.dhcpLeases.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, idx) {
                    final lease = vm.dhcpLeases[idx];
                    final sharedDevice = SharedDeviceHelper.getDevice(lease.macAddress);
                    final friendlyName = sharedDevice?.name.trim().isNotEmpty == true
                        ? sharedDevice!.name.trim()
                        : (lease.friendlyName?.trim().isNotEmpty == true
                            ? lease.friendlyName!.trim()
                            : (lease.hostname.isNotEmpty && lease.hostname != 'Unknown'
                                ? lease.hostname
                                : 'Device ${lease.macAddress}'));
                    final vendor = sharedDevice?.vendor ?? OuiLookup.lookupVendor(lease.macAddress);
                    final cleanVendor = (vendor != 'Unknown Vendor' && vendor != 'Unknown Hardware') ? vendor : null;
                    final category = sharedDevice?.category ?? OuiLookup.inferCategory(cleanVendor);

                    return ListTile(
                      dense: true,
                      leading: Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Icon(category.icon, size: 20, color: Theme.of(context).colorScheme.primary),
                      ),
                      title: Row(
                        children: [
                          Text(
                            lease.ipAddress,
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                              color: AppTheme.isDark ? Colors.lightBlueAccent : AppTheme.accent,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Flexible(
                            child: Text(
                              friendlyName,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.textPrimary,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (lease.hostname.isNotEmpty &&
                              lease.hostname != 'Unknown' &&
                              lease.hostname != friendlyName) ...[
                            const SizedBox(width: 8),
                            Text(
                              '(${lease.hostname})',
                              style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ],
                      ),
                      subtitle: Text(
                        'MAC: ${lease.macAddress}${cleanVendor != null ? ' • $cleanVendor' : ''} • '
                        '${lease.isStatic ? "Permanent (Static)" : "Expires: ${lease.remainingDuration.inMinutes}m"}',
                        style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: lease.isStatic
                                  ? AppTheme.info.withValues(alpha: 0.15)
                                  : AppTheme.success.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(
                                color: lease.isStatic
                                    ? AppTheme.info.withValues(alpha: 0.35)
                                    : AppTheme.success.withValues(alpha: 0.35),
                              ),
                            ),
                            child: Text(
                              lease.isStatic ? 'STATIC' : 'ACTIVE',
                              style: TextStyle(
                                color: lease.isStatic ? AppTheme.info : AppTheme.success,
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          IconButton(
                            icon: const Icon(Icons.edit_outlined, size: 16),
                            tooltip: 'Rename Device in Suite',
                            visualDensity: VisualDensity.compact,
                            onPressed: () => _showRenameDialog(context, lease.macAddress, friendlyName, vm),
                          ),
                          if (!lease.isStatic)
                            IconButton(
                              icon: const Icon(Icons.bookmark_add_outlined, size: 16),
                              tooltip: 'Set Static Reservation',
                              visualDensity: VisualDensity.compact,
                              onPressed: () => _showStaticReservationDialog(
                                context,
                                vm,
                                initialMac: lease.macAddress,
                                initialIp: lease.ipAddress,
                                initialName: friendlyName,
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildStaticReservationsView(BuildContext context, NetworkServicesViewModel vm, DhcpConfig config) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  const Text(
                    'Configured Static IP Reservations',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.primaryContainer,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      '${config.staticReservations.length}',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: Theme.of(context).colorScheme.onPrimaryContainer,
                      ),
                    ),
                  ),
                ],
              ),
              FilledButton.icon(
                onPressed: () => _showStaticReservationDialog(context, vm),
                icon: const Icon(Icons.add, size: 16),
                label: const Text('Add Reservation'),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: config.staticReservations.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.bookmark_border, size: 40, color: AppTheme.textMuted),
                      const SizedBox(height: 8),
                      Text(
                        'No static IP reservations configured.',
                        style: TextStyle(color: AppTheme.textSecondary, fontSize: 13, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Assign fixed IP addresses to network devices using friendly name auto-completion.',
                        style: TextStyle(color: AppTheme.textSecondary, fontSize: 11),
                      ),
                    ],
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  itemCount: config.staticReservations.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, idx) {
                    final res = config.staticReservations[idx];
                    final sharedDevice = SharedDeviceHelper.getDevice(res.macAddress);
                    final friendlyName = res.deviceName?.trim().isNotEmpty == true
                        ? res.deviceName!.trim()
                        : (sharedDevice?.name.trim().isNotEmpty == true
                            ? sharedDevice!.name.trim()
                            : 'Device ${res.macAddress}');
                    final vendor = sharedDevice?.vendor ?? OuiLookup.lookupVendor(res.macAddress);
                    final cleanVendor = (vendor != 'Unknown Vendor' && vendor != 'Unknown Hardware') ? vendor : null;
                    final category = sharedDevice?.category ?? OuiLookup.inferCategory(cleanVendor);

                    return ListTile(
                      dense: true,
                      leading: Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Icon(category.icon, size: 20, color: Theme.of(context).colorScheme.primary),
                      ),
                      title: Row(
                        children: [
                          Text(
                            res.ipAddress,
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                              color: AppTheme.isDark ? Colors.lightBlueAccent : AppTheme.accent,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Flexible(
                            child: Text(
                              friendlyName,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.textPrimary,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                      subtitle: Text(
                        'MAC: ${res.macAddress}${cleanVendor != null ? ' • $cleanVendor' : ''}',
                        style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: const Icon(Icons.edit_outlined, size: 16),
                            tooltip: 'Edit Reservation',
                            visualDensity: VisualDensity.compact,
                            onPressed: () => _showStaticReservationDialog(
                              context,
                              vm,
                              reservation: res,
                            ),
                          ),
                          IconButton(
                            icon: Icon(Icons.delete_outline, size: 16, color: AppTheme.error),
                            tooltip: 'Delete Reservation',
                            visualDensity: VisualDensity.compact,
                            onPressed: () => vm.removeStaticReservation(res.macAddress),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  void _showRenameDialog(BuildContext context, String mac, String currentName, NetworkServicesViewModel vm) {
    final controller = TextEditingController(text: currentName);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            Icon(Icons.edit_note, size: 22, color: AppTheme.info),
            const SizedBox(width: 8),
            const Text('Rename Device in Suite'),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'MAC Address: $mac',
              style: TextStyle(fontFamily: 'monospace', fontSize: 12, color: AppTheme.textSecondary),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Friendly Device Name',
                hintText: 'e.g. Living Room Apple TV, Office Desktop',
                isDense: true,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final newName = controller.text.trim();
              if (newName.isNotEmpty) {
                vm.updateSharedDeviceName(mac, newName);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('Updated device name to "$newName" in Network Suite'),
                    duration: const Duration(seconds: 2),
                  ),
                );
              }
              Navigator.of(ctx).pop();
            },
            child: const Text('Save Name'),
          ),
        ],
      ),
    ).whenComplete(controller.dispose);
  }

  void _showStaticReservationDialog(
    BuildContext context,
    NetworkServicesViewModel vm, {
    DhcpStaticReservation? reservation,
    String? initialMac,
    String? initialIp,
    String? initialName,
  }) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _StaticReservationDialog(
        config: vm.dhcpConfig,
        serverIp: vm.selectedInterface?.ip,
        reservation: reservation,
        initialMac: initialMac,
        initialIp: initialIp,
        initialName: initialName,
        onSave: (res) {
          vm.addStaticReservation(res);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Saved static reservation for ${res.ipAddress} (${res.deviceName ?? res.macAddress})'),
              duration: const Duration(seconds: 2),
            ),
          );
        },
      ),
    );
  }
}

class _StaticReservationDialog extends StatefulWidget {
  final DhcpConfig config;
  final String? serverIp;
  final DhcpStaticReservation? reservation;
  final String? initialMac;
  final String? initialIp;
  final String? initialName;
  final void Function(DhcpStaticReservation reservation) onSave;

  const _StaticReservationDialog({
    required this.config,
    this.serverIp,
    this.reservation,
    this.initialMac,
    this.initialIp,
    this.initialName,
    required this.onSave,
  });

  @override
  State<_StaticReservationDialog> createState() => _StaticReservationDialogState();
}

class _StaticReservationDialogState extends State<_StaticReservationDialog> {
  final _formKey = GlobalKey<FormState>();
  late TextEditingController _nameController;
  late TextEditingController _macController;
  late TextEditingController _ipController;
  SharedDevice? _matchedSharedDevice;

  @override
  void initState() {
    super.initState();
    final r = widget.reservation;
    _nameController = TextEditingController(text: r?.deviceName ?? widget.initialName ?? '');
    _macController = TextEditingController(text: r?.macAddress ?? widget.initialMac ?? '');
    _ipController = TextEditingController(text: r?.ipAddress ?? widget.initialIp ?? '');

    _macController.addListener(_checkMacMatch);
    if (_macController.text.isNotEmpty) {
      _checkMacMatch();
    }
  }

  void _checkMacMatch() {
    final raw = _macController.text.trim();
    final norm = SharedDevice.normalizeMac(raw);
    if (SharedDevice.isValidMac(norm)) {
      final device = SharedDeviceHelper.getDevice(norm);
      if (mounted && device != _matchedSharedDevice) {
        setState(() {
          _matchedSharedDevice = device;
          if (device != null && _nameController.text.trim().isEmpty) {
            _nameController.text = device.name;
          }
        });
      }
    } else if (_matchedSharedDevice != null) {
      setState(() {
        _matchedSharedDevice = null;
      });
    }
  }

  @override
  void dispose() {
    _macController.removeListener(_checkMacMatch);
    _nameController.dispose();
    _macController.dispose();
    _ipController.dispose();
    super.dispose();
  }

  void _handleSave() {
    if (!_formKey.currentState!.validate()) return;
    final mac = SharedDevice.normalizeMac(_macController.text.trim());
    final ip = _ipController.text.trim();
    final name = _nameController.text.trim();

    widget.onSave(DhcpStaticReservation(
      macAddress: mac,
      ipAddress: ip,
      deviceName: name.isNotEmpty ? name : null,
    ));

    // Also persist name into shared database if specified
    if (name.isNotEmpty) {
      SharedDeviceHelper.updateDeviceName(mac, name);
    }

    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final isEditing = widget.reservation != null;

    return AlertDialog(
      title: Row(
        children: [
          Icon(Icons.bookmark_border, color: Theme.of(context).colorScheme.primary, size: 22),
          const SizedBox(width: 10),
          Text(isEditing ? 'Edit Static Reservation' : 'Add Static Reservation'),
        ],
      ),
      content: SizedBox(
        width: 480,
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Friendly Name Autocomplete
                const Text(
                  'Device Name (Auto-complete from Shared Devices):',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 6),
                Autocomplete<SharedDevice>(
                  displayStringForOption: (device) => device.name,
                  initialValue: TextEditingValue(text: _nameController.text),
                  optionsBuilder: (textEditingValue) {
                    final allDevices = SharedDeviceHelper.getAllDevices();
                    if (textEditingValue.text.isEmpty) {
                      return allDevices;
                    }
                    final query = textEditingValue.text.toLowerCase();
                    return allDevices.where((d) =>
                        d.name.toLowerCase().contains(query) ||
                        d.macAddress.toLowerCase().contains(query) ||
                        (d.vendor?.toLowerCase().contains(query) ?? false));
                  },
                  onSelected: (device) {
                    setState(() {
                      _nameController.text = device.name;
                      _macController.text = device.macAddress;
                      _matchedSharedDevice = device;
                    });
                  },
                  fieldViewBuilder: (context, textEditingController, focusNode, onFieldSubmitted) {
                    // Keep _nameController synced
                    textEditingController.addListener(() {
                      _nameController.text = textEditingController.text;
                    });
                    return TextFormField(
                      controller: textEditingController,
                      focusNode: focusNode,
                      decoration: const InputDecoration(
                        labelText: 'Friendly Device Name',
                        hintText: 'e.g. Living Room Apple TV, Core Switch',
                        prefixIcon: Icon(Icons.label_outline, size: 18),
                        isDense: true,
                      ),
                    );
                  },
                ),
                const SizedBox(height: 16),

                // MAC Address Field
                TextFormField(
                  controller: _macController,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 13, fontWeight: FontWeight.w600),
                  decoration: const InputDecoration(
                    labelText: 'MAC Address *',
                    hintText: 'AA:BB:CC:DD:EE:FF',
                    prefixIcon: Icon(Icons.fingerprint, size: 18),
                    helperText: 'Standard format: AA:BB:CC:DD:EE:FF',
                    isDense: true,
                  ),
                  validator: (val) {
                    if (val == null || val.trim().isEmpty) {
                      return 'Please provide a MAC address';
                    }
                    final norm = SharedDevice.normalizeMac(val.trim());
                    if (!SharedDevice.isValidMac(norm)) {
                      return 'Invalid MAC address format';
                    }
                    return null;
                  },
                ),

                // Matched Shared Device Banner
                if (_matchedSharedDevice != null) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: AppTheme.info.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: AppTheme.info.withValues(alpha: 0.3)),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.verified, size: 16, color: AppTheme.info),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Known Suite Device: "${_matchedSharedDevice!.name}"${_matchedSharedDevice!.vendor != null ? " (${_matchedSharedDevice!.vendor})" : ""}',
                            style: TextStyle(fontSize: 12, color: AppTheme.info, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 16),

                // Reserved IP Field
                TextFormField(
                  controller: _ipController,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
                  decoration: const InputDecoration(
                    labelText: 'Reserved Static IP *',
                    hintText: 'e.g. 192.168.1.50',
                    prefixIcon: Icon(Icons.lan_outlined, size: 18),
                    isDense: true,
                  ),
                  validator: (val) {
                    if (val == null || val.trim().isEmpty) {
                      return 'Please provide a static IP address';
                    }
                    final ip = val.trim();
                    final parsed = InternetAddress.tryParse(ip);
                    final ipNum = DhcpConfig.ipToNum(ip);
                    if (parsed == null || parsed.type != InternetAddressType.IPv4 || ipNum == 0) {
                      return 'Invalid IPv4 address';
                    }
                    final cfg = widget.config;
                    final maskNum = DhcpConfig.ipToNum(cfg.subnetMask);
                    final startNum = DhcpConfig.ipToNum(cfg.startIp);
                    if (maskNum != 0 && startNum != 0) {
                      final networkNum = startNum & maskNum;
                      final broadcastNum = networkNum | (~maskNum & 0xFFFFFFFF);
                      if ((ipNum & maskNum) != networkNum) {
                        return 'IP is outside the configured subnet (${cfg.subnetMask})';
                      }
                      if (ipNum <= networkNum || ipNum >= broadcastNum) {
                        return 'Cannot reserve network or broadcast address';
                      }
                    }
                    if (ip == cfg.gatewayIp) {
                      return 'Cannot reserve the Default Gateway IP (${cfg.gatewayIp})';
                    }
                    if (widget.serverIp != null && ip == widget.serverIp) {
                      return 'Cannot reserve this host server IP (${widget.serverIp})';
                    }
                    final currentMac = SharedDevice.normalizeMac(_macController.text.trim());
                    final duplicate = cfg.staticReservations.any(
                      (r) => r.ipAddress == ip && SharedDevice.normalizeMac(r.macAddress) != currentMac,
                    );
                    if (duplicate) {
                      return 'This IP is already reserved for another MAC address';
                    }
                    return null;
                  },
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _handleSave,
          child: Text(isEditing ? 'Save Changes' : 'Add Reservation'),
        ),
      ],
    );
  }
}
