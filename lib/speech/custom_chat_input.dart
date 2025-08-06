// Copyright 2024 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_ai_toolkit/flutter_ai_toolkit.dart';
import 'azure_speech_recognizer.dart';

/// 聊天输入组件样式
class CustomChatInputStyle {
  /// 创建一个聊天输入组件样式
  const CustomChatInputStyle({
    this.inputDecoration = const BoxDecoration(
      color: Colors.white,
      border: Border(top: BorderSide(color: Colors.grey, width: 0.5)),
    ),
    this.padding = const EdgeInsets.symmetric(horizontal: 8.0, vertical: 4.0),
    this.textStyle = const TextStyle(fontSize: 16.0),
    this.hintStyle = const TextStyle(fontSize: 16.0, color: Colors.grey),
    this.iconColor = Colors.blue,
    this.activeIconColor = Colors.red,
  });

  /// 输入框装饰
  final BoxDecoration inputDecoration;

  /// 内边距
  final EdgeInsets padding;

  /// 文本样式
  final TextStyle textStyle;

  /// 提示文本样式
  final TextStyle hintStyle;

  /// 图标颜色
  final Color iconColor;

  /// 激活状态图标颜色
  final Color activeIconColor;
}

/// 自定义聊天输入组件，集成Azure语音识别
class CustomChatInput extends StatefulWidget {
  /// 创建一个自定义聊天输入组件
  const CustomChatInput({
    required this.onSubmit,
    this.onAttachmentAdded,
    this.style = const CustomChatInputStyle(),
    this.controller,
    super.key,
  });

  /// 提交回调
  final void Function(String, List<Attachment>) onSubmit;

  /// 添加附件回调
  final void Function(Attachment)? onAttachmentAdded;

  /// 样式
  final CustomChatInputStyle style;

  /// 控制器
  final TextEditingController? controller;

  @override
  State<CustomChatInput> createState() => _CustomChatInputState();
}

class _CustomChatInputState extends State<CustomChatInput> {
  late final TextEditingController _textController;
  final List<Attachment> _attachments = [];
  final FocusNode _focusNode = FocusNode();
  bool _isRecording = false;
  late final AzureSpeechRecognizer _speechRecognizer;
  StreamSubscription? _stateSubscription;

  @override
  void initState() {
    super.initState();
    _textController = widget.controller ?? TextEditingController();

    // 获取语音识别器单例
    _speechRecognizer = AzureSpeechRecognizer.instance;

    // 初始化语音识别器，但不自动开始录音
    _initializeSpeechRecognizer();

    // 监听状态变化
    _stateSubscription = _speechRecognizer.onStateChanged.listen(
      _handleStateChanged,
    );
  }

  Future<void> _initializeSpeechRecognizer() async {
    try {
      // 只初始化，不开始录音
      await _speechRecognizer.initialize();

      // 设置回调
      _speechRecognizer.onSpeechRecognized = _handleSpeechResult;

      debugPrint('CustomChatInput: 语音识别器初始化成功');
    } catch (e) {
      debugPrint('CustomChatInput: 语音识别器初始化失败: $e');
    }
  }

  void _handleStateChanged(SpeechState state) {
    // 更新UI状态
    if (mounted) {
      setState(() {
        // 只有Recording状态才显示为录音中
        _isRecording = state == SpeechState.recording;

        // 记录日志
        debugPrint(
          'CustomChatInput: 语音状态变化为 $state, 录音中=${state == SpeechState.recording}',
        );
      });
    }
  }

  // 处理语音识别结果
  void _handleSpeechResult(String text) {
    if (text.isNotEmpty) {
      // 将识别结果填入文本框
      _textController.text = text;
      // 自动提交
      _handleSubmit();
    }
  }

  @override
  void dispose() {
    if (widget.controller == null) {
      _textController.dispose();
    }
    _focusNode.dispose();

    // 取消状态订阅
    _stateSubscription?.cancel();

    // 解除回调绑定，但不释放单例资源
    _speechRecognizer.onSpeechRecognized = null;

    super.dispose();
  }

  void _handleSubmit() {
    final text = _textController.text.trim();
    if (text.isNotEmpty || _attachments.isNotEmpty) {
      widget.onSubmit(text, List.from(_attachments));
      _textController.clear();
      setState(() {
        _attachments.clear();
      });
    }
  }

  Future<void> _handleRecordTap() async {
    // 如果正在等待AI响应，不执行任何操作
    if (_speechRecognizer.state == SpeechState.waitingForResponse) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('请等待AI响应完成后再开始新的语音输入')));
      }
      return;
    }

    if (_isRecording) {
      // 停止录音
      await _speechRecognizer.stopListening();

      if (!mounted) return;

      // 通知用户
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('录音已停止')));
    } else {
      // 确保初始化完成
      if (_speechRecognizer.state == SpeechState.uninitialized) {
        await _initializeSpeechRecognizer();
      }

      try {
        // 开始语音识别
        final success = await _speechRecognizer.startListening();

        if (!mounted) return;

        if (success) {
          // 显示录音中提示
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('正在录音，请说话...')));
        } else {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('启动录音失败，请稍后再试')));
        }
      } catch (e) {
        // 处理错误
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text('启动录音失败: $e')));
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final style = widget.style;

    return Container(
      decoration: style.inputDecoration,
      padding: style.padding,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          // 附件按钮
          IconButton(
            icon: Icon(Icons.attach_file, color: style.iconColor),
            onPressed: () async {
              // 处理附件
            },
          ),
          // 输入框
          Expanded(
            child: TextField(
              controller: _textController,
              focusNode: _focusNode,
              maxLines: null,
              decoration: InputDecoration(
                hintText: '输入消息...',
                border: InputBorder.none,
                hintStyle: style.hintStyle,
                contentPadding: const EdgeInsets.only(left: 12.0),
              ),
              style: style.textStyle,
              onSubmitted: (_) => _handleSubmit(),
            ),
          ),
          // 语音按钮
          IconButton(
            icon: Icon(
              _isRecording
                  ? Icons.stop
                  : _speechRecognizer.state == SpeechState.waitingForResponse
                  ? Icons.hourglass_empty
                  : Icons.mic,
              color:
                  _isRecording
                      ? style.activeIconColor
                      : _speechRecognizer.state ==
                          SpeechState.waitingForResponse
                      ? Colors.orange
                      : style.iconColor,
            ),
            onPressed: _handleRecordTap,
          ),
          // 发送按钮
          IconButton(
            icon: Icon(Icons.send, color: style.iconColor),
            onPressed: _handleSubmit,
          ),
        ],
      ),
    );
  }
}
