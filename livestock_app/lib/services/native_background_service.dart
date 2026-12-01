import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Bridge between Flutter and the Android native WorkManager implementation.
class NativeBackgroundService {
  static const MethodChannel _channel = MethodChannel('livestock/native');

  static Future<void> schedulePeriodicSync(String baseUrl) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    await _channel.invokeMethod<bool>(
      'schedulePeriodicSync',
      {'baseUrl': baseUrl},
    );
  }

  static Future<void> cancelPeriodicSync() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    await _channel.invokeMethod<bool>('cancelPeriodicSync');
  }

  static Future<void> showTestNotification() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    await _channel.invokeMethod<bool>('showTestNotification');
  }
}
