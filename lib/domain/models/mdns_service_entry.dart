class MdnsServiceEntry {
  final String id;
  final String instanceName;
  final String serviceType;
  final String hostname;
  final String? ipAddress;
  final int? port;
  final Map<String, String> txtRecords;
  final DateTime firstSeen;
  final DateTime lastSeen;
  final int packetCount;
  final int? ttl;

  const MdnsServiceEntry({
    required this.id,
    required this.instanceName,
    required this.serviceType,
    required this.hostname,
    this.ipAddress,
    this.port,
    this.txtRecords = const {},
    required this.firstSeen,
    required this.lastSeen,
    this.packetCount = 1,
    this.ttl,
  });

  /// Whether this entry has both a valid `.local`/host domain and an IPv4 address
  /// so it can be promoted directly into the local DNS Server table.
  bool get canPromoteToDns =>
      hostname.trim().isNotEmpty &&
      ipAddress != null &&
      ipAddress!.trim().isNotEmpty;

  /// Human-readable summary of TXT key/value metadata.
  String get formattedTxt {
    if (txtRecords.isEmpty) return '';
    return txtRecords.entries
        .map((e) => e.value.isEmpty ? e.key : '${e.key}=${e.value}')
        .join(', ');
  }

  MdnsServiceEntry copyWith({
    String? id,
    String? instanceName,
    String? serviceType,
    String? hostname,
    String? ipAddress,
    int? port,
    Map<String, String>? txtRecords,
    DateTime? firstSeen,
    DateTime? lastSeen,
    int? packetCount,
    int? ttl,
  }) {
    return MdnsServiceEntry(
      id: id ?? this.id,
      instanceName: instanceName ?? this.instanceName,
      serviceType: serviceType ?? this.serviceType,
      hostname: hostname ?? this.hostname,
      ipAddress: ipAddress ?? this.ipAddress,
      port: port ?? this.port,
      txtRecords: txtRecords ?? this.txtRecords,
      firstSeen: firstSeen ?? this.firstSeen,
      lastSeen: lastSeen ?? this.lastSeen,
      packetCount: packetCount ?? this.packetCount,
      ttl: ttl ?? this.ttl,
    );
  }
}
