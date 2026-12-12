import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/core/incoming_links.dart';

const MethodChannel _channel = MethodChannel('lancloud/links');
const StandardMethodCodec _codec = StandardMethodCodec();

List<MethodCall> mockNativeLinks({String? initialLink}) {
  final calls = <MethodCall>[];
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(_channel, (call) async {
        calls.add(call);
        if (call.method == 'getInitialLink') return initialLink;
        return null;
      });
  addTearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null),
  );
  return calls;
}

Future<void> emitNativeLink(String method, Object? arguments) {
  return TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(
        _channel.name,
        _codec.encodeMethodCall(MethodCall(method, arguments)),
        (_) {},
      );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    IncomingLinks.instance
      ..pending = null
      ..onLink = null
      ..dispose();
  });

  test('init 从原生读取冷启动链接', () async {
    final calls = mockNativeLinks(
      initialLink: 'https://wwa.lanzoua.com/iabc123',
    );

    await IncomingLinks.instance.init();

    expect(IncomingLinks.instance.pending, 'https://wwa.lanzoua.com/iabc123');
    expect(calls.map((call) => call.method), ['getInitialLink']);
  });

  test('attach 通知原生 ready，并接收运行中链接', () async {
    final calls = mockNativeLinks();
    String? received;
    final links = IncomingLinks.instance;
    links.onLink = (url) => received = url;

    links.attach();
    await pumpEventQueue();
    await emitNativeLink('link', 'https://www.lanzoub.com/ixyz789');

    expect(calls.map((call) => call.method), contains('ready'));
    expect(received, 'https://www.lanzoub.com/ixyz789');
  });

  test('dispose 取消 Dart 接收并通知原生 detach', () async {
    final calls = mockNativeLinks();
    String? received;
    final links = IncomingLinks.instance;
    links.onLink = (url) => received = url;
    links.attach();
    await pumpEventQueue();

    links.dispose();
    await pumpEventQueue();
    await emitNativeLink('link', 'https://www.lanzoub.com/ignored');

    expect(calls.map((call) => call.method), contains('detach'));
    expect(received, isNull);
  });
}
