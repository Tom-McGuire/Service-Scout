import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:service_scout/domain/models/dns_record.dart';
import 'package:provider/provider.dart';
import '../../../theme/app_theme.dart';
import '../../dashboard/view_models/network_services_view_model.dart';
import '../../shared/port_input_field.dart';
import '../../shared/service_start_confirmation_dialog.dart';
import '../../shared/service_status_badge.dart';

class DnsServicePanel extends StatefulWidget {
  const DnsServicePanel({super.key});

  @override
  State<DnsServicePanel> createState() => _DnsServicePanelState();
}

class _DnsServicePanelState extends State<DnsServicePanel> {
  late TextEditingController _portController;
  late TextEditingController _upstreamController;
  final TextEditingController _domainController = TextEditingController();
  final TextEditingController _ipController = TextEditingController();
  String? _lastSyncedUpstream;
  int? _lastSyncedPort;

  @override
  void initState() {
    super.initState();
    final vm = context.read<NetworkServicesViewModel>();
    _portController = TextEditingController(text: vm.dnsPort.toString());
    _upstreamController = TextEditingController(text: vm.upstreamDnsIp ?? '');
    _lastSyncedUpstream = vm.upstreamDnsIp;
    _lastSyncedPort = vm.dnsPort;
  }

  @override
  void dispose() {
    _portController.dispose();
    _upstreamController.dispose();
    _domainController.dispose();
    _ipController.dispose();
    super.dispose();
  }

