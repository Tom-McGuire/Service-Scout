import 'dart:convert';
import 'dart:typed_data';

/// Supported DNS-SD / mDNS resource record types.
class MdnsRecordType {
  static const int a = 1;
  static const int ptr = 12;
  static const int txt = 16;
  static const int aaaa = 28;
  static const int srv = 33;
}

class MdnsResourceRecord {
  final String name;
  final int type;
  final int recordClass;
  final int ttl;
  final String? ipAddress;
  final String? ptrDomain;
  final int? srvPriority;
  final int? srvWeight;
  final int? srvPort;
  final String? srvTarget;
  final Map<String, String>? txtValues;

  const MdnsResourceRecord({
    required this.name,
    required this.type,
    required this.recordClass,
    required this.ttl,
    this.ipAddress,
    this.ptrDomain,
    this.srvPriority,
    this.srvWeight,
    this.srvPort,
    this.srvTarget,
    this.txtValues,
  });
}

class MdnsPacket {
  final int transactionId;
  final int flags;
  final List<MdnsResourceRecord> records;

  const MdnsPacket({
    required this.transactionId,
    required this.flags,
    required this.records,
  });

  bool get isResponse => (flags & 0x8000) != 0;
}

class _NameReadResult {
  final String name;
  final int nextOffset;

  const _NameReadResult(this.name, this.nextOffset);
}

/// Decodes RFC 6762 / RFC 1035 mDNS / DNS-SD packets with full DNS label
/// compression pointer support (`0xC0..`) and bounds/loop guards.
class MdnsPacketParser {
  static const int _maxPointerJumps = 32;
  static const int _maxTotalRecords = 256;

  static MdnsPacket? parse(Uint8List data) {
    if (data.length < 12) return null;

    final byteData = ByteData.sublistView(data);
    final transactionId = byteData.getUint16(0);
    final flags = byteData.getUint16(2);
    final qdCount = byteData.getUint16(4);
    final anCount = byteData.getUint16(6);
    final nsCount = byteData.getUint16(8);
    final arCount = byteData.getUint16(10);

    int offset = 12;

    // Skip Question section
    for (int i = 0; i < qdCount; i++) {
      final qName = _readDomainName(data, offset);
      if (qName == null) return null;
      offset = qName.nextOffset;
      if (offset + 4 > data.length) return null;
      offset += 4; // QTYPE (2) + QCLASS (2)
    }

    final totalRecords = anCount + nsCount + arCount;
    if (totalRecords > _maxTotalRecords) return null;

    final records = <MdnsResourceRecord>[];
    for (int i = 0; i < totalRecords; i++) {
      if (offset >= data.length) break;
      final nameRes = _readDomainName(data, offset);
      if (nameRes == null) break;
      offset = nameRes.nextOffset;

      if (offset + 10 > data.length) break;
      final type = byteData.getUint16(offset);
      final recordClass = byteData.getUint16(offset + 2) & 0x7FFF; // mask cache-flush bit
      final ttl = byteData.getUint32(offset + 4);
      final rdLength = byteData.getUint16(offset + 8);
      offset += 10;

      if (offset + rdLength > data.length) break;
      final rdataStart = offset;
      final rdataEnd = offset + rdLength;

      switch (type) {
        case MdnsRecordType.a:
          if (rdLength == 4) {
            final ip =
                '${data[rdataStart]}.${data[rdataStart + 1]}.${data[rdataStart + 2]}.${data[rdataStart + 3]}';
            records.add(MdnsResourceRecord(
              name: nameRes.name,
              type: type,
              recordClass: recordClass,
              ttl: ttl,
              ipAddress: ip,
            ));
          }
          break;

        case MdnsRecordType.ptr:
          final ptrRes = _readDomainName(data, rdataStart);
          if (ptrRes != null && ptrRes.name.isNotEmpty) {
            records.add(MdnsResourceRecord(
              name: nameRes.name,
              type: type,
              recordClass: recordClass,
              ttl: ttl,
              ptrDomain: ptrRes.name,
            ));
          }
          break;

        case MdnsRecordType.srv:
          if (rdLength >= 6) {
            final priority = byteData.getUint16(rdataStart);
            final weight = byteData.getUint16(rdataStart + 2);
            final port = byteData.getUint16(rdataStart + 4);
            final targetRes = _readDomainName(data, rdataStart + 6);
            if (targetRes != null && targetRes.name.isNotEmpty) {
              records.add(MdnsResourceRecord(
                name: nameRes.name,
                type: type,
                recordClass: recordClass,
                ttl: ttl,
                srvPriority: priority,
                srvWeight: weight,
                srvPort: port,
                srvTarget: targetRes.name,
              ));
            }
          }
          break;

        case MdnsRecordType.txt:
          final txtMap = _parseTxtRdata(data, rdataStart, rdataEnd);
          records.add(MdnsResourceRecord(
            name: nameRes.name,
            type: type,
            recordClass: recordClass,
            ttl: ttl,
            txtValues: txtMap,
          ));
          break;

        default:
          // Ignore other record types (AAAA, NSEC, OPT, etc.)
          break;
      }

      offset = rdataEnd;
    }

    return MdnsPacket(
      transactionId: transactionId,
      flags: flags,
      records: records,
    );
  }

