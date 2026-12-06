import 'dart:async';
import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:network_suite_shared/network_suite_shared.dart';
import '../../../../data/repositories/network_services_repository.dart';
import '../../../../data/services/device/mac_address_helper.dart';
import '../../../../data/services/export/csv_export_service.dart';
import '../../../../data/services/storage/settings_storage_service.dart';
import '../../../../domain/models/dhcp_config.dart';
import '../../../../domain/models/dhcp_lease.dart';
import '../../../../domain/models/dhcp_static_reservation.dart';
import '../../../../domain/models/dns_record.dart';
import '../../../../domain/models/launch_adapter_config.dart';
import '../../../../domain/models/mdns_service_entry.dart';
import '../../../../domain/models/network_interface_info.dart';
import '../../../../domain/models/service_log_record.dart';
import '../../../../domain/models/service_status.dart';
import '../../../../domain/models/wol_device.dart';

class NetworkServicesViewModel extends ChangeNotifier {
  final NetworkServicesRepository _repository;
  final LaunchAdapterConfig? initialAdapterConfig;

  List<NetworkInterfaceInfo> _interfaces = [];
  NetworkInterfaceInfo? _selectedInterface;
  bool _hasElevatedPrivileges = false;
  bool _disposed = false;
  bool _hasAppliedInitialAdapterOverride = false;
  bool _hasPersistedDhcpConfig = false;
  bool _isDemoMode = false;

  int _dnsPort = 53;
  int _ntpPort = 123;
  int _dhcpPort = 67;
  String? _dhcpValidationError;

  late DhcpConfig _dhcpConfig;

  ServiceLogRecord? _selectedLog;
  String _logFilter = 'ALL';
  String _searchQuery = '';

  // M2: Cache filtered logs to prevent re-filtering 4+ times per frame
  List<ServiceLogRecord>? _cachedFilteredLogs;

  StreamSubscription? _logSub;
  StreamSubscription? _dnsSub;
  StreamSubscription? _ntpSub;
  StreamSubscription? _dhcpSub;
  StreamSubscription? _leaseSub;
  StreamSubscription? _mdnsStatusSub;
  StreamSubscription? _mdnsServicesSub;
  StreamSubscription? _wolSub;
  StreamSubscription? _sharedDbSub;

  NetworkServicesViewModel({
    NetworkServicesRepository? repository,
    this.initialAdapterConfig,
  }) : _repository = repository ?? NetworkServicesRepository() {
    _dhcpConfig = _repository.dhcpConfig;
    _init();
  }

  @override
  void notifyListeners() {
    if (_disposed) return;
    super.notifyListeners();
  }

  // Getters
  List<NetworkInterfaceInfo> get interfaces => _interfaces;
  NetworkInterfaceInfo? get selectedInterface => _selectedInterface;
  bool get hasElevatedPrivileges => _hasElevatedPrivileges;

  int get dnsPort => _dnsPort;
  int get ntpPort => _ntpPort;
  int get dhcpPort => _dhcpPort;

  ServiceStatus get dnsStatus => _repository.dnsStatus;
  ServiceStatus get ntpStatus => _repository.ntpStatus;
  ServiceStatus get dhcpStatus => _repository.dhcpStatus;
  ServiceStatus get mdnsStatus => _repository.mdnsStatus;

  DhcpConfig get dhcpConfig => _dhcpConfig;
  List<DhcpLease> get dhcpLeases => _repository.dhcpLeases;
  List<DnsRecord> get dnsRecords => _repository.dnsRecords;
  String? get upstreamDnsIp => _repository.upstreamDnsIp;
  List<MdnsServiceEntry> get mdnsServices => _repository.mdnsServices;
  List<WolDevice> get wolDevices => _repository.wolDevices;

  ServiceLogRecord? get selectedLog => _selectedLog;
  String? get dhcpValidationError => _dhcpValidationError;
  String get logFilter => _logFilter;
  String get searchQuery => _searchQuery;
  DateTime get currentTime => DateTime.now();

  bool get isAnyServiceRunning =>
      dnsStatus.isRunning ||
      ntpStatus.isRunning ||
      dhcpStatus.isRunning ||
      mdnsStatus.isRunning;
  bool get isDemoMode => _isDemoMode;