  void _applyUpstream(NetworkServicesViewModel vm, String rawIp) {
    final trimmed = rawIp.trim();
    if (trimmed.isEmpty) {
      vm.setUpstreamDnsIp(null);
      _upstreamController.clear();
      _lastSyncedUpstream = null;
      return;
    }
    final parsed = InternetAddress.tryParse(trimmed);
    if (parsed == null || parsed.type != InternetAddressType.IPv4) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Upstream DNS must be a valid IPv4 address (e.g. 8.8.8.8 or 1.1.1.1)')),
      );
      return;
    }
    vm.setUpstreamDnsIp(trimmed);
    _upstreamController.text = trimmed;
    _lastSyncedUpstream = trimmed;
  }

  void _addRecord(NetworkServicesViewModel vm) {
    final domain = _domainController.text.trim();
    final ip = _ipController.text.trim();

    if (domain.isEmpty || ip.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter both domain name and target IP address')),
      );
      return;
    }

    final parsedIp = InternetAddress.tryParse(ip);
    if (parsedIp == null || parsedIp.type != InternetAddressType.IPv4) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Target IP must be a valid IPv4 address (e.g. 192.168.1.10)')),
      );
      return;
    }

    // Allow global wildcard '*', suffix wildcard '*.domain.local', or standard domain names
    final validDomain = domain == '*' ||
        RegExp(r'^(\*\.)?[a-zA-Z0-9_\-]+(\.[a-zA-Z0-9_\-]+)*$').hasMatch(domain);
    if (!validDomain) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Invalid domain format (use e.g. gateway.local, *.lab.local, or *)')),
      );
      return;
    }

    vm.addDnsRecord(DnsRecord(domain: domain, ip: ip));
    _domainController.clear();
    _ipController.clear();
  }

  Future<void> _confirmAndToggleDns(NetworkServicesViewModel vm) async {
    if (vm.dnsStatus.isRunning) {
      await vm.toggleDns();
      return;
    }

    final confirmed = await ServiceStartConfirmationDialog.show(
      context,
      serviceName: 'DNS Server',
      confirmLabel: 'Confirm & Start DNS',
      portSummary: 'UDP ${vm.dnsPort}',
      selectedInterface: vm.selectedInterface,
      serviceRiskNotice:
          'Starting the local DNS server will answer DNS queries on this interface using your configured static records, wildcards, and active DHCP leases.',
    );

    if (confirmed) {
      await vm.toggleDns();
    }
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<NetworkServicesViewModel>();
    final isRunning = vm.dnsStatus.isRunning;
    final dnsLogs = vm.filteredLogs.where((l) => l.serviceName == 'DNS').toList();

    if (!isRunning && _lastSyncedPort != vm.dnsPort) {
      _portController.text = vm.dnsPort.toString();
      _lastSyncedPort = vm.dnsPort;
    }
    if (_lastSyncedUpstream != vm.upstreamDnsIp) {
      _upstreamController.text = vm.upstreamDnsIp ?? '';
      _lastSyncedUpstream = vm.upstreamDnsIp;
    }

    return Column(
      children: [
        // Service Control Bar
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          color: Theme.of(context).colorScheme.surfaceContainer,
          child: Row(
            children: [
              Icon(Icons.dns_outlined, size: 20, color: Theme.of(context).colorScheme.primary),
              const SizedBox(width: 8),
              const Text(
                'DNS Server',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
              ),
              const SizedBox(width: 12),
              ServiceStatusBadge(status: vm.dnsStatus),
              const Spacer(),
              PortInputField(
                controller: _portController,
                enabled: !isRunning,
                presets: const [53, 5353],
                onPortChanged: (port) => vm.setDnsPort(port),
              ),
              const SizedBox(width: 16),
              FilledButton.icon(
                onPressed: () => _confirmAndToggleDns(vm),
                style: FilledButton.styleFrom(
                  backgroundColor: isRunning ? AppTheme.error : AppTheme.success,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                ),
                icon: Icon(isRunning ? Icons.stop : Icons.play_arrow, size: 16),
                label: Text(isRunning ? 'Stop DNS' : 'Start DNS'),
              ),
            ],
          ),
        ),
        const Divider(),

        // Content Area: Split View (Records Config & Live Query Monitor)
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Left: Configured Records Panel
              Expanded(
                flex: 4,
                child: Container(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Static Host Records & Forwarding',
                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Map domain hostnames, suffix wildcards (*.lab.local), or global (*) to IP addresses. Active DHCP lease hostnames are also resolved automatically.',
                        style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                      ),
                      const SizedBox(height: 12),

                      // Upstream DNS Forwarder Row
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _upstreamController,
                              style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
                              decoration: InputDecoration(
                                labelText: 'Upstream DNS Forwarder (Optional)',
                                hintText: 'e.g. 8.8.8.8 or 1.1.1.1 (leave empty for NXDOMAIN)',
                                isDense: true,
                                suffixIcon: vm.upstreamDnsIp != null
                                    ? IconButton(
                                        icon: const Icon(Icons.clear, size: 16),
                                        tooltip: 'Disable Upstream Forwarding',
                                        onPressed: () => _applyUpstream(vm, ''),
                                      )
                                    : null,
                              ),
                              onSubmitted: (val) => _applyUpstream(vm, val),
                            ),
                          ),
                          const SizedBox(width: 8),
                          OutlinedButton(
                            onPressed: () => _applyUpstream(vm, _upstreamController.text),
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            ),
                            child: const Text('Set Forwarder', style: TextStyle(fontSize: 12)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),

                      // Add Record Form
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _domainController,
                              style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
                              decoration: const InputDecoration(
                                hintText: 'Domain (e.g. gateway.local, *.lab.local, *)',
                                isDense: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              controller: _ipController,
                              style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
                              decoration: const InputDecoration(
                                hintText: 'IP (e.g. 192.168.1.1)',
                                isDense: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton.icon(
                            onPressed: () => _addRecord(vm),
                            icon: const Icon(Icons.add, size: 16),
                            label: const Text('Add'),
                            style: FilledButton.styleFrom(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),

                      // Records Table
                      Expanded(
                        child: Container(
                          decoration: BoxDecoration(
                            border: Border.all(color: Theme.of(context).dividerColor),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: vm.dnsRecords.isEmpty
                              ? Center(
                                  child: Text(
                                    'No DNS records added yet.',
                                    style: TextStyle(color: AppTheme.textSecondary, fontSize: 12),
                                  ),
                                )
                              : ListView.separated(
                                  itemCount: vm.dnsRecords.length,
                                  separatorBuilder: (_, _) => const Divider(height: 1),
                                  itemBuilder: (context, idx) {
                                    final record = vm.dnsRecords[idx];
                                    final isWildcard = record.domain.startsWith('*');
                                    final wildcardColor = AppTheme.isDark ? Colors.amber : AppTheme.warning;
                                    return ListTile(
                                      dense: true,
                                      leading: Icon(
                                        isWildcard ? Icons.stars : Icons.public,
                                        size: 16,
                                        color: isWildcard ? wildcardColor : AppTheme.info,
                                      ),
                                      title: Text(
                                        record.domain,
                                        style: TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.bold,
                                          color: isWildcard ? wildcardColor : null,
                                        ),
                                      ),
                                      subtitle: Text(
                                        'Type: A • TTL: ${record.ttl}s',
                                        style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                                      ),
                                      trailing: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: AppTheme.info.withValues(alpha: 0.15),
                                              borderRadius: BorderRadius.circular(4),
                                            ),
                                            child: Text(
                                              record.ip,
                                              style: TextStyle(
                                                fontFamily: 'monospace',
                                                fontSize: 12,
                                                color: AppTheme.info,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          IconButton(
                                            icon: Icon(Icons.close, size: 16, color: AppTheme.error),
                                            tooltip: 'Remove Record',
                                            onPressed: () => vm.removeDnsRecord(record.domain),
                                          ),
                                        ],
                                      ),
                                    );
                                  },
                                ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              const VerticalDivider(width: 1),

              // Right: Recent DNS Queries Log
              Expanded(
                flex: 5,
                child: Container(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            'Live Query Resolution Stream',
                            style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                          ),
                          Text(
                            '${dnsLogs.length} events logged',
                            style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Expanded(
                        child: Container(
                          decoration: BoxDecoration(
                            border: Border.all(color: Theme.of(context).dividerColor),
                            borderRadius: BorderRadius.circular(8),
                            color: Theme.of(context).colorScheme.surfaceContainerLowest,
                          ),
                          child: dnsLogs.isEmpty
                              ? Center(
                                  child: Text(
                                    'No DNS queries resolved yet.',
                                    style: TextStyle(color: AppTheme.textSecondary, fontSize: 12),
                                  ),
                                )
                              : ListView.builder(
                                  itemCount: dnsLogs.length,
                                  itemBuilder: (context, idx) {
                                    final log = dnsLogs[idx];
                                    final isResolved = log.action == 'RESOLVED' || log.action == 'FORWARDED';
                                    final timeStr = DateFormat('HH:mm:ss.SSS').format(log.timestamp);
                                    return Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                      decoration: BoxDecoration(
                                        border: Border(
                                          bottom: BorderSide(
                                            color: Theme.of(context).dividerColor.withValues(alpha: 0.3),
                                          ),
                                        ),
                                      ),
                                      child: Row(
                                        children: [
                                          Text(
                                            timeStr,
                                            style: TextStyle(
                                              fontSize: 11,
                                              fontFamily: 'monospace',
                                              color: AppTheme.textSecondary,
                                            ),
                                          ),
                                          const SizedBox(width: 12),
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: isResolved
                                                  ? AppTheme.success.withValues(alpha: 0.15)
                                                  : AppTheme.warning.withValues(alpha: 0.15),
                                              borderRadius: BorderRadius.circular(4),
                                            ),
                                            child: Text(
                                              log.action,
                                              style: TextStyle(
                                                fontSize: 10,
                                                fontWeight: FontWeight.bold,
                                                color: isResolved ? AppTheme.success : AppTheme.warning,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 12),
                                          Expanded(
                                            child: Text(
                                              log.summary,
                                              style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                        ],
                                      ),
                                    );
                                  },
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
      ],
    );
  }
}
