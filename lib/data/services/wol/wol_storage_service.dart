import 'dart:convert';
import 'dart:io';
import 'package:network_suite_shared/network_suite_shared_core.dart';
import '../../../domain/models/wol_device.dart';

class WolStorageService {
  final String? customFilePath;
  final bool inMemory;
  List<WolDevice> _memoryDevices = [];

  WolStorageService({this.customFilePath, this.inMemory = false});

  Future<File> getStorageFile() async {
    if (customFilePath != null) {
      final file = File(customFilePath!);
      if (!await file.parent.exists()) {
        await file.parent.create(recursive: true);
      }
      return file;
    }

    final path = _getDefaultStoragePath();
    final file = File(path);
    if (!await file.parent.exists()) {
      await file.parent.create(recursive: true);
    }
    return file;
  }

  static String resolveConfigDirectory() {
    return SuitePaths.appDataDir('service-scout');
  }

  String _getDefaultStoragePath() {
    final dir = resolveConfigDirectory();
    if (dir == '.') return 'wol_devices.json';
    final sep = Platform.isWindows ? '\\' : '/';
    return '$dir${sep}wol_devices.json';
  }

  Future<List<WolDevice>> loadDevices() async {
    if (inMemory) {
      return List.from(_memoryDevices);
    }
    try {
      final file = await getStorageFile();
      if (!await file.exists()) {
        return [];
      }

      final content = await file.readAsString();
      if (content.trim().isEmpty) {
        return [];
      }

      final decoded = jsonDecode(content);
      if (decoded is List) {
        return decoded
            .whereType<Map<String, dynamic>>()
            .map(WolDevice.fromJson)
            .toList();
      }
    } catch (_) {
      // Back up corrupt file before returning empty list so data is not silently overwritten
      try {
        final file = await getStorageFile();
        if (await file.exists()) {
          await file.copy('${file.path}.corrupt.bak');
        }
      } catch (_) {}
    }
    return [];
  }

  Future<void> saveDevices(List<WolDevice> devices) async {
    if (inMemory) {
      _memoryDevices = List.from(devices);
      return;
    }
    try {
      final file = await getStorageFile();
      final jsonList = devices.map((d) => d.toJson()).toList();
      const encoder = JsonEncoder.withIndent('  ');
      final content = encoder.convert(jsonList);
      final tmpFile = File('${file.path}.tmp');
      await tmpFile.writeAsString(content, flush: true);
      await tmpFile.rename(file.path);
    } catch (_) {
      // Storage failure handled silently or logged
    }
  }
}