  String? get activeErrorMessage {
    if (_dhcpValidationError != null) return 'DHCP Config: $_dhcpValidationError';
    if (dnsStatus.hasError) return 'DNS: ${dnsStatus.lastError}';
    if (ntpStatus.hasError) return 'NTP: ${ntpStatus.lastError}';
    if (dhcpStatus.hasError) return 'DHCP: ${dhcpStatus.lastError}';
    if (mdnsStatus.hasError) return 'mDNS: ${mdnsStatus.lastError}';
    return null;
  }

  List<ServiceLogRecord> get filteredLogs {
    if (_cachedFilteredLogs != null) return _cachedFilteredLogs!;

    final result = _repository.logs.where((log) {
      if (_logFilter != 'ALL') {
        if (log.serviceName != _logFilter) return false;
      }
      if (_searchQuery.isNotEmpty) {
        final query = _searchQuery.toLowerCase();
        final matchesSummary = log.summary.toLowerCase().contains(query);
        final matchesAction = log.action.toLowerCase().contains(query);
        final matchesClient = log.clientAddress?.toLowerCase().contains(query) ?? false;
        if (!matchesSummary && !matchesAction && !matchesClient) return false;
      }
      return true;
    }).toList();

    _cachedFilteredLogs = result;
    return result;
  }

  void _invalidateLogCache() {
    _cachedFilteredLogs = null;
  }

  Future<void> _init() async {
    final persisted = await _repository.loadSettings();
    _hasElevatedPrivileges = await _repository.checkPrivileges();
    _interfaces = await _repository.getInterfaces();
    if (_disposed) return;

    if (persisted != null) {
      if (persisted.dnsPort != null) _dnsPort = persisted.dnsPort!;
      if (persisted.ntpPort != null) _ntpPort = persisted.ntpPort!;
      if (persisted.dhcpPort != null) _dhcpPort = persisted.dhcpPort!;
      if (persisted.upstreamDnsIp != null) {
        _repository.setUpstreamDnsIp(persisted.upstreamDnsIp);
      }
      if (persisted.dnsRecords != null) {
        _repository.setDnsRecords(persisted.dnsRecords!);
      }
      if (persisted.dhcpConfig != null) {
        _dhcpConfig = persisted.dhcpConfig!;
        _repository.updateDhcpConfig(_dhcpConfig);
        _hasPersistedDhcpConfig = true;
      }
      if (persisted.activeLeases != null && persisted.activeLeases!.isNotEmpty) {
        _repository.restoreDhcpLeases(persisted.activeLeases!);
      }
    }

    if (_interfaces.isNotEmpty) {
      final matchedOverride = _consumeInitialAdapterOverride();
      if (matchedOverride != null) {
        _selectedInterface = matchedOverride;
      } else if (_selectedInterface != null) {
        _selectedInterface = _resolvePreservedInterface(_selectedInterface!);
      } else if (persisted?.selectedInterfaceName != null) {
        _selectedInterface = _interfaces.firstWhere(
          (i) => i.name == persisted!.selectedInterfaceName,
          orElse: () => _interfaces.first,
        );
      } else {
        _selectedInterface = _interfaces.first;
      }

      if (persisted?.dhcpConfig == null) {
        _applyInterfaceToDhcpDefaults(_selectedInterface!);
      }
    }

    _logSub = _repository.logsStream.listen((_) {
      _invalidateLogCache();
      notifyListeners();
    });
    _dnsSub = _repository.dnsStatusStream.listen((_) => notifyListeners());
    _ntpSub = _repository.ntpStatusStream.listen((_) => notifyListeners());
    _dhcpSub = _repository.dhcpStatusStream.listen((_) => notifyListeners());
    _leaseSub = _repository.dhcpLeasesStream.listen((_) {
      if (!_isDemoMode) {
        _persistSettings();
      }
      notifyListeners();
    });
    _wolSub = _repository.wolDevicesStream.listen((_) => notifyListeners());
    _mdnsStatusSub = _repository.mdnsStatusStream.listen((_) => notifyListeners());
    _mdnsServicesSub = _repository.mdnsServicesStream.listen((_) => notifyListeners());

    try {
      if (SharedDeviceDatabase.instance.isInitialized) {
        _sharedDbSub = SharedDeviceDatabase.instance.onDatabaseChanged.listen((_) {
          notifyListeners();
        });
      }
    } catch (_) {}

    notifyListeners();
  }

