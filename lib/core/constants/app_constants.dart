/// ثوابت التطبيق: عتبات الكشف، أبعاد النموذج، قيم HCI، ومفاتيح الإعداد.
///
/// ⚠️ ممنوع وضع أي مفتاح API حقيقي أو بيانات شخصية في هذا الملف (شروط شراع 2026).
/// القيم الحساسة تُمرَّر وقت التشغيل فقط عبر `--dart-define`، مثال:
///
///   flutter run \
///     --dart-define=CLOUD_API_URL=https://example.invalid/v1/describe \
///     --dart-define=CLOUD_API_KEY=ضع_المفتاح_هنا_محلياً_ولا_ترفعه_إلى_GitHub
class AppConstants {
  AppConstants._();

  // ---------------------------------------------------------------------------
  // هوية التطبيق (بصيرة)
  // ---------------------------------------------------------------------------
  static const String appName = 'بصيرة';
  static const String appTagline = 'مساعدك البصري الذكي';
  static const String brandLogoAsset = 'assets/icons/basira_icon.png';
  static const String brandLogoMonoAsset = 'assets/icons/basira_icon_mono.png';

  // ---------------------------------------------------------------------------
  // HCI: الأحجام والمسافات (قانون فيتس)
  // ---------------------------------------------------------------------------
  static const double minButtonHeight = 72; // لا يقل عن 72px
  static const double spacing = 16; // مسافة فاصلة لا تقل عن 16px
  static const double screenPadding = 16;
  static const double radius = 20;

  static const double fontTitleLarge = 28; // عناوين 24–28sp عريضة
  static const double fontTitle = 24;
  static const double fontBodyLarge = 20; // نص أساسي 18–20sp
  static const double fontBody = 18;

  // ---------------------------------------------------------------------------
  // النموذج المحلي (YOLO11n – LiteRT / TFLite)
  // ملاحظة مهمة: ملف assets/models/model.tflite الحالي مدرّب على فئات COCO-80 فقط
  // (80 فئة قياسية مطابقة لـ assets/models/labels.txt)، ولا يدعم بعد فئات عوائق
  // المشي المخصصة مثل الدرج (stairs) أو الباب (door) أو الحفرة (pothole) أو الرصيف (curb).
  // ---------------------------------------------------------------------------
  static const String modelAssetPath = 'assets/models/model.tflite';

  static const String labelsAssetPath = 'assets/models/labels.txt';

  static const int inputSize = 640; // الدخل [1, 3, 640, 640] NCHW / RGB / 0..1
  static const int letterboxPadValue = 114; // حشوة رمادية
  static const int outputChannels = 84; // 4 صندوق + 80 فئة
  static const int outputAnchors = 8400; // الخرج [1, 84, 8400] لنموذج 640×640

  static const double confidenceThreshold = 0.60;
  static const double nmsIouThreshold = 0.50;
  static const int maxDetections = 10;

  // ---------------------------------------------------------------------------
  // منطق النطق الذكي
  // ---------------------------------------------------------------------------
  static const int maxObjectsToSpeak = 3; // أكبر 3 أجسام فقط
  static const int stableFramesRequired = 2; // ثبات في إطارين متتاليين
  static const int repeatCooldownMs = 3500; // لا تكرار لنفس العنصر قبل 3.5 ثانية
  static const int frameIntervalMs = 333; // ≈ 3 إطارات/ثانية لتوفير البطارية

  /// حدود الاتجاه (نسبة مركز الجسم من عرض الصورة).
  static const double leftBoundary = 0.33;
  static const double rightBoundary = 0.66;

  /// إذا تجاوزت مساحة الجسم هذه النسبة من الإطار نعتبره "قريباً جداً".
  static const double veryCloseAreaRatio = 0.30;

  // ---------------------------------------------------------------------------
  // النطق
  // ---------------------------------------------------------------------------
  static const String ttsArabicLocale = 'ar-SA';
  static const String ttsArabicFallbackLocale = 'ar';
  static const String ttsEnglishLocale = 'en-US';
  static const double defaultSpeechRate = 0.5;
  static const double minSpeechRate = 0.3;
  static const double maxSpeechRate = 0.9;

