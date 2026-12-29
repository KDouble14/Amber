import 'dart:io';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../models/media_item.dart';

String formatDateTime(int? epochMs, {bool withTime = true}) {
  if (epochMs == null) return '未知';
  final d = DateTime.fromMillisecondsSinceEpoch(epochMs);
  final now = DateTime.now();
  final sameYear = d.year == now.year;
  final pattern = sameYear ? (withTime ? 'M月d日 HH:mm' : 'M月d日') : (withTime ? 'yyyy年M月d日 HH:mm' : 'yyyy年M月d日');
  return DateFormat(pattern).format(d);
}

String formatRelative(int? epochMs) {
  if (epochMs == null) return '';
  final d = DateTime.fromMillisecondsSinceEpoch(epochMs);
  final diff = DateTime.now().difference(d);
  if (diff.inMinutes < 1) return '刚刚';
  if (diff.inHours < 1) return '${diff.inMinutes} 分钟前';
  if (diff.inDays < 1) return '${diff.inHours} 小时前';
  if (diff.inDays < 30) return '${diff.inDays} 天前';
  return formatDateTime(epochMs, withTime: false);
}

String formatBytes(int? bytes) {
  if (bytes == null) return '未知大小';
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
  if (bytes < 1024 * 1024 * 1024) return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
}

String stageLabel(StageStatus s) => switch (s) {
      StageStatus.pending => '待处理',
      StageStatus.running => '处理中',
      StageStatus.done => '完成',
      StageStatus.error => '出错',
      StageStatus.skipped => '跳过',
    };

Color stageColor(StageStatus s, BuildContext context) {
  final cs = ColorScheme.of(context);
  return switch (s) {
    StageStatus.pending => cs.outline,
    StageStatus.running => cs.primary,
    StageStatus.done => Colors.green.shade700,
    StageStatus.error => cs.error,
    StageStatus.skipped => cs.outlineVariant,
  };
}

/// 缩略图 Widget：缩略图是 App 私有目录里的 JPEG，直接 File 读。
ImageProvider thumbProvider(MediaItem item) => FileImage(File(item.thumbPath));