  void _persistSettings() {
    if (_isDemoMode) return;
    _repository.saveSettings(
      AppPersistedSettings(
        dhcpConfig: _dhcpConfig,
        dnsRecords: _repository.dnsRecords,
        upstreamDnsIp: _repository.upstreamDnsIp,
        dhcpPort: _dhcpPort,
        dnsPort: _dnsPort,
        ntpPort: _ntpPort,
        selectedInterfaceName: _selectedInterface?.name,
        activeLeases: _repository.dhcpLeases,
      ),
    );
  }

  void _applyInterfaceToDhcpDefaults(NetworkInterfaceInfo iface) {
    final defaultGw = iface.defaultGateway ?? iface.ip;
    var candidateStart = iface.hostIpPlusOne;
    if (candidateStart == defaultGw) {
      final gwNum = DhcpConfig.ipToNum(defaultGw);
      if (gwNum != 0) {
        candidateStart = DhcpConfig.numToIp(gwNum + 1);
      }
    }
    _dhcpConfig = _dhcpConfig.copyWith(
      startIp: candidateStart,
      subnetMask: iface.subnetMask,
      gatewayIp: defaultGw,
      dnsServerIp: _dhcpConfig.useLocalDns ? iface.ip : defaultGw,
    );
    _repository.updateDhcpConfig(_dhcpConfig);
  }

  NetworkInterfaceInfo? _consumeInitialAdapterOverride() {
    if (_hasAppliedInitialAdapterOverride) return null;
    _hasAppliedInitialAdapterOverride = true;
    return initialAdapterConfig?.matchInterface(_interfaces);
  }

  NetworkInterfaceInfo _resolvePreservedInterface(
    NetworkInterfaceInfo previous,
  ) {
    return _interfaces.firstWhere(
      (i) => i.name == previous.name && i.ip == previous.ip,
      orElse: () => _interfaces.firstWhere(
        (i) => i.name == previous.name,
        orElse: () => _interfaces.first,
      ),
    );
  }

  void selectInterface(NetworkInterfaceInfo iface) {
    _hasAppliedInitialAdapterOverride = true;
    _selectedInterface = iface;
    if (!dhcpStatus.isRunning) {
      _applyInterfaceToDhcpDefaults(iface);
    }
    if (mdnsStatus.isRunning) {
      final addr = InternetAddress.tryParse(iface.ip);
      _repository.startMdns(bindAddress: addr ?? InternetAddress.anyIPv4);
    }
    _persistSettings();
    notifyListeners();
  }

  Future<void> refreshInterfaces() async {
    _interfaces = await _repository.getInterfaces();
    if (_disposed) return;
    if (_interfaces.isNotEmpty) {
      final wasUnselected = _selectedInterface == null;
      final matchedOverride = _consumeInitialAdapterOverride();
      if (matchedOverride != null) {
        _selectedInterface = matchedOverride;
        if (!dhcpStatus.isRunning && !_hasPersistedDhcpConfig) {
          _applyInterfaceToDhcpDefaults(_selectedInterface!);
        }
      } else if (_selectedInterface != null) {
        _selectedInterface = _resolvePreservedInterface(_selectedInterface!);
      } else {
        _selectedInterface = _interfaces.first;
        if (wasUnselected && !dhcpStatus.isRunning && !_hasPersistedDhcpConfig) {
          _applyInterfaceToDhcpDefaults(_selectedInterface!);
        }
      }
    }
    notifyListeners();
  }