  // ---------------------------------------------------------------------------
  // المساعد السحابي (CloudAssistantService)
  // ---------------------------------------------------------------------------
  /// TODO (عضو الذكاء الاصطناعي السحابي): رابط الـ API (Gemini Flash / Groq / خادمكم الوسيط).
  /// يُمرَّر هكذا:  --dart-define=CLOUD_API_URL=...
  static const String cloudApiUrl =
      String.fromEnvironment('CLOUD_API_URL', defaultValue: '');

  /// TODO: مفتاح الـ API. يُمرَّر هكذا:  --dart-define=CLOUD_API_KEY=...
  /// لا تكتب المفتاح هنا أبداً ولا ترفعه إلى GitHub.
  static const String cloudApiKey =
      String.fromEnvironment('CLOUD_API_KEY', defaultValue: '');

  /// TODO: اسم النموذج السحابي إن احتاجه المزود (مثال: gemini-2.0-flash).
  static const String cloudModelName =
      String.fromEnvironment('CLOUD_MODEL', defaultValue: '');

  static const int cloudTimeoutSeconds = 15;

  // ---------------------------------------------------------------------------
  // شبكة العون العائلي (FamilyHelpService)
  // ---------------------------------------------------------------------------
  /// TODO (عضو الباك إند): رابط مشروع Supabase أو Firebase (REST/Functions).
  static const String familyBackendUrl =
      String.fromEnvironment('FAMILY_BACKEND_URL', defaultValue: '');

  /// TODO: مفتاح الـ anon العام لـ Supabase (أو إعدادات Firebase) عبر --dart-define.
  static const String familyBackendKey =
      String.fromEnvironment('FAMILY_BACKEND_KEY', defaultValue: '');

  // ---------------------------------------------------------------------------
  // رسائل TODO للمفاتيح والملفات (تُعرض في شاشة الإعدادات)
  // ---------------------------------------------------------------------------
  static const String todoModelMissing =
      'ملف النموذج غير موجود. ضع model.tflite داخل assets/models/ ثم فعّل assets في pubspec.yaml.';
  static const String todoLabelsMissing =
      'ملف الفئات غير موجود. ضع labels.txt داخل assets/models/ (اسم فئة في كل سطر).';
  static const String todoRunnerMissing =
      'الاستدلال الحقيقي غير مفعّل. فعّل TfliteEdgeRunner في edge_vision_service.dart (راجع README).';
  static const String todoCloudMissing =
      'مفتاح/رابط المساعد السحابي غير مضبوط. مرّر CLOUD_API_URL و CLOUD_API_KEY عبر --dart-define.';
  static const String todoFamilyBackendMissing =
      'خادم العائلة (Firebase/Supabase) غير مربوط. التطبيق يعمل حالياً محلياً عبر الرسائل والاتصال.';

  // ---------------------------------------------------------------------------
  // أسماء الفئات الافتراضية (COCO – 80 فئة) تُستخدم إذا غاب labels.txt
  // ---------------------------------------------------------------------------
  static const List<String> cocoLabels = <String>[
    'person', 'bicycle', 'car', 'motorcycle', 'airplane', 'bus', 'train',
    'truck', 'boat', 'traffic light', 'fire hydrant', 'stop sign',
    'parking meter', 'bench', 'bird', 'cat', 'dog', 'horse', 'sheep', 'cow',
    'elephant', 'bear', 'zebra', 'giraffe', 'backpack', 'umbrella', 'handbag',
    'tie', 'suitcase', 'frisbee', 'skis', 'snowboard', 'sports ball', 'kite',
    'baseball bat', 'baseball glove', 'skateboard', 'surfboard',
    'tennis racket', 'bottle', 'wine glass', 'cup', 'fork', 'knife', 'spoon',
    'bowl', 'banana', 'apple', 'sandwich', 'orange', 'broccoli', 'carrot',
    'hot dog', 'pizza', 'donut', 'cake', 'chair', 'couch', 'potted plant',
    'bed', 'dining table', 'toilet', 'tv', 'laptop', 'mouse', 'remote',
    'keyboard', 'cell phone', 'microwave', 'oven', 'toaster', 'sink',
    'refrigerator', 'book', 'clock', 'vase', 'scissors', 'teddy bear',
    'hair drier', 'toothbrush',
  ];

