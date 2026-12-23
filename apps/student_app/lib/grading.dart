import 'dart:async';

import 'package:flutter/material.dart';

import 'theme.dart';

/// 首页上“正在批改”的进度卡:这一批一共几页、好了几页,下面一条进度条。
class GradingCard extends StatefulWidget {
  /// 这一批的总页数、已经出结果的页数、还在上传的页数
  final int total, done, uploading;
  const GradingCard({super.key, required this.total, required this.done, required this.uploading});
  @override
  State<GradingCard> createState() => _GradingCardState();
}

class _GradingCardState extends State<GradingCard> with SingleTickerProviderStateMixin {
  static const _tips = ['正在看清每一道题…', '正在一题一题核对答案…', '正在整理错题和讲解…'];
  late final AnimationController _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100))..repeat(reverse: true);
  Timer? _timer;
  int _tip = 0;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (mounted) setState(() => _tip = (_tip + 1) % _tips.length);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.total < 1 ? 1 : widget.total;
    final done = widget.done.clamp(0, total);
    final uploading = widget.uploading > 0;
    return Container(
      key: const Key('gradingCard'),
      padding: const EdgeInsets.fromLTRB(14, 14, 16, 14),
      decoration: BoxDecoration(color: C.accentSoft, borderRadius: BorderRadius.circular(18), border: Border.all(color: const Color(0xffbfe8d5))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          ScaleTransition(
            scale: Tween(begin: 0.9, end: 1.06).animate(CurvedAnimation(parent: _pulse, curve: Curves.easeInOut)),
            child: Container(
              width: 46,
              height: 46,
              decoration: const BoxDecoration(color: C.accent, shape: BoxShape.circle),
              child: Icon(uploading ? Icons.cloud_upload_rounded : Icons.auto_fix_high_rounded, color: Colors.white, size: 24),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(total > 1 ? '正在批改 · 共 $total 页' : '正在批改', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: C.accentInk)),
              const SizedBox(height: 2),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 300),
                child: Text(
                  uploading ? '正在把照片传上去…' : _tips[_tip],
                  key: ValueKey(uploading ? -1 : _tip),
                  style: const TextStyle(fontSize: 14, color: C.accentInk),
                ),
              ),
            ]),
          ),
          if (total > 1)
            Text.rich(TextSpan(children: [
              TextSpan(text: '$done', style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: C.accent)),
              TextSpan(text: ' / $total', style: const TextStyle(fontSize: 15, color: C.accentInk)),
            ])),
        ]),
        const SizedBox(height: 12),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          // 一页都还没好时走动画条,不让它看起来像卡住了
          child: LinearProgressIndicator(value: done == 0 ? null : done / total, minHeight: 8, backgroundColor: Colors.white, color: C.accent),
        ),
        const SizedBox(height: 8),
        const Text('好了会自动打开结果,不用一直等着', style: TextStyle(fontSize: 13, color: C.ink2)),
      ]),
    );
  }
}

/// 盖在作业缩略图上的“批改中/上传中”效果:照片还看得见,一道亮线从上往下扫。
class ScanOverlay extends StatefulWidget {
  final String label;
  final IconData icon;
  const ScanOverlay({super.key, this.label = '批改中', this.icon = Icons.auto_fix_high_rounded});
  @override
  State<ScanOverlay> createState() => _ScanOverlayState();
}

class _ScanOverlayState extends State<ScanOverlay> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (_, box) {
          const band = 46.0;
          return Stack(fit: StackFit.expand, children: [
            Container(color: const Color(0x4d1f2a37)),
            AnimatedBuilder(
              animation: _c,
              builder: (_, __) => Positioned(
                left: 0,
                right: 0,
                top: -band + (box.maxHeight + band) * Curves.easeInOut.transform(_c.value),
                height: band,
                child: const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x0037d39a), Color(0x8037d39a), Color(0xffb8ffe2)], stops: [0, 0.9, 1]),
                  ),
                ),
              ),
            ),
            Align(
              alignment: Alignment.bottomCenter,
              child: Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(color: const Color(0xe61f2a37), borderRadius: BorderRadius.circular(20)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(widget.icon, color: const Color(0xffb8ffe2), size: 16),
                  const SizedBox(width: 6),
                  Text(widget.label, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 14)),
                ]),
              ),
            ),
          ]);
        },
      );
}
