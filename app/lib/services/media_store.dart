import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../state/app_settings.dart';

const List<String> kMediaExtensions = ['gif', 'png', 'jpg', 'jpeg', 'webp'];

/// Copies picked images into app storage so they survive restarts and the picker's
/// temporary files being cleaned up.
class MediaStore {
  Future<Directory> _dir() async {
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}${Platform.pathSeparator}media');
    if (!dir.existsSync()) await dir.create(recursive: true);
    return dir;
  }

  /// Opens the system picker; returns the new items (empty if cancelled).
  Future<List<MediaItem>> pickAndImport() async {
    final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: kMediaExtensions);
    final dir = await _dir();
    final items = <MediaItem>[];
    for (final f in files) {
      final ext = (f.extension ?? 'img').toLowerCase();
      if (!kMediaExtensions.contains(ext)) continue;
      final id = '${DateTime.now().microsecondsSinceEpoch}';
      final target = File('${dir.path}${Platform.pathSeparator}$id.$ext');
      final sink = target.openWrite();
      try {
        await sink.addStream(f.readAsByteStream());
      } finally {
        await sink.close();
      }
      items.add(MediaItem(id: id, source: target.path));
    }
    return items;
  }

  static MediaItem? fromUrl(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || !(uri.isScheme('http') || uri.isScheme('https')) || uri.host.isEmpty) {
      return null;
    }
    return MediaItem(id: 'url-${DateTime.now().microsecondsSinceEpoch}', source: uri.toString(), isUrl: true);
  }

  /// Deletes the stored copy of a removed item.
  Future<void> delete(MediaItem item) async {
    if (item.isUrl) return;
    try {
      final f = File(item.source);
      if (f.existsSync()) await f.delete();
    } on FileSystemException catch (_) {}
  }
}
