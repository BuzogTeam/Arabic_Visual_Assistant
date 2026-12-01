import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:arabic_visual_assistant/main.dart';
import 'package:arabic_visual_assistant/features/cloud_ai/presentation/cloud_ask_screen.dart';

void main() {
  testWidgets('ShiraaApp HomeScreen renders primary accessible actions', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const ShiraaApp());
    await tester.pump();

    expect(find.text('شراع'), findsOneWidget);
    expect(find.text('استكشاف المحيط'), findsOneWidget);
    expect(find.text('اسأل المساعد الذكي'), findsOneWidget);
    expect(find.text('اطلب مساعدة العائلة'), findsOneWidget);
  });

  testWidgets('CloudAskScreen renders wired cloud vision controls', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: CloudAskScreen()));
    await tester.pump();

    expect(find.text('اسأل بصوتك'), findsOneWidget);
    expect(find.text('صِف المشهد'), findsOneWidget);
    expect(find.text('اقرأ النص'), findsOneWidget);
    expect(find.text('قراءة دواء'), findsOneWidget);
    expect(find.text('قراءة فاتورة'), findsOneWidget);
  });
}
