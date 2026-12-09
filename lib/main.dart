import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'models/notification_models.dart';
import 'screens/home_screen.dart';
import 'services/notistar_bridge.dart';
import 'theme/notistar_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(NotistarApp(api: MethodChannelNotistarApi.instance));
}

class NotistarApp extends StatefulWidget {
  const NotistarApp({super.key, required this.api});

  final NotistarApi api;

  @override
  State<NotistarApp> createState() => _NotistarAppState();
}

class _NotistarAppState extends State<NotistarApp> {
  ThemeMode _themeMode = ThemeMode.system;

  @override
  void initState() {
    super.initState();
    _loadInitialThemeMode();
  }

  Future<void> _loadInitialThemeMode() async {
    try {
      final settings = await widget.api.getSettings();
      if (!mounted) return;
      _applyThemeModeKey(settings.themeMode);
    } catch (_) {
      // Preserve default system theme if initial bridge call is unavailable.
    }
  }

  void _applyThemeModeKey(String modeKey) {
    final next = switch (CaptureSettings.normalizeThemeMode(modeKey)) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
    if (next != _themeMode && mounted) {
      setState(() => _themeMode = next);
    }
  }

  ThemeData _buildTheme(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    final tokens = isDark ? NotiStarColors.dark : NotiStarColors.light;

    final baseCs = ColorScheme.fromSeed(
      seedColor: tokens.accentPrimary,
      brightness: brightness,
    );
    final cs = baseCs.copyWith(
      primary: tokens.accentPrimary,
      onPrimary: isDark ? const Color(0xFF090D14) : Colors.white,
      primaryContainer: tokens.accentPrimarySoft,
      onPrimaryContainer:
          isDark ? const Color(0xFFE0F2FE) : const Color(0xFF192266),
      secondary: tokens.accentPrimaryEnd,
      surface: tokens.surfaceElevated,
      onSurface: tokens.inkPrimary,
      onSurfaceVariant: tokens.inkSecondary,
      surfaceContainerHighest: tokens.surfaceInput,
      outlineVariant: tokens.borderHairline,
    );

    final baseTheme = ThemeData(
      useMaterial3: true,
      colorScheme: cs,
      scaffoldBackgroundColor: tokens.canvasBg,
      extensions: [tokens],
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: CupertinoPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        },
      ),
    );

    final chipLabelColor = WidgetStateColor.resolveWith((states) {
      return states.contains(WidgetState.selected)
          ? Colors.white
          : tokens.inkPrimary;
    });
    final chipDeleteColor = WidgetStateColor.resolveWith((states) {
      return states.contains(WidgetState.selected)
          ? Colors.white
          : tokens.inkSecondary;
    });

    return baseTheme.copyWith(
      textTheme: baseTheme.textTheme.apply(
        bodyColor: tokens.inkPrimary,
        displayColor: tokens.inkPrimary,
      ),
      appBarTheme: AppBarTheme(
        toolbarHeight: 58,
        centerTitle: false,
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: tokens.canvasBg,
        foregroundColor: tokens.inkPrimary,
        surfaceTintColor: Colors.transparent,
        systemOverlayStyle: SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
          statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
          systemNavigationBarColor: tokens.canvasBg,
          systemNavigationBarIconBrightness:
              isDark ? Brightness.light : Brightness.dark,
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return Colors.white;
          return isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return tokens.accentPillFill;
          }
          return isDark ? const Color(0xFF1E293B) : const Color(0xFFD8DCEB);
        }),
        trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        showDragHandle: false,
        backgroundColor: tokens.surfaceElevated,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
      ),
      chipTheme: ChipThemeData(
        showCheckmark: false,
        color: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return tokens.accentPillFill;
          }
          return tokens.surfaceCard;
        }),
        backgroundColor: tokens.surfaceCard,
        selectedColor: tokens.accentPillFill,
        deleteIconColor: chipDeleteColor,
        iconTheme: IconThemeData(size: 16, color: tokens.inkSecondary),
        labelStyle: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          color: chipLabelColor,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(999),
        ),
        side: BorderSide(
          color: tokens.borderHairline,
          width: 1.0,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      ),
      datePickerTheme: DatePickerThemeData(
        backgroundColor: tokens.surfaceElevated,
        surfaceTintColor: Colors.transparent,
        dayForegroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return tokens.inkSecondary.withValues(alpha: 0.4);
          }
          if (states.contains(WidgetState.selected)) return Colors.white;
          return tokens.inkPrimary;
        }),
        dayBackgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return tokens.accentPillFill;
          }
          return null;
        }),
        todayForegroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return Colors.white;
          return tokens.accentPrimary;
        }),
        todayBackgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return tokens.accentPillFill;
          }
          return tokens.accentPrimarySoft;
        }),
        todayBorder: BorderSide(color: tokens.accentPrimary, width: 1),
        weekdayStyle: TextStyle(
          color: tokens.inkSecondary,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
        yearForegroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return Colors.white;
          return tokens.inkPrimary;
        }),
        yearBackgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return tokens.accentPillFill;
          }
          return null;
        }),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor:
            isDark ? tokens.surfaceElevated : const Color(0xFF1E293B),
        contentTextStyle: const TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w500,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'NotiStar',
      debugShowCheckedModeBanner: false,
      themeMode: _themeMode,
      theme: _buildTheme(Brightness.light),
      darkTheme: _buildTheme(Brightness.dark),
      home: HomeScreen(
        api: widget.api,
        onThemeModeChanged: _applyThemeModeKey,
      ),
    );
  }
}
