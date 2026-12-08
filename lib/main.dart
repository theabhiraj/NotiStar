import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'screens/home_screen.dart';
import 'services/notistar_bridge.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(NotistarApp(api: MethodChannelNotistarApi.instance));
}

class NotistarApp extends StatelessWidget {
  const NotistarApp({super.key, required this.api});

  final NotistarApi api;

  ThemeData _buildTheme(Brightness brightness) {
    const brandIndigo = Color(0xFF3646D8);
    final isDark = brightness == Brightness.dark;

    final bg = isDark ? const Color(0xFF0C0F16) : const Color(0xFFF7F8FA);
    final cardSurface = isDark ? const Color(0xFF151924) : Colors.white;
    final navSurface = isDark ? const Color(0xFF121621) : Colors.white;
    final subtleFill =
        isDark ? const Color(0xFF1D2232) : const Color(0xFFF0F2F8);
    final activePill = isDark ? const Color(0xFF4858EB) : brandIndigo;
    final inkPrimary =
        isDark ? const Color(0xFFF1F3F9) : const Color(0xFF111827);
    final inkSecondary =
        isDark ? const Color(0xFF8E96B0) : const Color(0xFF6B7280);
    final borderSubtle =
        isDark ? const Color(0xFF232838) : const Color(0xFFE8EAF2);

    final baseCs = ColorScheme.fromSeed(
      seedColor: brandIndigo,
      brightness: brightness,
    );
    final cs = baseCs.copyWith(
      primary: isDark ? const Color(0xFF6E7DFF) : brandIndigo,
      onPrimary: Colors.white,
      primaryContainer:
          isDark ? const Color(0xFF222D74) : const Color(0xFFEAEDFD),
      onPrimaryContainer:
          isDark ? Colors.white : const Color(0xFF192266),
      surface: cardSurface,
      onSurface: inkPrimary,
      onSurfaceVariant: inkSecondary,
      surfaceContainerHighest: subtleFill,
      outlineVariant: borderSubtle,
    );

    final baseTheme = ThemeData(
      useMaterial3: true,
      colorScheme: cs,
      scaffoldBackgroundColor: bg,
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: CupertinoPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        },
      ),
    );

    final chipLabelColor = WidgetStateColor.resolveWith((states) {
      return states.contains(WidgetState.selected) ? Colors.white : inkPrimary;
    });
    final chipDeleteColor = WidgetStateColor.resolveWith((states) {
      return states.contains(WidgetState.selected) ? Colors.white : inkSecondary;
    });

    return baseTheme.copyWith(
      textTheme: baseTheme.textTheme.apply(
        bodyColor: inkPrimary,
        displayColor: inkPrimary,
      ),
      appBarTheme: AppBarTheme(
        toolbarHeight: 56,
        centerTitle: false,
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: bg,
        foregroundColor: inkPrimary,
        surfaceTintColor: Colors.transparent,
        systemOverlayStyle: SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
          statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
          systemNavigationBarColor: navSurface,
          systemNavigationBarIconBrightness:
              isDark ? Brightness.light : Brightness.dark,
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 64,
        elevation: 0,
        backgroundColor: navSurface,
        surfaceTintColor: Colors.transparent,
        indicatorColor: isDark
            ? activePill.withValues(alpha: 0.22)
            : brandIndigo.withValues(alpha: 0.11),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            color: selected ? cs.primary : inkSecondary,
          );
        }),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? cs.primary : inkSecondary,
          );
        }),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return Colors.white;
          return isDark ? Colors.grey.shade400 : Colors.grey.shade600;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return activePill;
          return isDark ? const Color(0xFF282D42) : const Color(0xFFD8DDF0);
        }),
        trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        showDragHandle: false,
        backgroundColor: cardSurface,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
      chipTheme: ChipThemeData(
        showCheckmark: false,
        color: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return activePill;
          return cardSurface;
        }),
        backgroundColor: cardSurface,
        selectedColor: activePill,
        deleteIconColor: chipDeleteColor,
        iconTheme: IconThemeData(size: 16, color: inkSecondary),
        labelStyle: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: chipLabelColor,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
        ),
        side: BorderSide(
          color: borderSubtle,
          width: 0.9,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      ),
      datePickerTheme: DatePickerThemeData(
        backgroundColor: cardSurface,
        surfaceTintColor: Colors.transparent,
        dayForegroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return inkSecondary.withValues(alpha: 0.4);
          }
          if (states.contains(WidgetState.selected)) return Colors.white;
          return inkPrimary;
        }),
        dayBackgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return activePill;
          return null;
        }),
        todayForegroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return Colors.white;
          return cs.primary;
        }),
        todayBackgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return activePill;
          return cs.primaryContainer.withValues(alpha: 0.45);
        }),
        todayBorder: BorderSide(color: cs.primary, width: 1),
        weekdayStyle: TextStyle(
          color: inkSecondary,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
        yearForegroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return Colors.white;
          return inkPrimary;
        }),
        yearBackgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return activePill;
          return null;
        }),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'NotiStar',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.system,
      theme: _buildTheme(Brightness.light),
      darkTheme: _buildTheme(Brightness.dark),
      home: HomeScreen(api: api),
    );
  }
}
