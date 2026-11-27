import 'package:flutter_test/flutter_test.dart';
import 'package:arabic_visual_assistant/main.dart';

void main() {
  testWidgets('TestCloudAiScreen renders key controls', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const ShiraaApp());

    expect(find.text('اختبار الذكاء السحابي (Groq Vision)'), findsOneWidget);
    expect(find.text('التقاط صورة بالكاميرا'), findsOneWidget);
    expect(find.text('اختيار صورة من المعرض'), findsOneWidget);
    expect(find.text('تحليل الصورة'), findsOneWidget);
  });
}
