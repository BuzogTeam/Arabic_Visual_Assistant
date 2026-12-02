import 'dart:typed_data';

import '../../services/cloud_assistant_service.dart' as real;

/// نوع الطلب المرسل للمساعد السحابي (محول توافقي نحو الخدمة الفعلية).
enum CloudTask { describeScene, readText, askQuestion }

/// إجابة المساعد السحابي.
class CloudAnswer {
  const CloudAnswer({
    required this.text,
    required this.ok,
    this.isDemo = false,
  });

  final String text;
  final bool ok;
  final bool isDemo;
}

/// محوّل يوجّه أي استدعاء قديم مباشرةً إلى الخدمة الفعلية في `lib/services/cloud_assistant_service.dart`.
class CloudAssistantService {
  CloudAssistantService._();
  static final CloudAssistantService instance = CloudAssistantService._();

  final real.CloudAssistantService _delegate =
      real.CloudAssistantService.instance;

  bool get isConfigured => _delegate.isConfigured;

  Future<CloudAnswer> ask({
    required CloudTask task,
    Uint8List? imageBytes,
    String? question,
  }) async {
    if (imageBytes == null || imageBytes.isEmpty) {
      return const CloudAnswer(
        text: 'لم يتم التقاط صورة للتحليل. وجّه الكاميرا وحاول مرة أخرى.',
        ok: false,
      );
    }

    final String response;
    switch (task) {
      case CloudTask.describeScene:
        response = await _delegate.describeScene(imageBytes);
        break;
      case CloudTask.readText:
        response = await _delegate.readText(imageBytes);
        break;
      case CloudTask.askQuestion:
        response = await _delegate.describeScene(
          imageBytes,
          userQuestion: question,
        );
        break;
    }

    final bool ok = !real.CloudAssistantService.isErrorMessage(response);
    return CloudAnswer(text: response, ok: ok);
  }
}
