// Copyright 2024 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'package:flutter/material.dart';
import 'dart:math' as math;

/// 音频波形图组件 - 显示实时音频波形
class AudioWaveform extends StatefulWidget {
  /// 音频振幅 (0-1范围)
  final double amplitude;

  /// 波形颜色
  final Color color;

  /// 波形宽度
  final double width;

  /// 波形高度
  final double height;

  /// 波形条数
  final int barCount;

  const AudioWaveform({
    super.key,
    required this.amplitude,
    required this.color,
    this.width = 80.0,
    this.height = 24.0,
    this.barCount = 5,
  });

  @override
  State<AudioWaveform> createState() => _AudioWaveformState();
}

class _AudioWaveformState extends State<AudioWaveform>
    with SingleTickerProviderStateMixin {
  // 动画控制器 - 用于实现平滑波形动画
  late AnimationController _controller;
  // 存储上一个振幅值，用于平滑过渡
  double _previousAmplitude = 0.0;
  // 当前显示的振幅值（平滑过渡）
  double _displayAmplitude = 0.0;

  @override
  void initState() {
    super.initState();
    // 设置动画控制器，使波形动起来，增加动画周期使波形变化更缓慢
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3000), // 增加到3秒，减缓动画速度
    )..repeat();
    _previousAmplitude = widget.amplitude;
    _displayAmplitude = widget.amplitude;
  }

  @override
  void didUpdateWidget(covariant AudioWaveform oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 当振幅变化时，平滑过渡到新振幅
    if (oldWidget.amplitude != widget.amplitude) {
      _previousAmplitude = _displayAmplitude;

      // 使用微任务在下一帧应用动画
      Future.microtask(() {
        if (mounted) {
          setState(() {
            // 根据变化幅度调整过渡速度
            // 幅度增大时快速反应，幅度减小时缓慢衰减
            final change = widget.amplitude - _displayAmplitude;
            if (change > 0) {
              // 振幅增加 - 快速响应
              _displayAmplitude =
                  _displayAmplitude * 0.3 + widget.amplitude * 0.7;
            } else {
              // 振幅减少 - 缓慢衰减
              _displayAmplitude =
                  _displayAmplitude * 0.8 + widget.amplitude * 0.2;
            }
          });
        }
      });
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        return SizedBox(
          width: widget.width,
          height: widget.height,
          child: CustomPaint(
            painter: _WaveformPainter(
              amplitude: _displayAmplitude,
              color: widget.color,
              barCount: widget.barCount,
              animationValue: _controller.value,
            ),
          ),
        );
      },
    );
  }
}

/// 波形图绘制器
class _WaveformPainter extends CustomPainter {
  final double amplitude;
  final Color color;
  final int barCount;
  final double animationValue;

  _WaveformPainter({
    required this.amplitude,
    required this.color,
    required this.animationValue,
    this.barCount = 5,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint =
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth =
              2.0 // 减小线宽
          ..strokeCap = StrokeCap.round;

    final width = size.width;
    final height = size.height;
    final centerY = height / 2;

    // 计算最大振幅高度（相对于中心线），减小为原来的一半
    final maxAmplitude = height * 0.25; // 减小最大振幅

    // 如果振幅非常低，则显示几乎平直的线（带有微小波动）
    if (amplitude < 0.1) {
      // 绘制接近平直的线条，但有微弱波动
      final path = Path();
      path.moveTo(0, centerY);

      // 添加几个微小波动点
      for (int i = 0; i <= width; i += width ~/ 10) {
        // 微小随机波动，振幅很小
        final microVariation =
            (math.Random().nextDouble() - 0.5) * 1.0; // 减小随机波动
        path.lineTo(i.toDouble(), centerY + microVariation);
      }

      // 确保线条结束于右侧边缘
      path.lineTo(width, centerY);

      canvas.drawPath(path, paint);
      return;
    }

    // 创建动态波形路径
    final path = Path();
    path.moveTo(0, centerY);

    // 使用animation值创建移动效果
    final phaseShift = animationValue * math.pi * 2;

    // 计算点的集合
    final points = <Offset>[];
    final step = 5; // 增加步长，减少计算点，使曲线更平滑

    // 动态调整随机因子的影响，使波形在低振幅时更平滑，高振幅时更跳跃
    final randomFactor = amplitude * 0.1; // 减小随机因子

    // 减少波形数量，使其更像缓慢的海浪
    final adjustedBarCount = 3; // 减少波峰波谷数量

    for (int i = 0; i <= width; i += step) {
      // 创建平滑的动态波形，减缓波动频率
      final normalizedX = i / width * math.pi * 2 * adjustedBarCount;

      // 生成随机干扰，使波形看起来更自然但更平缓
      final noise =
          math.sin(normalizedX * 2.5 + phaseShift * 1.5) * randomFactor;

      // 计算振幅，添加随机因子使波形更自然
      final amplitudeFactor = amplitude * (1 + noise);

      // 降低振幅的平方因子，使波形更平缓
      final enhancedAmplitude =
          amplitude < 0.3
              ? amplitude *
                  0.5 // 低振幅时进一步降低
              : amplitude * (0.5 + 0.15 * amplitude); // 高振幅时也只有原来的一半多

      final y =
          centerY +
          math.sin(normalizedX + phaseShift) * maxAmplitude * enhancedAmplitude;

      points.add(Offset(i.toDouble(), y));
    }

    // 确保最后一个点在右侧边缘
    if (points.isNotEmpty && points.last.dx < width) {
      final normalizedX = width / width * math.pi * 2 * adjustedBarCount;
      final noise =
          math.sin(normalizedX * 2.5 + phaseShift * 1.5) * randomFactor;
      final amplitudeFactor = amplitude * (1 + noise);

      // 同样降低高振幅
      final enhancedAmplitude =
          amplitude < 0.3
              ? amplitude * 0.5
              : amplitude * (0.5 + 0.15 * amplitude);

      final y =
          centerY +
          math.sin(normalizedX + phaseShift) * maxAmplitude * enhancedAmplitude;
      points.add(Offset(width, y));
    }

    // 至少需要两个点才能绘制
    if (points.length < 2) return;

    // 绘制第一个点
    path.moveTo(points.first.dx, points.first.dy);

    // 使用三次贝塞尔曲线连接点，实现平滑效果
    for (int i = 0; i < points.length - 1; i++) {
      final current = points[i];
      final next = points[i + 1];
      final controlPoint1 = Offset(
        current.dx + (next.dx - current.dx) / 3,
        current.dy,
      );
      final controlPoint2 = Offset(
        current.dx + (next.dx - current.dx) * 2 / 3,
        next.dy,
      );

      path.cubicTo(
        controlPoint1.dx,
        controlPoint1.dy,
        controlPoint2.dx,
        controlPoint2.dy,
        next.dx,
        next.dy,
      );
    }

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _WaveformPainter oldDelegate) {
    return oldDelegate.amplitude != amplitude ||
        oldDelegate.color != color ||
        oldDelegate.animationValue != animationValue;
  }
}
