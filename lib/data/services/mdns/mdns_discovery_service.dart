import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import '../../../domain/models/mdns_service_entry.dart';
import '../../../domain/models/service_log_record.dart';
import '../../../domain/models/service_status.dart';
import 'mdns_packet_parser.dart';

class MdnsDiscoveryService {
  static final InternetAddress mdnsMulticastAddress = InternetAddress('224.0.0.251');
  static const int mdnsPort = 5353;

  RawDatagramSocket? _socket;
  NetworkInterface? _joinedInterface;
  ServiceStatus _status = const ServiceStatus(state: ServiceState.stopped, port: mdnsPort);

  final Map<String, MdnsServiceEntry> _entries = {};
  final Map<String, String> _hostIpCache = {};

  final _statusController = StreamController<ServiceStatus>.broadcast();
  final _servicesController = StreamController<List<MdnsServiceEntry>>.broadcast();
  final _logController = StreamController<ServiceLogRecord>.broadcast();

  int _logSequence = 0;

  ServiceStatus get status => _status;
  List<MdnsServiceEntry> get services {
    final list = _entries.values.toList();
    list.sort((a, b) => b.lastSeen.compareTo(a.lastSeen));
    return List.unmodifiable(list);
  }

  Stream<ServiceStatus> get statusStream => _statusController.stream;
  Stream<List<MdnsServiceEntry>> get servicesStream => _servicesController.stream;
  Stream<ServiceLogRecord> get logStream => _logController.stream;