  Future<void> startDemoWalkthrough() async {
    _isDemoMode = true;
    _selectedLog = null;
    _logFilter = 'ALL';
    _searchQuery = '';

    // 1. Sample DNS records (strictly in-memory, no persistence)
    _repository.setDnsRecords(const [
      DnsRecord(domain: 'router.lab', ip: '192.168.1.1'),
      DnsRecord(domain: 'nas.lab', ip: '192.168.1.50'),
      DnsRecord(domain: '*.lab', ip: '192.168.1.100'),
    ]);

    // 2. Sample DHCP leases (strictly in-memory, no persistence)
    final now = DateTime.now();
    _repository.restoreDhcpLeases([
      DhcpLease(
        ipAddress: '192.168.1.101',
        macAddress: '00:1A:2B:3C:4D:5E',
        hostname: 'MacBook-Pro',
        leaseStart: now,
        leaseDurationSeconds: 86400,
        friendlyName: 'MacBook Pro 16"',
      ),
      DhcpLease(
        ipAddress: '192.168.1.102',
        macAddress: 'B8:27:EB:11:22:33',
        hostname: 'RaspberryPi-DNS',
        leaseStart: now,
        leaseDurationSeconds: 86400,
        friendlyName: 'Pi-hole DNS',
      ),
      DhcpLease(
        ipAddress: '192.168.1.105',
        macAddress: '3C:06:30:AA:BB:CC',
        hostname: 'Workstation-Win11',
        leaseStart: now,
        leaseDurationSeconds: 86400,
        friendlyName: 'Studio Workstation',
      ),
    ], silent: true);

    // 3. Sample WOL devices (strictly in-memory, no persistence or logs)
    _repository.setWolDevicesInMemory(const [
      WolDevice(
        id: 'demo_1',
        name: 'Studio Workstation',
        macAddress: '3C:06:30:AA:BB:CC',
        ipAddress: '192.168.1.105',
        port: 9,
      ),
      WolDevice(
        id: 'demo_2',
        name: 'Backup Synology NAS',
        macAddress: '00:11:32:44:55:66',
        ipAddress: '192.168.1.50',
        port: 9,
      ),
    ]);

    // 3b. Sample mDNS / Bonjour discovered services (strictly in-memory)
    _repository.setMdnsServicesInMemory([
      MdnsServiceEntry(
        id: 'foh-console._sacn._udp.local',
        instanceName: 'FOH Lighting Console',
        serviceType: '_sacn._udp.local',
        hostname: 'foh-console.local',
        ipAddress: '192.168.1.40',
        port: 5568,
        txtRecords: const {'model': 'MA3-Compact', 'universes': '1-8', 'fw': '2.1.1'},
        firstSeen: now.subtract(const Duration(minutes: 4)),
        lastSeen: now.subtract(const Duration(seconds: 3)),
        packetCount: 14,
        ttl: 120,
      ),
      MdnsServiceEntry(
        id: 'stagebox-a._dante._udp.local',
        instanceName: 'Stagebox A (Rio3224)',
        serviceType: '_dante._udp.local',
        hostname: 'stagebox-a.local',
        ipAddress: '192.168.1.42',
        port: 4440,
        txtRecords: const {'mf': 'Yamaha', 'rate': '48000', 'channels': '32x16'},
        firstSeen: now.subtract(const Duration(minutes: 3)),
        lastSeen: now.subtract(const Duration(seconds: 6)),
        packetCount: 11,
        ttl: 120,
      ),
      MdnsServiceEntry(
        id: 'led-wall-node._artnet._udp.local',
        instanceName: 'LED Wall Node 01',
        serviceType: '_artnet._udp.local',
        hostname: 'led-wall-01.local',
        ipAddress: '192.168.1.45',
        port: 6454,
        txtRecords: const {'net': '0', 'subnet': '1', 'ports': '4'},
        firstSeen: now.subtract(const Duration(minutes: 2)),
        lastSeen: now.subtract(const Duration(seconds: 9)),
        packetCount: 7,
        ttl: 120,
      ),
      MdnsServiceEntry(
        id: 'synology-nas._smb._tcp.local',
        instanceName: 'Backup Synology NAS',
        serviceType: '_smb._tcp.local',
        hostname: 'nas.local',
        ipAddress: '192.168.1.50',
        port: 445,
        txtRecords: const {'model': 'DS923+', 'share': 'MediaBackup'},
        firstSeen: now.subtract(const Duration(minutes: 5)),
        lastSeen: now.subtract(const Duration(seconds: 12)),
        packetCount: 18,
        ttl: 4500,
      ),
      MdnsServiceEntry(
        id: 'pihole-web._http._tcp.local',
        instanceName: 'Pi-hole Admin UI',
        serviceType: '_http._tcp.local',
        hostname: 'pihole.local',
        ipAddress: '192.168.1.102',
        port: 80,
        txtRecords: const {'path': '/admin', 'tls': 'false'},
        firstSeen: now.subtract(const Duration(minutes: 1)),
        lastSeen: now.subtract(const Duration(seconds: 15)),
        packetCount: 5,
        ttl: 120,
      ),
    ]);

    // 4. Sample protocol transaction logs across DHCP, DNS, NTP, and WOL
    _repository.setLogsImmediate([
      ServiceLogRecord(
        id: 'demo_log_1',
        timestamp: now.subtract(const Duration(seconds: 2)),
        serviceType: ServiceType.dhcp,
        severity: LogSeverity.success,
        action: 'ACK',
        summary:
            'Assigned 192.168.1.105 to 3C:06:30:AA:BB:CC (Workstation-Win11)',
        clientAddress: '192.168.1.105',
        details: 'Message: DHCPACK\n'
            'Client MAC: 3C:06:30:AA:BB:CC\n'
            'Assigned IP: 192.168.1.105\n'
            'Subnet Mask: 255.255.255.0\n'
            'Gateway: 192.168.1.1\n'
            'Lease Duration: 86400s (24h)',
      ),
      ServiceLogRecord(
        id: 'demo_log_2',
        timestamp: now.subtract(const Duration(seconds: 5)),
        serviceType: ServiceType.dns,
        severity: LogSeverity.success,
        action: 'RESOLVED',
        summary: 'Resolved A query for router.lab -> 192.168.1.1',
        clientAddress: '192.168.1.101',
        details: 'Query: router.lab (IN A)\n'
            'Client: 192.168.1.101\n'
            'Answer: 192.168.1.1 (TTL 300s)\n'
            'Source: Local DNS Record',
      ),
      ServiceLogRecord(
        id: 'demo_log_3',
        timestamp: now.subtract(const Duration(seconds: 9)),
        serviceType: ServiceType.ntp,
        severity: LogSeverity.info,
        action: 'TIME_SYNC',
        summary: 'Served Stratum 2 NTP time sync reply to 192.168.1.102',
        clientAddress: '192.168.1.102',
        details: 'Client: 192.168.1.102\n'
            'Protocol: SNTP / NTPv4 (Mode 4 Server)\n'
            'Stratum: 2\n'
            'Reference Clock: Local System UTC',
      ),
      ServiceLogRecord(
        id: 'demo_log_4',
        timestamp: now.subtract(const Duration(seconds: 14)),
        serviceType: ServiceType.wol,
        severity: LogSeverity.success,
        action: 'MAGIC_PACKET',
        summary:
            'Sent Wake-on-LAN Magic Packet to "Studio Workstation" (3C:06:30:AA:BB:CC) on port 9',
        clientAddress: '192.168.1.105',
        details: 'Device: Studio Workstation\n'
            'Target MAC: 3C:06:30:AA:BB:CC\n'
            'Broadcast: 255.255.255.255:9\n'
            'Payload: 102 bytes (6x0xFF + 16xMAC)',
      ),
    ]);

    _invalidateLogCache();
    notifyListeners();
  }