  static _NameReadResult? _readDomainName(Uint8List data, int startOffset) {
    final labels = <String>[];
    int offset = startOffset;
    int? returnOffset;
    int jumps = 0;

    while (offset < data.length) {
      final len = data[offset];
      if (len == 0) {
        offset++;
        break;
      }

      // Compression pointer: top two bits are 11 (0xC0)
      if ((len & 0xC0) == 0xC0) {
        if (offset + 1 >= data.length) return null;
        final pointer = ((len & 0x3F) << 8) | data[offset + 1];
        if (pointer >= data.length) return null;
        returnOffset ??= offset + 2;
        offset = pointer;
        jumps++;
        if (jumps > _maxPointerJumps) return null;
        continue;
      }

      // Reserved / invalid label prefix
      if ((len & 0xC0) != 0) return null;

      offset++;
      if (offset + len > data.length) return null;
      final labelBytes = data.sublist(offset, offset + len);
      labels.add(utf8.decode(labelBytes, allowMalformed: true));
      offset += len;
    }

    final nextOffset = returnOffset ?? offset;
    return _NameReadResult(labels.join('.'), nextOffset);
  }

  static Map<String, String> _parseTxtRdata(
    Uint8List data,
    int start,
    int end,
  ) {
    final result = <String, String>{};
    int offset = start;
    while (offset < end) {
      final len = data[offset];
      offset++;
      if (len == 0) continue;
      if (offset + len > end) break;
      final raw = utf8.decode(
        data.sublist(offset, offset + len),
        allowMalformed: true,
      );
      offset += len;
      final eqIndex = raw.indexOf('=');
      if (eqIndex > 0) {
        final key = raw.substring(0, eqIndex).trim();
        final value = raw.substring(eqIndex + 1).trim();
        if (key.isNotEmpty) {
          result[key] = value;
        }
      } else if (raw.trim().isNotEmpty) {
        result[raw.trim()] = '';
      }
    }
    return result;
  }

  /// Splits a DNS-SD instance FQN like `Lighting Console._sacn._udp.local`
  /// into `(instanceName, serviceType)`.
  static ({String instanceName, String serviceType}) splitServiceInstance(
    String fullInstanceName, {
    String? knownServiceType,
  }) {
    final trimmed = fullInstanceName.trim();
    if (knownServiceType != null && knownServiceType.isNotEmpty) {
      final suffix = '.$knownServiceType';
      if (trimmed.toLowerCase().endsWith(suffix.toLowerCase()) &&
          trimmed.length > suffix.length) {
        return (
          instanceName: trimmed.substring(0, trimmed.length - suffix.length),
          serviceType: knownServiceType,
        );
      }
    }

    // Heuristic: locate first label starting with '_' (e.g. _http._tcp.local)
    final parts = trimmed.split('.');
    final serviceIdx = parts.indexWhere((p) => p.startsWith('_'));
    if (serviceIdx > 0) {
      return (
        instanceName: parts.sublist(0, serviceIdx).join('.'),
        serviceType: parts.sublist(serviceIdx).join('.'),
      );
    }

    return (
      instanceName: trimmed,
      serviceType: knownServiceType ?? 'Host (.local)',
    );
  }
}
