import 'dart:convert';

import 'package:flutter/services.dart';

import 'cloud_sync_controller.dart';
import 'cloud_training.dart';

class AndroidCloudVault implements CloudVault {
  static const _channel = MethodChannel('coahos/cloud_vault');

  @override
  Future<CloudJson?> read() async {
    final value = await _channel.invokeMethod<String>('read');
    return value == null ? null : jsonDecode(value) as CloudJson;
  }

  @override
  Future<void> write(CloudJson value) =>
      _channel.invokeMethod<void>('write', {'value': jsonEncode(value)});

  @override
  Future<void> clear() => _channel.invokeMethod<void>('clear');
}
