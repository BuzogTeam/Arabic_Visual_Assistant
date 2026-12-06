import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/widgets/accessible_widgets.dart';
import '../../../theme/app_theme.dart';
import '../../home/presentation/home_screen.dart';

/// شاشة البداية الرسمية لتطبيق "بصيرة" بخلفية بيضاء نقية (`#FFFFFF`) وشعار التطبيق
/// مع عنوان «بصيرة» ووصف «مساعدك الذكي» بالكحلي الداكن عالي التباين (`#091929`).
class SplashScreen extends StatefulWidget {
  const SplashScreen({
    super.key,
    this.duration = defaultSplashDuration,
  });

  /// مدة عرض شاشة البداية السريعة (600–750ms مع انتقال سلس نحو الشاشة الرئيسية).
  static const Duration defaultSplashDuration = Duration(milliseconds: 650);

  /// الخلفية البيضاء النقية الموحدة مع شاشة الإقلاع الأصلية على أندرويد.
  static const Color splashBackground = Color(0xFFFFFFFF);

  /// اللون الكحلي الداكن عالي التباين لنصوص شاشة البداية.
  static const Color splashNavyText = Color(0xFF091929);

  /// النص الفرعي المعتمد أسفل اسم التطبيق في شاشة البداية.
  static const String splashSubtitle = 'مساعدك الذكي';

  static final SystemUiOverlayStyle splashOverlayStyle =
      SystemUiOverlayStyle.dark.copyWith(
    statusBarColor: splashBackground,
    systemNavigationBarColor: splashBackground,
    statusBarIconBrightness: Brightness.dark,
    systemNavigationBarIconBrightness: Brightness.dark,
    statusBarBrightness: Brightness.light,
  );

  final Duration duration;

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 300),
  )..forward();

  late final Animation<double> _fade = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
  );

  late final Animation<double> _scale = Tween<double>(
    begin: 0.94,
    end: 1.0,
  ).animate(
    CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic),
  );

  Timer? _timer;
  bool _navigated = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(widget.duration, _goHome);
  }

  void _goHome() {
    if (_navigated || !mounted) return;
    _navigated = true;
    _timer?.cancel();
    final homeRoute = PageRouteBuilder<void>(
      transitionDuration: const Duration(milliseconds: 200),
      pageBuilder: (_, __, ___) => const HomeScreen(),
      transitionsBuilder: (_, animation, __, child) => FadeTransition(
        opacity: animation,
        child: child,
      ),
    );
    final myRoute = ModalRoute.of(context);
    if (myRoute != null && !myRoute.isCurrent) {
      // في حالة الإغلاق التام (Cold Start) قد تكون شاشة المكالمة قد فُتحت فوق Splash:
      // نستبدل Splash في الخلفية فقط دون إزالة شاشة المكالمة النشطة.
      if (myRoute.isActive) {
        Navigator.of(context).replace(
          oldRoute: myRoute,
          newRoute: homeRoute,
        );
      }
      return;
    }
    Navigator.of(context).pushReplacement(homeRoute);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SplashScreen.splashOverlayStyle,
      child: Scaffold(
        backgroundColor: SplashScreen.splashBackground,
        body: SafeArea(
          child: Semantics(
            label: '${AppConstants.appName}، ${SplashScreen.splashSubtitle}',
            hint: 'اضغط للمتابعة إلى الشاشة الرئيسية',
            child: InkWell(
              onTap: _goHome,
              child: Center(
                child: FadeTransition(
                  opacity: _fade,
                  child: ScaleTransition(
                    scale: _scale,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 32),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const BasiraLogoMark(
                            size: 148,
                            circular: true,
                          ),
                          const SizedBox(height: 28),
                          Text(
                            AppConstants.appName,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.headlineMedium?.copyWith(
                              fontSize: 40,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 0.5,
                              color: SplashScreen.splashNavyText,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            SplashScreen.splashSubtitle,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                              color: SplashScreen.splashNavyText,
                            ),
                          ),
                          const SizedBox(height: 28),
                          Container(
                            width: 96,
                            height: 5,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(999),
                              gradient: BasiraBrandColors.brandGradient,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