  /// ترجمة عربية للنطق. أي فئة غير موجودة هنا تُنطق باسمها كما في labels.txt.
  /// TODO (عضو الذكاء الاصطناعي): أضف هنا فئاتكم المخصصة (درج، حفرة، فئات العملات المحلية...).
  static const Map<String, String> arabicLabels = <String, String>{
    'person': 'شخص',
    'bicycle': 'دراجة',
    'car': 'سيارة',
    'motorcycle': 'دراجة نارية',
    'airplane': 'طائرة',
    'bus': 'حافلة',
    'train': 'قطار',
    'truck': 'شاحنة',
    'boat': 'قارب',
    'traffic light': 'إشارة مرور',
    'fire hydrant': 'صنبور حريق',
    'stop sign': 'إشارة قف',
    'parking meter': 'عداد مواقف',
    'bench': 'مقعد',
    'bird': 'طائر',
    'cat': 'قطة',
    'dog': 'كلب',
    'horse': 'حصان',
    'sheep': 'خروف',
    'cow': 'بقرة',
    'elephant': 'فيل',
    'bear': 'دب',
    'zebra': 'حمار وحشي',
    'giraffe': 'زرافة',
    'backpack': 'حقيبة ظهر',
    'umbrella': 'مظلة',
    'handbag': 'حقيبة يد',
    'tie': 'ربطة عنق',
    'suitcase': 'حقيبة سفر',
    'frisbee': 'قرص طائر',
    'skis': 'زلاجات',
    'snowboard': 'لوح تزلج',
    'sports ball': 'كرة',
    'kite': 'طائرة ورقية',
    'baseball bat': 'مضرب بيسبول',
    'baseball glove': 'قفاز بيسبول',
    'skateboard': 'لوح تزلج أرضي',
    'surfboard': 'لوح ركمجة',
    'tennis racket': 'مضرب تنس',
    'bottle': 'زجاجة',
    'wine glass': 'كأس',
    'cup': 'كوب',
    'fork': 'شوكة',
    'knife': 'سكين',
    'spoon': 'ملعقة',
    'bowl': 'وعاء',
    'banana': 'موزة',
    'apple': 'تفاحة',
    'sandwich': 'شطيرة',
    'orange': 'برتقالة',
    'broccoli': 'بروكلي',
    'carrot': 'جزرة',
    'hot dog': 'نقانق',
    'pizza': 'بيتزا',
    'donut': 'دونات',
    'cake': 'كعكة',
    'chair': 'كرسي',
    'couch': 'أريكة',
    'potted plant': 'نبتة',
    'bed': 'سرير',
    'dining table': 'طاولة',
    'toilet': 'مرحاض',
    'tv': 'تلفاز',
    'laptop': 'حاسوب محمول',
    'mouse': 'فأرة',
    'remote': 'جهاز تحكم',
    'keyboard': 'لوحة مفاتيح',
    'cell phone': 'هاتف',
    'microwave': 'ميكروويف',
    'oven': 'فرن',
    'toaster': 'محمصة',
    'sink': 'حوض',
    'refrigerator': 'ثلاجة',
    'book': 'كتاب',
    'clock': 'ساعة',
    'vase': 'مزهرية',
    'scissors': 'مقص',
    'teddy bear': 'دمية دب',
    'hair drier': 'مجفف شعر',
    'toothbrush': 'فرشاة أسنان',
    // فئات إضافية شائعة لعوائق المشي (مفيدة لوضع المحاكاة وللنموذج المخصص):
    'stairs': 'درج',
    'door': 'باب',
    'pothole': 'حفرة',
    'curb': 'رصيف',
  };

  /// يُرجع الاسم العربي للنطق، أو الاسم الأصلي إن لم تتوفر ترجمة.
  static String arabicLabelFor(String label) =>
      arabicLabels[label.trim().toLowerCase()] ?? label;
}
