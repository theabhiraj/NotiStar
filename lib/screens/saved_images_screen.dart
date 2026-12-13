import 'dart:io' show File;

import 'package:flutter/material.dart';

import '../models/notification_models.dart';
import '../services/notistar_bridge.dart';
import '../theme/notistar_theme.dart';
import 'package:notistar/widgets/app_icon_avatar.dart';

class SavedImagesScreen extends StatefulWidget {
  const SavedImagesScreen({
    super.key,
    required this.api,
    required this.onChanged,
  });

  final NotistarApi api;
  final Future<void> Function() onChanged;

  @override
  State<SavedImagesScreen> createState() => _SavedImagesScreenState();
}

class _SavedImagesScreenState extends State<SavedImagesScreen> {
  List<NotificationRecord> _records = const [];
  bool _loading = true;
  bool _busy = false;
  String? _selectedPkg;
  final Set<int> _selectedIds = <int>{};

  bool get _selecting => _selectedIds.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final list = await widget.api.getSavedImageRecords(limit: 400);
      if (!mounted) return;
      setState(() {
        _records = list
            .where((r) => r.imagePath != null && r.imagePath!.trim().isNotEmpty)
            .toList();
        _selectedIds.removeWhere(
          (id) => !_records.any((r) => r.id == id),
        );
        if (_selectedPkg != null &&
            !_records.any((r) => r.packageName == _selectedPkg)) {
          _selectedPkg = null;
        }
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  List<NotificationRecord> get _visible {
    if (_selectedPkg == null) return _records;
    return _records.where((r) => r.packageName == _selectedPkg).toList();
  }

  Future<void> _deleteSelected() async {
    if (_selectedIds.isEmpty || _busy) return;
    final count = _selectedIds.length;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Remove $count image${count == 1 ? '' : 's'}?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: ctx.nsColors.redInk,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.api.deleteSavedImagesByIds(_selectedIds.toList());
      _selectedIds.clear();
      await Future.wait([_load(), widget.onChanged()]);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _clearAll() async {
    if (_records.isEmpty || _busy) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clear all saved images?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: ctx.nsColors.redInk,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.api.clearSavedImages();
      _selectedIds.clear();
      await Future.wait([_load(), widget.onChanged()]);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openPreview(NotificationRecord record) async {
    final path = record.imagePath?.trim();
    if (path == null || path.isEmpty) return;
    final deleted = await showDialog<bool>(
      context: context,
      barrierColor: Colors.black87,
      builder: (_) => _SavedImagePreviewDialog(
        api: widget.api,
        record: record,
        path: path,
      ),
    );
    if (deleted == true && mounted) {
      await widget.api.deleteSavedImagesByIds([record.id]);
      await Future.wait([_load(), widget.onChanged()]);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ns = context.nsColors;
    final visible = _visible;

    final appCounts = <String, ({String name, int count})>{};
    for (final r in _records) {
      final prev = appCounts[r.packageName];
      appCounts[r.packageName] = (
        name: r.appName,
        count: (prev?.count ?? 0) + 1,
      );
    }
    final appEntries = appCounts.entries.toList()
      ..sort((a, b) => b.value.count.compareTo(a.value.count));

    return Scaffold(
      backgroundColor: ns.canvasBg,
      appBar: AppBar(
        title: Text(
          _selecting
              ? '${_selectedIds.length} selected'
              : 'Saved Images (${visible.length})',
          style: TextStyle(
            fontWeight: FontWeight.w800,
            fontSize: 19,
            color: ns.inkPrimary,
          ),
        ),
        actions: [
          if (_selecting) ...[
            IconButton(
              tooltip: 'Select all',
              onPressed: _busy
                  ? null
                  : () {
                      setState(() {
                        if (_selectedIds.length == visible.length) {
                          _selectedIds.clear();
                        } else {
                          _selectedIds.addAll(visible.map((r) => r.id));
                        }
                      });
                    },
              icon: const Icon(Icons.select_all_rounded),
            ),
            IconButton(
              tooltip: 'Delete selected',
              onPressed: _busy ? null : _deleteSelected,
              icon: Icon(Icons.delete_outline_rounded, color: ns.redInk),
            ),
          ] else if (_records.isNotEmpty)
            IconButton(
              tooltip: 'Clear all',
              onPressed: _busy ? null : _clearAll,
              icon: Icon(Icons.delete_sweep_outlined, color: ns.redInk),
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _records.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.photo_library_outlined,
                        size: 40,
                        color: ns.inkTertiary,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'No saved images',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: ns.inkSecondary,
                        ),
                      ),
                    ],
                  ),
                )
              : Column(
                  children: [
                    if (appEntries.length > 1)
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                        child: Row(
                          children: [
                            _AppFilterPill(
                              label: 'All (${_records.length})',
                              selected: _selectedPkg == null,
                              onTap: () => setState(() => _selectedPkg = null),
                            ),
                            for (final e in appEntries) ...[
                              const SizedBox(width: 8),
                              _AppFilterPill(
                                label: '${e.value.name} (${e.value.count})',
                                selected: _selectedPkg == e.key,
                                onTap: () => setState(
                                  () => _selectedPkg =
                                      _selectedPkg == e.key ? null : e.key,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    Expanded(
                      child: GridView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3,
                          crossAxisSpacing: 8,
                          mainAxisSpacing: 8,
                        ),
                        itemCount: visible.length,
                        itemBuilder: (ctx, i) {
                          final record = visible[i];
                          final selected = _selectedIds.contains(record.id);
                          return Material(
                            color: ns.surfaceInput,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                              side: BorderSide(
                                color: selected
                                    ? ns.accentPrimary
                                    : ns.borderHairline,
                                width: selected ? 2 : 1,
                              ),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: () {
                                if (_selecting) {
                                  setState(() {
                                    if (selected) {
                                      _selectedIds.remove(record.id);
                                    } else {
                                      _selectedIds.add(record.id);
                                    }
                                  });
                                } else {
                                  _openPreview(record);
                                }
                              },
                              onLongPress: () {
                                setState(() {
                                  if (selected) {
                                    _selectedIds.remove(record.id);
                                  } else {
                                    _selectedIds.add(record.id);
                                  }
                                });
                              },
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  Image.file(
                                    File(record.imagePath!.trim()),
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, _, _) => Center(
                                      child: Icon(
                                        Icons.broken_image_outlined,
                                        color: ns.inkTertiary,
                                      ),
                                    ),
                                  ),
                                  Positioned(
                                    left: 6,
                                    bottom: 6,
                                    child: AppIconAvatar(
                                      api: widget.api,
                                      packageName: record.packageName,
                                      appName: record.appName,
                                      size: 20,
                                    ),
                                  ),
                                  if (_selecting)
                                    Positioned(
                                      right: 6,
                                      top: 6,
                                      child: Container(
                                        width: 22,
                                        height: 22,
                                        decoration: BoxDecoration(
                                          color: selected
                                              ? ns.accentPrimary
                                              : Colors.black45,
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                            color: Colors.white,
                                            width: 1.5,
                                          ),
                                        ),
                                        child: selected
                                            ? const Icon(
                                                Icons.check_rounded,
                                                size: 14,
                                                color: Colors.white,
                                              )
                                            : null,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
    );
  }
}

class _AppFilterPill extends StatelessWidget {
  const _AppFilterPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ns = context.nsColors;
    return Material(
      color: selected ? ns.accentPrimarySoft : ns.surfaceInput,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(999),
        side: BorderSide(
          color: selected ? ns.borderHighlight : ns.borderHairline,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? ns.accentPrimary : ns.inkPrimary,
            ),
          ),
        ),
      ),
    );
  }
}

class _SavedImagePreviewDialog extends StatefulWidget {
  const _SavedImagePreviewDialog({
    required this.api,
    required this.record,
    required this.path,
  });

  final NotistarApi api;
  final NotificationRecord record;
  final String path;

  @override
  State<_SavedImagePreviewDialog> createState() =>
      _SavedImagePreviewDialogState();
}

class _SavedImagePreviewDialogState extends State<_SavedImagePreviewDialog> {
  bool _saving = false;
  String? _status;

  Future<void> _download() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _status = null;
    });
    try {
      final saved = await widget.api.saveNotificationImage(widget.path);
      if (!mounted) return;
      setState(() {
        _saving = false;
        _status = saved != null && saved.isNotEmpty
            ? 'Saved to $saved'
            : 'Save failed';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _status = 'Save failed';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(16),
      child: SizedBox.expand(
        child: Stack(
          alignment: Alignment.center,
          children: [
            Center(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(18),
                child: InteractiveViewer(
                  minScale: 0.8,
                  maxScale: 4.0,
                  child: Image.file(
                    File(widget.path),
                    fit: BoxFit.contain,
                    errorBuilder: (_, _, _) => const Icon(
                      Icons.broken_image_outlined,
                      size: 48,
                      color: Colors.white70,
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              top: 8,
              right: 8,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton.filled(
                    tooltip: 'Save image',
                    style: IconButton.styleFrom(
                      backgroundColor: Colors.black54,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: _saving ? null : _download,
                    icon: _saving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.download_rounded),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    tooltip: 'Delete image',
                    style: IconButton.styleFrom(
                      backgroundColor: Colors.black54,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () => Navigator.of(context).pop(true),
                    icon: const Icon(Icons.delete_outline_rounded),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    tooltip: 'Close',
                    style: IconButton.styleFrom(
                      backgroundColor: Colors.black54,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () => Navigator.of(context).pop(false),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            if (_status != null)
              Positioned(
                bottom: 14,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black87,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: Colors.white24),
                  ),
                  child: Text(
                    _status!,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
