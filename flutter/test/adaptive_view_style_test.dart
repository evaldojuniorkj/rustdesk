import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/utils/scale.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';

class _Binding extends Fake implements RustdeskImpl {
  _Binding(this.style);

  String style;
  String userDefault = kRemoteViewStyleAdaptive;
  final options = <String, String>{};

  @override
  String mainGetUserDefaultOption({required String key, dynamic hint}) =>
      userDefault;

  @override
  Future<String?> sessionGetViewStyle(
          {required UuidValue sessionId, dynamic hint}) async =>
      style;

  @override
  Future<void> sessionSetViewStyle(
          {required UuidValue sessionId,
          required String value,
          dynamic hint}) async =>
      style = value;

  @override
  Future<String?> sessionGetFlutterOption(
          {required UuidValue sessionId,
          required String k,
          dynamic hint}) async =>
      options[k] ?? '';

  @override
  Future<void> sessionSetFlutterOption(
          {required UuidValue sessionId,
          required String k,
          required String v,
          dynamic hint}) async =>
      options[k] = v;
}

void main() {
  final sessionId = UuidValue('00000000-0000-4000-8000-000000000001');

  _Binding use(String style) {
    final binding = _Binding(style);
    platformFFI.setBindingForTesting(binding);
    return binding;
  }

  test('an old computer opens fitted once, and a later choice stays', () async {
    final binding = use(kRemoteViewStyleOriginal);
    await adoptAdaptiveViewStyleOnce(sessionId);
    expect(binding.style, kRemoteViewStyleAdaptive);

    binding.style = kRemoteViewStyleOriginal;
    await adoptAdaptiveViewStyleOnce(sessionId);
    expect(binding.style, kRemoteViewStyleOriginal);
  });

  test('a custom scale and an "original" default are kept', () async {
    final custom = use(kRemoteViewStyleCustom);
    await adoptAdaptiveViewStyleOnce(sessionId);
    expect(custom.style, kRemoteViewStyleCustom);

    final original = use(kRemoteViewStyleOriginal)
      ..userDefault = kRemoteViewStyleOriginal;
    await adoptAdaptiveViewStyleOnce(sessionId);
    expect(original.style, kRemoteViewStyleOriginal);
  });
}
