import 'package:flutter/material.dart';

/// 自定义聊天视图样式
class CustomChatViewStyle {
  final BoxDecoration userChatBubbleDecoration;
  final TextStyle userChatTextStyle;
  final BoxDecoration assistantChatBubbleDecoration;
  final TextStyle assistantChatTextStyle;

  CustomChatViewStyle({
    required this.userChatBubbleDecoration,
    required this.userChatTextStyle,
    required this.assistantChatBubbleDecoration,
    required this.assistantChatTextStyle,
  });

  /// 默认样式 - 浅色主题
  factory CustomChatViewStyle.defaultStyle() {
    return CustomChatViewStyle(
      userChatBubbleDecoration: BoxDecoration(
        color: const Color(0xFF0078D4), // 主题蓝色
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.05),
            blurRadius: 2,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      userChatTextStyle: const TextStyle(
        color: Colors.white,
        fontSize: 15,
        height: 1.4,
      ),
      assistantChatBubbleDecoration: BoxDecoration(
        color: const Color(0xFFF5F9FE), // 更柔和的浅蓝色背景
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE5EFFA), width: 1),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.03),
            blurRadius: 2,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      assistantChatTextStyle: const TextStyle(
        color: Color(0xFF2C2C2C),
        fontSize: 15,
        height: 1.4,
      ),
    );
  }

  /// 深色模式样式
  factory CustomChatViewStyle.darkStyle() {
    return CustomChatViewStyle(
      userChatBubbleDecoration: BoxDecoration(
        color: const Color(0xFF0078D4), // 保持主题蓝色一致
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.2),
            blurRadius: 2,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      userChatTextStyle: const TextStyle(
        color: Colors.white,
        fontSize: 15,
        height: 1.4,
      ),
      assistantChatBubbleDecoration: BoxDecoration(
        color: const Color(0xFF2D2F3A), // 深色但不是纯黑
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF3A3D4A), width: 1),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.3),
            blurRadius: 2,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      assistantChatTextStyle: const TextStyle(
        color: Colors.white,
        fontSize: 15,
        height: 1.4,
      ),
    );
  }

  /// 复制并修改样式
  CustomChatViewStyle copyWith({
    BoxDecoration? userChatBubbleDecoration,
    TextStyle? userChatTextStyle,
    BoxDecoration? assistantChatBubbleDecoration,
    TextStyle? assistantChatTextStyle,
  }) {
    return CustomChatViewStyle(
      userChatBubbleDecoration:
          userChatBubbleDecoration ?? this.userChatBubbleDecoration,
      userChatTextStyle: userChatTextStyle ?? this.userChatTextStyle,
      assistantChatBubbleDecoration:
          assistantChatBubbleDecoration ?? this.assistantChatBubbleDecoration,
      assistantChatTextStyle:
          assistantChatTextStyle ?? this.assistantChatTextStyle,
    );
  }
}