  Future<void> start({InternetAddress? bindAddress}) async {
    if (_status.isRunning) {
      await stop();
    }

    try {
      _socket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        mdnsPort,
        reuseAddress: true,
        reusePort: !Platform.isWindows,
      );
      _socket!.multicastLoopback = true;

      _joinedInterface = await _findMatchingNetworkInterface(bindAddress);
      if (_joinedInterface != null) {
        _socket!.joinMulticast(mdnsMulticastAddress, _joinedInterface);
      } else {
        _socket!.joinMulticast(mdnsMulticastAddress);
      }

      _socket!.listen(
        (event) {
          if (event == RawSocketEvent.read) {
            final datagram = _socket?.receive();
            if (datagram != null) {
              ingestPacket(datagram.data, sourceIp: datagram.address.address);
            }
          }
        },
        onError: (Object err) {
          _emitLog(
            action: 'ERROR',
            summary: 'mDNS socket error: $err',
            severity: LogSeverity.error,
          );
        },
      );

      final ifaceLabel = _joinedInterface?.name ?? bindAddress?.address ?? 'default interface';
      _status = ServiceStatus(
        state: ServiceState.running,
        port: mdnsPort,
        startedAt: DateTime.now(),
      );
      _statusController.add(_status);

      _emitLog(
        action: 'START',
        summary: 'Passive mDNS listener joined 224.0.0.251:$mdnsPort on $ifaceLabel',
        severity: LogSeverity.success,
      );
    } catch (e) {
      _socket?.close();
      _socket = null;
      _joinedInterface = null;

      _status = ServiceStatus(
        state: ServiceState.error,
        port: mdnsPort,
        lastError: e.toString(),
      );
      _statusController.add(_status);

      _emitLog(
        action: 'ERROR',
        summary: 'Failed to start mDNS listener on 224.0.0.251:$mdnsPort: $e',
        severity: LogSeverity.error,
        details: 'Ensure multicast UDP port 5353 is permitted by your OS firewall and network adapter.',
      );
    }
  }

  Future<void> stop() async {
    final socket = _socket;
    _socket = null;
    final iface = _joinedInterface;
    _joinedInterface = null;

    if (socket != null) {
      try {
        if (iface != null) {
          socket.leaveMulticast(mdnsMulticastAddress, iface);
        } else {
          socket.leaveMulticast(mdnsMulticastAddress);
        }
      } catch (_) {
        // Ignore leaveMulticast errors on shutdown
      }
      socket.close();
    }

    if (_status.state != ServiceState.stopped) {
      _status = const ServiceStatus(state: ServiceState.stopped, port: mdnsPort);
      _statusController.add(_status);
      _emitLog(
        action: 'STOP',
        summary: 'Passive mDNS listener stopped and multicast socket released',
        severity: LogSeverity.info,
      );
    }
  }

  void clear() {
    _entries.clear();
    _hostIpCache.clear();
    if (!_servicesController.isClosed) {
      _servicesController.add(const []);
    }
  }

  void setServicesInMemory(List<MdnsServiceEntry> entries) {
    _entries.clear();
    _hostIpCache.clear();
    for (final entry in entries) {
      _entries[entry.id] = entry;
      if (entry.hostname.isNotEmpty && entry.ipAddress != null) {
        _hostIpCache[entry.hostname.toLowerCase()] = entry.ipAddress!;
      }
    }
    if (!_servicesController.isClosed) {
      _servicesController.add(services);
    }
  }

  /// Parses a raw mDNS UDP payload and updates the discovered service table.
  void ingestPacket(Uint8List data, {String? sourceIp, DateTime? timestamp}) {
    final packet = MdnsPacketParser.parse(data);
    if (packet == null || packet.records.isEmpty) return;

    final now = timestamp ?? DateTime.now();
    bool changed = false;

    // Pass 1: Collect A records first so SRV/PTR entries in the same packet get immediate IPs.
    final aRecords = <MdnsResourceRecord>[];
    final ptrRecords = <MdnsResourceRecord>[];
    final srvRecords = <MdnsResourceRecord>[];
    final txtRecords = <MdnsResourceRecord>[];

    for (final rec in packet.records) {
      switch (rec.type) {
        case MdnsRecordType.a:
          aRecords.add(rec);
          break;
        case MdnsRecordType.ptr:
          ptrRecords.add(rec);
          break;
        case MdnsRecordType.srv:
          srvRecords.add(rec);
          break;
        case MdnsRecordType.txt:
          txtRecords.add(rec);
          break;
      }
    }

    for (final rec in aRecords) {
      final host = rec.name.trim();
      final ip = rec.ipAddress;
      if (host.isEmpty || ip == null) continue;
      final normHost = host.toLowerCase();
      _hostIpCache[normHost] = ip;

      // Backfill IP into existing entries referencing this hostname
      bool matchedService = false;
      for (final key in _entries.keys.toList()) {
        final existing = _entries[key]!;
        if (existing.hostname.toLowerCase() == normHost) {
          matchedService = true;
          _entries[key] = existing.copyWith(
            ipAddress: ip,
            lastSeen: now,
            packetCount: existing.packetCount + 1,
            ttl: rec.ttl,
          );
          changed = true;
        }
      }

      // If no service entry references this host yet, record it as a `.local` host entry
      if (!matchedService && normHost.endsWith('.local')) {
        final hostKey = 'host:$normHost';
        final existing = _entries[hostKey];
        if (existing == null) {
          _entries[hostKey] = MdnsServiceEntry(
            id: hostKey,
            instanceName: host,
            serviceType: 'Host (.local)',
            hostname: host,
            ipAddress: ip,
            firstSeen: now,
            lastSeen: now,
            packetCount: 1,
            ttl: rec.ttl,
          );
          _emitDiscoveryLog(_entries[hostKey]!, sourceIp: sourceIp);
        } else {
          _entries[hostKey] = existing.copyWith(
            ipAddress: ip,
            lastSeen: now,
            packetCount: existing.packetCount + 1,
            ttl: rec.ttl,
          );
        }
        changed = true;
      }
    }

    // Pass 2: PTR records (service type -> service instance)
    for (final rec in ptrRecords) {
      final serviceType = rec.name.trim();
      final targetInstance = rec.ptrDomain?.trim() ?? '';
      if (targetInstance.isEmpty) continue;
      // Ignore meta-service browsing pointers (`_services._dns-sd._udp.local`)
      if (serviceType.toLowerCase() == '_services._dns-sd._udp.local') continue;

      final split = MdnsPacketParser.splitServiceInstance(
        targetInstance,
        knownServiceType: serviceType,
      );
      final key = targetInstance.toLowerCase();
      final existing = _entries[key];

      if (existing == null) {
        final entry = MdnsServiceEntry(
          id: key,
          instanceName: split.instanceName,
          serviceType: split.serviceType,
          hostname: '',
          ipAddress: sourceIp,
          firstSeen: now,
          lastSeen: now,
          packetCount: 1,
          ttl: rec.ttl,
        );
        _entries[key] = entry;
        _emitDiscoveryLog(entry, sourceIp: sourceIp);
      } else {
        _entries[key] = existing.copyWith(
          serviceType: split.serviceType,
          lastSeen: now,
          packetCount: existing.packetCount + 1,
          ttl: rec.ttl,
        );
      }
      changed = true;
    }

    // Pass 3: SRV records (instance -> hostname + port)
    for (final rec in srvRecords) {
      final instanceFqn = rec.name.trim();
      final targetHost = rec.srvTarget?.trim() ?? '';
      final port = rec.srvPort;
      if (instanceFqn.isEmpty) continue;

      final key = instanceFqn.toLowerCase();
      final split = MdnsPacketParser.splitServiceInstance(instanceFqn);
      final resolvedIp = targetHost.isNotEmpty
          ? (_hostIpCache[targetHost.toLowerCase()] ?? sourceIp)
          : sourceIp;

      // Remove redundant bare host-only placeholder once a concrete service references it
      if (targetHost.isNotEmpty) {
        _entries.remove('host:${targetHost.toLowerCase()}');
      }

      final existing = _entries[key];
      if (existing == null) {
        final entry = MdnsServiceEntry(
          id: key,
          instanceName: split.instanceName,
          serviceType: split.serviceType,
          hostname: targetHost,
          ipAddress: resolvedIp,
          port: port,
          firstSeen: now,
          lastSeen: now,
          packetCount: 1,
          ttl: rec.ttl,
        );
        _entries[key] = entry;
        _emitDiscoveryLog(entry, sourceIp: sourceIp);
      } else {
        _entries[key] = existing.copyWith(
          hostname: targetHost.isNotEmpty ? targetHost : existing.hostname,
          ipAddress: resolvedIp ?? existing.ipAddress,
          port: port ?? existing.port,
          lastSeen: now,
          packetCount: existing.packetCount + 1,
          ttl: rec.ttl,
        );
      }
      changed = true;
    }

    // Pass 4: TXT records (instance -> key/value metadata)
    for (final rec in txtRecords) {
      final instanceFqn = rec.name.trim();
      final txt = rec.txtValues;
      if (instanceFqn.isEmpty || txt == null || txt.isEmpty) continue;

      final key = instanceFqn.toLowerCase();
      final existing = _entries[key];
      if (existing != null) {
        final mergedTxt = Map<String, String>.from(existing.txtRecords)..addAll(txt);
        _entries[key] = existing.copyWith(
          txtRecords: Map.unmodifiable(mergedTxt),
          lastSeen: now,
          packetCount: existing.packetCount + 1,
        );
        changed = true;
      } else {
        final split = MdnsPacketParser.splitServiceInstance(instanceFqn);
        final entry = MdnsServiceEntry(
          id: key,
          instanceName: split.instanceName,
          serviceType: split.serviceType,
          hostname: '',
          ipAddress: sourceIp,
          txtRecords: Map.unmodifiable(txt),
          firstSeen: now,
          lastSeen: now,
          packetCount: 1,
          ttl: rec.ttl,
        );
        _entries[key] = entry;
        _emitDiscoveryLog(entry, sourceIp: sourceIp);
        changed = true;
      }
    }

    if (changed && !_servicesController.isClosed) {
      _servicesController.add(services);
    }
  }

  Future<NetworkInterface?> _findMatchingNetworkInterface(
    InternetAddress? bindAddress,
  ) async {
    if (bindAddress == null || bindAddress == InternetAddress.anyIPv4) {
      return null;
    }
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLinkLocal: false,
      );
      for (final iface in interfaces) {
        if (iface.addresses.any((a) => a.address == bindAddress.address)) {
          return iface;
        }
      }
    } catch (_) {
      // Fall back to default multicast interface
    }
    return null;
  }

  void _emitDiscoveryLog(MdnsServiceEntry entry, {String? sourceIp}) {
    final hostPart = entry.hostname.isNotEmpty ? ' (${entry.hostname})' : '';
    final portPart = entry.port != null ? ':${entry.port}' : '';
    _emitLog(
      action: 'DISCOVERED',
      summary: 'mDNS ${entry.serviceType} — ${entry.instanceName}$hostPart$portPart',
      clientAddress: entry.ipAddress ?? sourceIp,
      severity: LogSeverity.info,
      details: 'Instance: ${entry.instanceName}\n'
          'Service Type: ${entry.serviceType}\n'
          'Hostname: ${entry.hostname.isEmpty ? "-" : entry.hostname}\n'
          'IPv4 Address: ${entry.ipAddress ?? "-"}\n'
          'Port: ${entry.port?.toString() ?? "-"}\n'
          'TXT Metadata: ${entry.formattedTxt.isEmpty ? "None" : entry.formattedTxt}',
    );
  }

  void _emitLog({
    required String action,
    required String summary,
    LogSeverity severity = LogSeverity.info,
    String? clientAddress,
    String? details,
  }) {
    if (_logController.isClosed) return;
    _logController.add(
      ServiceLogRecord(
        id: '${DateTime.now().millisecondsSinceEpoch}_mdns_${++_logSequence}',
        timestamp: DateTime.now(),
        serviceType: ServiceType.mdns,
        severity: severity,
        action: action,
        summary: summary,
        clientAddress: clientAddress,
        details: details,
      ),
    );
  }

  void dispose() {
    stop();
    _statusController.close();
    _servicesController.close();
    _logController.close();
  }
}
