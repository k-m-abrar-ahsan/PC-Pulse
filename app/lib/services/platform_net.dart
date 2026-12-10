import 'dart:io';

import 'package:flutter/services.dart';

/// Android-only network helpers (MainActivity.kt): the Wi-Fi multicast lock, without
/// which many phones drop incoming broadcast replies, and the subnet broadcast addresses.
class PlatformNet {
  static const _channel = MethodChannel('pcpulse/net');

  static Future<void> acquireMulticastLock() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('acquireMulticastLock');
    } on PlatformException catch (_) {}
  }

  static Future<void> releaseMulticastLock() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('releaseMulticastLock');
    } on PlatformException catch (_) {}
  }

  /// Directed broadcast addresses of the active IPv4 networks (e.g. 192.168.1.255).
  static Future<List<InternetAddress>> broadcastAddresses() async {
    if (Platform.isAndroid) {
      try {
        final list = await _channel.invokeListMethod<String>('broadcastAddresses') ?? const [];
        return [for (final a in list) InternetAddress(a)];
      } on PlatformException catch (_) {}
    }
    // Dart doesn't expose netmasks, so assume the common /24 home network.
    final out = <InternetAddress>[];
    try {
      final interfaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
      for (final i in interfaces) {
        for (final a in i.addresses) {
          if (a.isLoopback || a.isLinkLocal) continue;
          final b = a.rawAddress;
          out.add(InternetAddress.fromRawAddress(Uint8List.fromList([b[0], b[1], b[2], 255])));
        }
      }
    } on SocketException catch (_) {}
    return out;
  }
}
