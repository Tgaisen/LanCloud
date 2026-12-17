import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lancloud/ui/android_window_insets.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('lancloud/system');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  var consumedTopPx = 0;
  var queryCount = 0;

  setUp(() {
    consumedTopPx = 0;
    queryCount = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'consumedWindowTopInsetPx') return null;
      queryCount += 1;
      return consumedTopPx;
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  Widget harness(List<MediaQueryData> seen) => MediaQuery(
    data: const MediaQueryData(
      size: Size(800, 600),
      devicePixelRatio: 2,
      padding: EdgeInsets.fromLTRB(3, 48, 4, 8),
      viewPadding: EdgeInsets.fromLTRB(3, 48, 4, 8),
    ),
    child: AndroidWindowInsetNormalizer(
      child: Builder(
        builder: (context) {
          seen.add(MediaQuery.of(context));
          return const SizedBox.shrink();
        },
      ),
    ),
  );

  testWidgets('Android 桌面窗口会扣除内容视图已消费的标题栏高度', (tester) async {
    consumedTopPx = 96;
    final seen = <MediaQueryData>[];

    await tester.pumpWidget(harness(seen));
    await tester.pump();

    expect(seen.last.padding, const EdgeInsets.fromLTRB(3, 0, 4, 8));
    expect(seen.last.viewPadding, const EdgeInsets.fromLTRB(3, 0, 4, 8));

    consumedTopPx = 32;
    tester.binding.handleMetricsChanged();
    await tester.pump();
    await tester.pump();
    expect(seen.last.padding.top, 32);
    expect(seen.last.viewPadding.top, 32);

    consumedTopPx = 999;
    tester.binding.handleMetricsChanged();
    await tester.pump();
    await tester.pump();
    expect(seen.last.padding.top, 0);
    expect(seen.last.viewPadding.top, 0);

    consumedTopPx = 0;
    tester.binding.handleMetricsChanged();
    await tester.pump();
    await tester.pump();
    expect(seen.last.padding.top, 48);
    expect(seen.last.viewPadding.top, 48);
  });

  testWidgets('非 Android 平台不查询也不改系统安全区', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    consumedTopPx = 96;
    final seen = <MediaQueryData>[];

    await tester.pumpWidget(harness(seen));
    await tester.pump();

    expect(queryCount, 0);
    expect(seen.last.padding.top, 48);
    expect(seen.last.viewPadding.top, 48);
    debugDefaultTargetPlatformOverride = null;
  });
}
