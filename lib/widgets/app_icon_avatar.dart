import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../services/notistar_bridge.dart';

class AppIconAvatar extends StatefulWidget {
  const AppIconAvatar({
    super.key,
    required this.api,
    required this.packageName,
    required this.appName,
    this.size = 40,
  });

  final NotistarApi api;
  final String packageName;
  final String appName;
  final double size;

  @override
  State<AppIconAvatar> createState() => _AppIconAvatarState();
}

class _AppIconAvatarState extends State<AppIconAvatar> {
  Uint8List? _bytes;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _loadIcon();
  }

  @override
  void didUpdateWidget(covariant AppIconAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.packageName != widget.packageName) {
      _bytes = null;
      _loaded = false;
      _loadIcon();
    }
  }

  Future<void> _loadIcon() async {
    final pkg = widget.packageName;
    final bytes = await widget.api.getAppIcon(pkg);
    if (!mounted || widget.packageName != pkg) return;
    setState(() {
      _bytes = bytes;
      _loaded = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loaded && _bytes != null && _bytes!.isNotEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(widget.size * 0.28),
        child: Image.memory(
          _bytes!,
          width: widget.size,
          height: widget.size,
          fit: BoxFit.cover,
          gaplessPlayback: true,
        ),
      );
    }

    final letter = widget.appName.trim().isNotEmpty
        ? widget.appName.trim().substring(0, 1).toUpperCase()
        : '?';
    final colorSeed = widget.packageName.hashCode;
    final palette = [
      Colors.indigo,
      Colors.teal,
      Colors.deepOrange,
      Colors.blueGrey,
      Colors.purple,
      Colors.cyan,
    ];
    final bg = palette[colorSeed.abs() % palette.length];

    return Container(
      width: widget.size,
      height: widget.size,
      decoration: BoxDecoration(
        color: bg.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(widget.size * 0.28),
      ),
      alignment: Alignment.center,
      child: Text(
        letter,
        style: TextStyle(
          color: bg,
          fontWeight: FontWeight.w700,
          fontSize: widget.size * 0.44,
        ),
      ),
    );
  }
}
