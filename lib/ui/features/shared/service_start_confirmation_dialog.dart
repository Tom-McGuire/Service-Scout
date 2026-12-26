import 'package:material_ui/material_ui.dart';
import 'package:service_scout/domain/models/network_interface_info.dart';
import '../../theme/app_theme.dart';

class ServiceStartConfirmationDialog extends StatelessWidget {
  final String serviceName;
  final String confirmLabel;
  final String portSummary;
  final NetworkInterfaceInfo? selectedInterface;
  final String serviceRiskNotice;
  final String? extraNotice;

  const ServiceStartConfirmationDialog({
    super.key,
    required this.serviceName,
    required this.confirmLabel,
    required this.portSummary,
    required this.selectedInterface,
    required this.serviceRiskNotice,
    this.extraNotice,
  });

  static Future<bool> show(
    BuildContext context, {
    required String serviceName,
    required String confirmLabel,
    required String portSummary,
    required NetworkInterfaceInfo? selectedInterface,
    required String serviceRiskNotice,
    String? extraNotice,
  }) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => ServiceStartConfirmationDialog(
        serviceName: serviceName,
        confirmLabel: confirmLabel,
        portSummary: portSummary,
        selectedInterface: selectedInterface,
        serviceRiskNotice: serviceRiskNotice,
        extraNotice: extraNotice,
      ),
    );
    return result == true;
  }

  @override
  Widget build(BuildContext context) {
    final adapterName = selectedInterface?.name ?? 'Default (All Interfaces)';
    final ipDisplay = selectedInterface != null
        ? '${selectedInterface!.ip} (/${selectedInterface!.prefixLength})'
        : '0.0.0.0';
    final subnetMask = selectedInterface?.subnetMask;

    return AlertDialog(
      title: Row(
        children: [
          Icon(Icons.warning_amber_rounded, color: AppTheme.warning, size: 22),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Confirm Start — $serviceName',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Please verify the target network adapter and IP address before starting $serviceName:',
                style: TextStyle(fontSize: 13, color: AppTheme.textPrimary),
              ),
              const SizedBox(height: 12),

              // Highlighted Selected Network Adapter & IP Summary Box
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: AppTheme.warning.withValues(alpha: 0.55),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _detailRow(
                      icon: Icons.settings_ethernet,
                      label: 'Network Adapter',
                      value: adapterName,
                    ),
                    const SizedBox(height: 6),
                    _detailRow(
                      icon: Icons.lan_outlined,
                      label: 'IP Address',
                      value: ipDisplay,
                    ),
                    if (subnetMask != null && subnetMask.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      _detailRow(
                        icon: Icons.grid_view_outlined,
                        label: 'Subnet Mask',
                        value: subnetMask,
                      ),
                    ],
                    const SizedBox(height: 6),
                    _detailRow(
                      icon: Icons.podcasts_outlined,
                      label: 'Port / Scope',
                      value: portSummary,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // Corporate / Production Network Warning Banner
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppTheme.warning.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: AppTheme.warning.withValues(alpha: 0.4),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.business_outlined,
                      size: 18,
                      color: AppTheme.warning,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Corporate & Production Network Warning: Double-check that this adapter is connected to an isolated lab or test network. Applying local services to a corporate or managed LAN by mistake can disrupt other devices or trigger network security alerts.',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppTheme.textPrimary,
                          height: 1.4,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),

              // Service-specific notice
              Text(
                serviceRiskNotice,
                style: TextStyle(
                  fontSize: 12,
                  color: AppTheme.textSecondary,
                  height: 1.4,
                ),
              ),
              if (extraNotice != null && extraNotice!.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  extraNotice!,
                  style: TextStyle(
                    fontSize: 12,
                    color: AppTheme.textSecondary,
                    height: 1.4,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: AppTheme.warning,
            foregroundColor: Colors.white,
          ),
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(confirmLabel),
        ),
      ],
    );
  }

  Widget _detailRow({
    required IconData icon,
    required String label,
    required String value,
  }) {
    return Row(
      children: [
        Icon(icon, size: 15, color: AppTheme.textSecondary),
        const SizedBox(width: 8),
        SizedBox(
          width: 112,
          child: Text(
            '$label:',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: AppTheme.textSecondary,
            ),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              fontFamily: 'monospace',
              color: AppTheme.textPrimary,
            ),
          ),
        ),
      ],
    );
  }
}