  Future<void> loadDemoData() => startDemoWalkthrough();

  void endDemoWalkthrough() => clearAllLogsAndDemoData();

  void clearAllLogsAndDemoData() {
    _isDemoMode = false;
    _repository.setDnsRecords(const []);
    _repository.clearDhcpLeases(silent: true);
    _repository.setWolDevicesInMemory(const []);
    _repository.clearMdnsServices();
    _repository.clearLogs();
    _selectedLog = null;
    _logFilter = 'ALL';
    _searchQuery = '';
    _invalidateLogCache();
    notifyListeners();
  }

  void setDnsPort(int port) {
    if (port >= 1 && port <= 65535) {
      _dnsPort = port;
      _persistSettings();
      notifyListeners();
    }
  }

  void setNtpPort(int port) {
    if (port >= 1 && port <= 65535) {
      _ntpPort = port;
      _persistSettings();
      notifyListeners();
    }
  }

  void setDhcpPort(int port) {
    if (port >= 1 && port <= 65535) {
      _dhcpPort = port;
      _persistSettings();
      notifyListeners();
    }
  }

  void setUseLocalDns(bool useLocal) {
    final hostIp = _selectedInterface?.ip ?? '127.0.0.1';
    _dhcpConfig = _dhcpConfig.copyWith(
      useLocalDns: useLocal,
      dnsServerIp: useLocal ? hostIp : _dhcpConfig.dnsServerIp,
    );
    _dhcpValidationError = null;
    _repository.updateDhcpConfig(_dhcpConfig);
    _persistSettings();
    notifyListeners();
  }

  void updateDhcpConfig(DhcpConfig config) {
    _dhcpConfig = config;
    _dhcpValidationError = null;
    _repository.updateDhcpConfig(config);
    _persistSettings();
    notifyListeners();
  }

