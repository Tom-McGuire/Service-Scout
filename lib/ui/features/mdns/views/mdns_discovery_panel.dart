import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:service_scout/domain/models/mdns_service_entry.dart';
import '../../../theme/app_theme.dart';
import '../../dashboard/view_models/network_services_view_model.dart';
import '../../shared/service_start_confirmation_dialog.dart';
import '../../shared/service_status_badge.dart';

class MdnsDiscoveryPanel extends StatefulWidget {
  const MdnsDiscoveryPanel({super.key});

  @override
  State<MdnsDiscoveryPanel> createState() => _MdnsDiscoveryPanelState();
}

class _MdnsDiscoveryPanelState extends State<MdnsDiscoveryPanel> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  String _serviceTypeFilter = 'ALL';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<MdnsServiceEntry> _filterEntries(List<MdnsServiceEntry> entries) {
    final query = _searchQuery.trim().toLowerCase();
    return entries.where((entry) {
      if (_serviceTypeFilter != 'ALL' &&
          entry.serviceType != _serviceTypeFilter) {
        return false;
      }
      if (query.isEmpty) return true;
      return entry.instanceName.toLowerCase().contains(query) ||
          entry.serviceType.toLowerCase().contains(query) ||
          entry.hostname.toLowerCase().contains(query) ||
          (entry.ipAddress?.toLowerCase().contains(query) ?? false) ||
          (entry.port?.toString().contains(query) ?? false) ||
          entry.formattedTxt.toLowerCase().contains(query);
    }).toList();
  }

  bool _isAlreadyInDns(
    NetworkServicesViewModel vm,
    MdnsServiceEntry entry,
  ) {
    if (!entry.canPromoteToDns) return false;
    final host = entry.hostname.trim().toLowerCase();
    final ip = entry.ipAddress!.trim();
    return vm.dnsRecords.any(
      (r) => r.domain.trim().toLowerCase() == host && r.ip.trim() == ip,
    );
  }

  void _importToDns(
    BuildContext context,
    NetworkServicesViewModel vm,
    MdnsServiceEntry entry,
  ) {
    final ok = vm.importMdnsToDns(entry);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? 'Imported ${entry.hostname} → ${entry.ipAddress} into local DNS Server'
              : 'Cannot import: missing .local hostname or IPv4 address.',
        ),
      ),
    );
  }

  Future<void> _confirmAndToggleMdns(NetworkServicesViewModel vm) async {
    if (vm.mdnsStatus.isRunning) {
      await vm.toggleMdns();
      return;
    }

    final confirmed = await ServiceStartConfirmationDialog.show(
      context,
      serviceName: 'mDNS Discovery Listener',
      confirmLabel: 'Confirm & Start Listener',
      portSummary: 'UDP Multicast 224.0.0.251:5353 (Passive)',
      selectedInterface: vm.selectedInterface,
      serviceRiskNotice:
          'This joins the mDNS multicast group on the selected interface to passively listen for Bonjour / .local service announcements.',
    );

    if (confirmed) {
      await vm.toggleMdns();
    }
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<NetworkServicesViewModel>();
    final isRunning = vm.mdnsStatus.isRunning;
    final allServices = vm.mdnsServices;

    // Collect distinct service types for filter chips
    final distinctTypes = allServices.map((e) => e.serviceType).toSet().toList()
      ..sort();
    if (_serviceTypeFilter != 'ALL' &&
        !distinctTypes.contains(_serviceTypeFilter)) {
      _serviceTypeFilter = 'ALL';
    }

    final filtered = _filterEntries(allServices);

    return Column(
      children: [
        // Service Control Bar
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          color: Theme.of(context).colorScheme.surfaceContainer,
          child: Row(
            children: [
              Icon(
                Icons.radar_outlined,
                size: 20,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(width: 8),
              const Text(
                'mDNS / Bonjour Discovery',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
              ),
              const SizedBox(width: 12),
              ServiceStatusBadge(status: vm.mdnsStatus),
              const SizedBox(width: 12),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: AppTheme.border),
                ),
                child: Text(
                  'Multicast 224.0.0.251:5353 (Passive)',
                  style: TextStyle(
                    fontSize: 11,
                    fontFamily: 'monospace',
                    color: AppTheme.textSecondary,
                  ),
                ),
              ),
              const Spacer(),
              OutlinedButton.icon(
                onPressed:
                    allServices.isEmpty ? null : () => vm.clearMdnsServices(),
                icon: const Icon(Icons.clear_all, size: 16),
                label: const Text('Clear'),
                style: OutlinedButton.styleFrom(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                ),
              ),
              const SizedBox(width: 10),
              FilledButton.icon(
                onPressed: () => _confirmAndToggleMdns(vm),
                style: FilledButton.styleFrom(
                  backgroundColor:
                      isRunning ? AppTheme.error : AppTheme.success,
                  foregroundColor: Colors.white,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                ),
                icon: Icon(
                  isRunning ? Icons.stop : Icons.play_arrow,
                  size: 16,
                ),
                label: Text(isRunning ? 'Stop Listener' : 'Start Listener'),
              ),
            ],
          ),
        ),
        const Divider(),

        // Search & Service Type Filter Bar
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          color: Theme.of(context).colorScheme.surfaceContainerLow,
          child: Row(
            children: [
              SizedBox(
                width: 300,
                height: 32,
                child: TextField(
                  controller: _searchController,
                  style: const TextStyle(fontSize: 12),
                  decoration: InputDecoration(
                    hintText:
                        'Search host, IP, service type, or TXT metadata...',
                    prefixIcon: const Icon(Icons.search, size: 16),
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                    suffixIcon: _searchQuery.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear, size: 14),
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _searchQuery = '');
                            },
                          )
                        : null,
                  ),
                  onChanged: (val) => setState(() => _searchQuery = val),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _typeChip('ALL', 'All (${allServices.length})'),
                      for (final type in distinctTypes) ...[
                        const SizedBox(width: 6),
                        _typeChip(type, type),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        const Divider(),

        // Main Discovered Services Table
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Container(
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: AppTheme.border),
              ),
              child: Column(
                children: [
                  // Header Row
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.surfaceContainerHigh,
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(6),
                      ),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: _headerText('Service Instance'),
                        ),
                        Expanded(
                          flex: 2,
                          child: _headerText('Service Type'),
                        ),
                        Expanded(
                          flex: 2,
                          child: _headerText('Hostname (.local)'),
                        ),
                        Expanded(
                          flex: 2,
                          child: _headerText('IPv4 Address'),
                        ),
                        SizedBox(
                          width: 64,
                          child: _headerText('Port'),
                        ),
                        Expanded(
                          flex: 3,
                          child: _headerText('TXT Metadata'),
                        ),
                        SizedBox(
                          width: 145,
                          child: _headerText('DNS Action'),
                        ),
                      ],
                    ),
                  ),
                  const Divider(),

                  // Table Body
                  Expanded(
                    child: filtered.isEmpty
                        ? _buildEmptyState(context, isRunning, allServices.isNotEmpty)
                        : ListView.separated(
                            itemCount: filtered.length,
                            separatorBuilder: (_, _) => const Divider(),
                            itemBuilder: (context, index) {
                              final entry = filtered[index];
                              final inDns = _isAlreadyInDns(vm, entry);

                              return Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
                                ),
                                child: Row(
                                  children: [
                                    // Instance Name
                                    Expanded(
                                      flex: 3,
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              entry.instanceName,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                          if (entry.packetCount > 1) ...[
                                            const SizedBox(width: 6),
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 5,
                                                vertical: 1,
                                              ),
                                              decoration: BoxDecoration(
                                                color: Theme.of(context)
                                                    .colorScheme
                                                    .surfaceContainerHighest,
                                                borderRadius:
                                                    BorderRadius.circular(8),
                                              ),
                                              child: Text(
                                                '${entry.packetCount}x',
                                                style: TextStyle(
                                                  fontSize: 10,
                                                  fontFamily: 'monospace',
                                                  color: AppTheme.textSecondary,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),

                                    // Service Type
                                    Expanded(
                                      flex: 2,
                                      child: Align(
                                        alignment: Alignment.centerLeft,
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: Theme.of(context)
                                                .colorScheme
                                                .primary
                                                .withValues(alpha: 0.12),
                                            borderRadius:
                                                BorderRadius.circular(4),
                                            border: Border.all(
                                              color: Theme.of(context)
                                                  .colorScheme
                                                  .primary
                                                  .withValues(alpha: 0.35),
                                            ),
                                          ),
                                          child: Text(
                                            entry.serviceType,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 11,
                                              fontFamily: 'monospace',
                                              color: Theme.of(context)
                                                  .colorScheme
                                                  .primary,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),

                                    // Hostname
                                    Expanded(
                                      flex: 2,
                                      child: Text(
                                        entry.hostname.isEmpty
                                            ? '-'
                                            : entry.hostname,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 12,
                                          fontFamily: 'monospace',
                                        ),
                                      ),
                                    ),

                                    // IPv4 Address
                                    Expanded(
                                      flex: 2,
                                      child: Text(
                                        entry.ipAddress ?? '-',
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 12,
                                          fontFamily: 'monospace',
                                        ),
                                      ),
                                    ),

                                    // Port
                                    SizedBox(
                                      width: 64,
                                      child: Text(
                                        entry.port?.toString() ?? '-',
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontFamily: 'monospace',
                                          color: AppTheme.textSecondary,
                                        ),
                                      ),
                                    ),

                                    // TXT Metadata
                                    Expanded(
                                      flex: 3,
                                      child: entry.txtRecords.isEmpty
                                          ? Text(
                                              '-',
                                              style: TextStyle(
                                                fontSize: 11,
                                                color: AppTheme.textSecondary,
                                              ),
                                            )
                                          : Wrap(
                                              spacing: 4,
                                              runSpacing: 4,
                                              children: entry.txtRecords.entries
                                                  .take(4)
                                                  .map((kv) {
                                                final label = kv.value.isEmpty
                                                    ? kv.key
                                                    : '${kv.key}=${kv.value}';
                                                return Container(
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                    horizontal: 5,
                                                    vertical: 1,
                                                  ),
                                                  decoration: BoxDecoration(
                                                    color: Theme.of(context)
                                                        .colorScheme
                                                        .surfaceContainerHighest,
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                      4,
                                                    ),
                                                    border: Border.all(
                                                      color: AppTheme.border,
                                                    ),
                                                  ),
                                                  child: Text(
                                                    label,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      fontSize: 10,
                                                      fontFamily: 'monospace',
                                                      color: AppTheme
                                                          .textSecondary,
                                                    ),
                                                  ),
                                                );
                                              }).toList(),
                                            ),
                                    ),

                                    // 1-Click Import to DNS Server Action
                                    SizedBox(
                                      width: 145,
                                      child: Align(
                                        alignment: Alignment.centerLeft,
                                        child: inDns
                                            ? Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 8,
                                                  vertical: 4,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: AppTheme.success
                                                      .withValues(alpha: 0.14),
                                                  borderRadius:
                                                      BorderRadius.circular(6),
                                                  border: Border.all(
                                                    color: AppTheme.success
                                                        .withValues(alpha: 0.4),
                                                  ),
                                                ),
                                                child: Row(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    Icon(
                                                      Icons.check_circle_outline,
                                                      size: 14,
                                                      color: AppTheme.success,
                                                    ),
                                                    const SizedBox(width: 4),
                                                    Text(
                                                      'In DNS',
                                                      style: TextStyle(
                                                        fontSize: 11,
                                                        fontWeight:
                                                            FontWeight.w600,
                                                        color: AppTheme.success,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              )
                                            : OutlinedButton.icon(
                                                onPressed: entry.canPromoteToDns
                                                    ? () => _importToDns(
                                                          context,
                                                          vm,
                                                          entry,
                                                        )
                                                    : null,
                                                icon: const Icon(
                                                  Icons.dns_outlined,
                                                  size: 14,
                                                ),
                                                label: const Text(
                                                  'Import to DNS',
                                                  style:
                                                      TextStyle(fontSize: 11),
                                                ),
                                                style: OutlinedButton.styleFrom(
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                    horizontal: 8,
                                                    vertical: 6,
                                                  ),
                                                  visualDensity:
                                                      VisualDensity.compact,
                                                ),
                                              ),
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _typeChip(String value, String label) {
    return ChoiceChip(
      label: Text(
        label,
        style: const TextStyle(fontSize: 11, fontFamily: 'monospace'),
      ),
      selected: _serviceTypeFilter == value,
      onSelected: (_) => setState(() => _serviceTypeFilter = value),
      visualDensity: VisualDensity.compact,
    );
  }

  Widget _headerText(String label) {
    return Text(
      label,
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.bold,
        color: AppTheme.textSecondary,
      ),
    );
  }

  Widget _buildEmptyState(
    BuildContext context,
    bool isRunning,
    bool hasUnfilteredEntries,
  ) {
    if (hasUnfilteredEntries) {
      return Center(
        child: Text(
          'No mDNS services match your current search or filter.',
          style: TextStyle(color: AppTheme.textSecondary, fontSize: 12),
        ),
      );
    }

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.radar_outlined,
              size: 36,
              color: AppTheme.textMuted,
            ),
            const SizedBox(height: 10),
            Text(
              isRunning
                  ? 'Listening passively on 224.0.0.251:5353 for mDNS / Bonjour announcements...'
                  : 'Passive mDNS / Zeroconf Listener is stopped.',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppTheme.textPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Click "Start Listener" to discover local .local hostnames and DNS-SD services\n'
              '(_sacn._udp, _artnet._udp, _dante._udp, _http._tcp, _smb._tcp) and promote hosts to the local DNS Server.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
            ),
          ],
        ),
      ),
    );
  }
}