  // Service toggles
  Future<void> toggleDns() async {
    if (dnsStatus.isRunning) {
      await _repository.stopDns();
    } else {
      InternetAddress? addr;
      if (_selectedInterface != null) {
        addr = InternetAddress.tryParse(_selectedInterface!.ip);
      }
      await _repository.startDns(port: _dnsPort, bindAddress: addr ?? InternetAddress.anyIPv4);
    }
    notifyListeners();
  }

  Future<void> toggleNtp() async {
    if (ntpStatus.isRunning) {
      await _repository.stopNtp();
    } else {
      InternetAddress? addr;
      if (_selectedInterface != null) {
        addr = InternetAddress.tryParse(_selectedInterface!.ip);
      }
      await _repository.startNtp(port: _ntpPort, bindAddress: addr ?? InternetAddress.anyIPv4);
    }
    notifyListeners();
  }

  Future<void> toggleDhcp() async {
    if (dhcpStatus.isRunning) {
      await _repository.stopDhcp();
    } else {
      if (_dhcpConfig.useLocalDns && _selectedInterface != null) {
        _dhcpConfig = _dhcpConfig.copyWith(dnsServerIp: _selectedInterface!.ip);
        _repository.updateDhcpConfig(_dhcpConfig);
      }

      final validationErrors = _dhcpConfig.validate(serverIp: _selectedInterface?.ip);
      if (validationErrors.isNotEmpty) {
        _dhcpValidationError = validationErrors.first;
        _repository.logServiceEvent(
          serviceType: ServiceType.dhcp,
          action: 'CONFIG_ERROR',
          summary: 'Cannot start DHCP Server: ${validationErrors.join(" ")}',
          severity: LogSeverity.error,
          details: validationErrors.join('\n'),
        );
        notifyListeners();
        return;
      }
      _dhcpValidationError = null;

      InternetAddress? addr;
      if (_selectedInterface != null) {
        addr = InternetAddress.tryParse(_selectedInterface!.ip);
      }
      // H1: Bind consistently with startAll and provide serverIp
      await _repository.startDhcp(
        port: _dhcpPort,
        bindAddress: addr ?? InternetAddress.anyIPv4,
        serverIp: _selectedInterface?.ip,
      );
    }
    notifyListeners();
  }

  Future<void> startAll() async {
    InternetAddress? addr;
    if (_selectedInterface != null) {
      addr = InternetAddress.tryParse(_selectedInterface!.ip);
    }
    if (_dhcpConfig.useLocalDns && _selectedInterface != null) {
      _dhcpConfig = _dhcpConfig.copyWith(dnsServerIp: _selectedInterface!.ip);
      _repository.updateDhcpConfig(_dhcpConfig);
    }

    await _repository.startDns(port: _dnsPort, bindAddress: addr ?? InternetAddress.anyIPv4);
    await _repository.startNtp(port: _ntpPort, bindAddress: addr ?? InternetAddress.anyIPv4);

    final validationErrors = _dhcpConfig.validate(serverIp: _selectedInterface?.ip);
    if (validationErrors.isNotEmpty) {
      _dhcpValidationError = validationErrors.first;
      _repository.logServiceEvent(
        serviceType: ServiceType.dhcp,
        action: 'CONFIG_ERROR',
        summary: 'Cannot start DHCP Server: ${validationErrors.join(" ")}',
        severity: LogSeverity.error,
        details: validationErrors.join('\n'),
      );
    } else {
      _dhcpValidationError = null;
      await _repository.startDhcp(
        port: _dhcpPort,
        bindAddress: addr ?? InternetAddress.anyIPv4,
        serverIp: _selectedInterface?.ip,
      );
    }
    notifyListeners();
  }

  Future<void> stopAll() async {
    await _repository.stopAll();
    notifyListeners();
  }

  // DNS Records & Forwarder Management
  void addDnsRecord(DnsRecord record) {
    _repository.addDnsRecord(record);
    _persistSettings();
    notifyListeners();
  }

  void removeDnsRecord(String domain) {
    _repository.removeDnsRecord(domain);
    _persistSettings();
    notifyListeners();
  }

  void setUpstreamDnsIp(String? ip) {
    _repository.setUpstreamDnsIp(ip);
    _persistSettings();
    notifyListeners();
  }

  // mDNS / Bonjour Discovery Operations
  Future<void> toggleMdns() async {
    if (mdnsStatus.isRunning) {
      await _repository.stopMdns();
    } else {
      InternetAddress? addr;
      if (_selectedInterface != null) {
        addr = InternetAddress.tryParse(_selectedInterface!.ip);
      }
      await _repository.startMdns(bindAddress: addr ?? InternetAddress.anyIPv4);
    }
    notifyListeners();
  }

  void clearMdnsServices() {
    _repository.clearMdnsServices();
    notifyListeners();
  }

  /// Promotes a discovered mDNS `.local` host entry into the local DNS Server table.
  bool importMdnsToDns(MdnsServiceEntry entry) {
    if (!entry.canPromoteToDns) return false;
    final domain = entry.hostname.trim();
    final ip = entry.ipAddress!.trim();
    addDnsRecord(DnsRecord(domain: domain, ip: ip));
    _repository.logServiceEvent(
      serviceType: ServiceType.mdns,
      action: 'IMPORT_DNS',
      summary: 'Promoted mDNS host $domain -> $ip to local DNS Server',
      severity: LogSeverity.success,
      details: 'Instance: ${entry.instanceName}\n'
          'Service Type: ${entry.serviceType}\n'
          'Hostname: $domain\n'
          'IPv4 Address: $ip',
    );
    return true;
  }

  // Wake-on-LAN (WOL) Operations
  Future<void> addWolDevice(WolDevice device) => _repository.addWolDevice(device);
  Future<void> updateWolDevice(WolDevice device) => _repository.updateWolDevice(device);
  Future<void> deleteWolDevice(String id) => _repository.deleteWolDevice(id);
  Future<bool> wakeDevice(WolDevice device) => _repository.wakeDevice(
        device,
        fallbackSubnetBroadcast: _selectedInterface?.broadcastAddress,
      );
  Future<String?> resolveMacFromIp(String ip) => _repository.resolveMacFromIp(ip);

  // DHCP Leases
  void clearDhcpLeases() {
    _repository.clearDhcpLeases();
    _persistSettings();
    notifyListeners();
  }

  // Log Inspection & Filtering
  void selectLog(ServiceLogRecord? log) {
    _selectedLog = log;
    notifyListeners();
  }

  void setLogFilter(String filter) {
    _logFilter = filter;
    _invalidateLogCache();
    notifyListeners();
  }

  void setSearchQuery(String query) {
    _searchQuery = query;
    _invalidateLogCache();
    notifyListeners();
  }

  void clearLogs() {
    if (_isDemoMode) {
      clearAllLogsAndDemoData();
      return;
    }
    _repository.clearLogs();
    _selectedLog = null;
    _invalidateLogCache();
    notifyListeners();
  }

  Future<String?> exportCsv() async {
    if (_repository.logs.isEmpty) return null;
    final csv = CsvExportService.formatCsv(_repository.logs);
    final filename = 'service_scout_logs_${DateTime.now().millisecondsSinceEpoch}.csv';
    return CsvExportService.exportToFile(csv, filename);
  }

  Future<String?> exportJson() async {
    if (_repository.logs.isEmpty) return null;
    final json = CsvExportService.formatJson(_repository.logs);
    final filename = 'service_scout_logs_${DateTime.now().millisecondsSinceEpoch}.json';
    return CsvExportService.exportToFile(json, filename);
  }

  // Static Reservations & Shared Devices
  void addStaticReservation(DhcpStaticReservation reservation) {
    _repository.addStaticReservation(reservation);
    _dhcpConfig = _repository.dhcpConfig;
    _persistSettings();
    notifyListeners();
  }

  void removeStaticReservation(String macAddress) {
    _repository.removeStaticReservation(macAddress);
    _dhcpConfig = _repository.dhcpConfig;
    _persistSettings();
    notifyListeners();
  }

  void updateSharedDeviceName(String mac, String newName) {
    SharedDeviceHelper.updateDeviceName(mac, newName);
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _logSub?.cancel();
    _dnsSub?.cancel();
    _ntpSub?.cancel();
    _dhcpSub?.cancel();
    _leaseSub?.cancel();
    _mdnsStatusSub?.cancel();
    _mdnsServicesSub?.cancel();
    _wolSub?.cancel();
    _sharedDbSub?.cancel();
    _repository.dispose();
    super.dispose();
  }
}
