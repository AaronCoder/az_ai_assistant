// Copyright 2024 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'dart:async'; // 添加Timer的导入
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_ai_toolkit/flutter_ai_toolkit.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
// 导入单例语音识别器
import '../speech/azure_speech_recognizer.dart';
import '../llm_provider/azure_function_provider.dart';
import '../main.dart'
    show
        prefs,
        kPreferVoiceInput,
        hasMicrophonePermission,
        isPermissionNewlyGranted;
import 'audio_waveform.dart'; // 导入波形图组件
import 'package:url_launcher/url_launcher.dart';
import '../custom_views/custom_chat_style.dart'; // 导入样式类

/// 自定义LLM聊天视图，使用Azure语音识别代替原生语音识别
class CustomLlmChatView extends StatefulWidget {
  /// 创建一个自定义LLM聊天视图
  const CustomLlmChatView({
    required this.provider,
    this.style,
    this.welcomeMessage,
    this.suggestions = const [],
    this.disableRecording = false,
    super.key,
  });

  /// LLM提供者
  final LlmProvider provider;

  /// 聊天视图样式
  final CustomChatViewStyle? style;

  /// 欢迎消息
  final String? welcomeMessage;

  /// 建议列表
  final List<String> suggestions;

  /// 是否禁用录音功能
  final bool disableRecording;

  @override
  State<CustomLlmChatView> createState() => _CustomLlmChatViewState();
}

class _CustomLlmChatViewState extends State<CustomLlmChatView>
    with SingleTickerProviderStateMixin {
  final TextEditingController _textController = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  final ScrollController _scrollController = ScrollController();
  bool _isRecording = false;
  bool _isProcessing = false;
  bool _showScrollIndicator = false;
  bool _isHoveringMessage = false;
  String? _statusMessage;

  // 添加录音动画控制器
  late final AnimationController _recordingAnimationController;

  // 添加输入模式状态变量 - 默认为语音输入模式
  bool _isVoiceInputMode = true;

  // 添加实时振幅显示相关变量
  double _currentAmplitude = 0.0;
  Timer? _amplitudeAnimationTimer;

  // 用于跟踪当前主题状态，减少不必要的日志
  bool _currentIsDarkMode = false;

  // 使用AzureSpeechRecognizer单例
  late final AzureSpeechRecognizer _speechRecognizer;
  bool _isSpeechInitialized = false;
  StreamSubscription? _stateSubscription;

  // 从配置获取Azure语音配置
  String _speechRegion = '';
  String _speechApiKey = '';

  // 添加语音状态检查的Timer
  Timer? _speechHealthCheckTimer;

  // 添加用户意图标志
  bool _userWantsVoiceRecognition = false;

  @override
  void initState() {
    super.initState();
    widget.provider.addListener(_providerListener);

    // 获取语音识别器单例
    _speechRecognizer = AzureSpeechRecognizer.instance;

    // 初始化录音动画控制器
    _recordingAnimationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1000),
    )..repeat();

    // 读取用户保存的输入模式设置，默认使用语音输入
    _isVoiceInputMode = prefs.getBool(kPreferVoiceInput) ?? true;

    // 监听滚动位置以显示/隐藏底部滚动提示
    _scrollController.addListener(_scrollListener);

    // 监听语音状态变化
    _stateSubscription = _speechRecognizer.onStateChanged.listen(
      _handleSpeechStateChanged,
    );

    // 加载语音配置
    _loadSpeechConfig().then((success) {
      if (success && _isVoiceInputMode) {
        // 仅初始化服务，不自动开始识别
        _initializeSpeechService();
      }
    });

    // 初始化振幅为0
    _currentAmplitude = 0.0;

    // 启动语音状态健康检查
    _startSpeechHealthCheck();
  }

  // 处理语音状态变化
  void _handleSpeechStateChanged(SpeechState state) {
    if (mounted) {
      setState(() {
        // 根据不同状态更新UI变量
        _isRecording = state == SpeechState.recording;
        _isProcessing =
            state == SpeechState.processing ||
            state == SpeechState.waitingForResponse;

        // 记录状态变化日志
        debugPrint(
          '🎤 语音状态变化: $state, 录音=${state == SpeechState.recording}, 处理中=${_isProcessing}',
        );

        // 更新振幅
        if (_isRecording) {
          _startAmplitudeAnimation();
        } else {
          _stopAmplitudeAnimation();
        }
      });
    }
  }

  // 加载语音配置
  Future<bool> _loadSpeechConfig() async {
    // 从共享偏好设置读取配置
    _speechRegion = prefs.getString('azure_speech_region') ?? '';
    _speechApiKey = prefs.getString('azure_speech_api_key') ?? '';

    if (_speechRegion.isEmpty || _speechApiKey.isEmpty) {
      debugPrint('警告: Azure语音配置不完整，无法初始化语音服务');
      return false;
    }

    // 初始化语音服务
    if (widget.provider is AzureFunctionProvider) {
      final provider = widget.provider as AzureFunctionProvider;
      // 尝试从provider获取配置
      if (provider.speechRegion?.isNotEmpty == true &&
          provider.speechApiKey?.isNotEmpty == true) {
        _speechRegion = provider.speechRegion!;
        _speechApiKey = provider.speechApiKey!;
      }
    }

    debugPrint('已加载语音配置: 区域=$_speechRegion');
    return true;
  }

  // 初始化语音服务
  Future<void> _initializeSpeechService() async {
    if (_speechRegion.isEmpty || _speechApiKey.isEmpty) {
      debugPrint('🎤 无法初始化语音服务：配置不完整');
      return;
    }

    if (_isSpeechInitialized) {
      debugPrint('🎤 语音服务已经初始化，跳过');
      return;
    }

    try {
      debugPrint('🎤 开始初始化语音服务...');

      // 首次启动时增加延迟，给系统时间完全处理权限变更和设备初始化
      if (hasMicrophonePermission && isPermissionNewlyGranted) {
        debugPrint('🎤 首次获取权限，增加额外延迟确保麦克风设备就绪');
        await Future.delayed(const Duration(milliseconds: 1000));
      }

      // 更新配置
      _speechRecognizer.updateConfig(
        region: _speechRegion,
        apiKey: _speechApiKey,
      );

      // 设置回调
      _speechRecognizer.onSpeechRecognized = _handleSpeechRecognized;
      // 设置识别中的回调处理
      _speechRecognizer.onRecognizingResult = _handleRecognizingResult;

      // 第一次尝试初始化
      bool success = await _speechRecognizer.initialize();

      if (success) {
        _isSpeechInitialized = true;
        debugPrint('🎤 语音服务初始化成功');
      } else {
        debugPrint('🎤 语音服务初始化失败');
      }
    } catch (e) {
      debugPrint('🎤 初始化语音服务失败: $e');
    }
  }

  // 处理语音识别结果
  void _handleSpeechRecognized(String text) {
    if (text.isEmpty) return;

    debugPrint('🎤 收到语音识别结果: "$text"');

    // 更新文本输入框
    if (mounted) {
      setState(() {
        _textController.text = text;
      });
    }

    // 发送识别结果
    _handleSubmitMessage(text);
  }

  // 处理识别中的临时结果
  void _handleRecognizingResult(String text) {
    if (text.isEmpty) return;

    debugPrint('🎤 识别中: "$text"');

    // 更新状态消息，显示正在识别的内容
    if (mounted) {
      setState(() {
        _statusMessage = '正在识别: $text';
      });
    }
  }

  // 开始语音识别
  Future<void> _startSpeechRecognition() async {
    if (_speechRecognizer.state == SpeechState.recording ||
        _speechRecognizer.state == SpeechState.processing) {
      debugPrint('🎤 语音识别已经在进行中');
      return;
    }

    try {
      // 确保初始化完成
      if (_speechRecognizer.state == SpeechState.uninitialized) {
        await _initializeSpeechService();
      }

      // 设置用户意图标志
      _userWantsVoiceRecognition = true;

      // 开始录音
      final success = await _speechRecognizer.startListening();
      if (success) {
        debugPrint('🎤 语音识别开始');
        setState(() {
          _isRecording = true;
          _statusMessage = '请说话...';
        });

        // 启动动画
        _startAmplitudeAnimation();
      } else {
        debugPrint('🎤 启动语音识别失败');
        setState(() {
          _statusMessage = '启动语音识别失败';
        });
      }
    } catch (e) {
      debugPrint('🎤 启动语音识别时出错: $e');
      setState(() {
        _isRecording = false;
        _statusMessage = '语音识别错误: $e';
      });
    }
  }

  // 停止语音识别
  Future<void> _stopSpeechRecognition() async {
    try {
      _userWantsVoiceRecognition = false;
      await _speechRecognizer.stopListening();

      if (mounted) {
        setState(() {
          _isRecording = false;
          _statusMessage = null;
        });
      }

      // 停止动画
      _stopAmplitudeAnimation();
      debugPrint('🎤 语音识别已停止');
    } catch (e) {
      debugPrint('🎤 停止语音识别时出错: $e');
    }
  }

  // 启动振幅动画
  void _startAmplitudeAnimation() {
    // 取消已有定时器
    _amplitudeAnimationTimer?.cancel();

    // 创建新的定时器，定期更新振幅值
    _amplitudeAnimationTimer = Timer.periodic(Duration(milliseconds: 100), (
      timer,
    ) {
      if (!mounted || !_isRecording) {
        timer.cancel();
        return;
      }

      setState(() {
        // 从语音识别器获取当前振幅
        _currentAmplitude = _speechRecognizer.currentAmplitude;

        // 确保振幅在合理范围内
        if (_currentAmplitude < -100) _currentAmplitude = -100;
        if (_currentAmplitude > 0) _currentAmplitude = 0;

        // 转换为0-1范围用于显示
        _currentAmplitude = 1.0 + (_currentAmplitude / 100.0);
      });
    });
  }

  // 停止振幅动画
  void _stopAmplitudeAnimation() {
    _amplitudeAnimationTimer?.cancel();
    _amplitudeAnimationTimer = null;

    if (mounted) {
      setState(() {
        _currentAmplitude = 0.0;
      });
    }
  }

  void _scrollListener() {
    // 检查是否需要显示滚动提示
    final maxScroll = _scrollController.position.maxScrollExtent;
    final currentScroll = _scrollController.position.pixels;
    final threshold = maxScroll * 0.95; // 在距离底部5%时显示提示

    // 只有当列表足够长且未到底部时才显示提示
    final shouldShow =
        maxScroll > 300 &&
        currentScroll < threshold &&
        maxScroll > currentScroll + 50;

    if (shouldShow != _showScrollIndicator) {
      setState(() {
        _showScrollIndicator = shouldShow;
      });
    }
  }

  // Provider监听器
  void _providerListener() {
    setState(() {
      // 从provider获取状态消息（如果provider是AzureFunctionProvider）
      if (widget.provider is AzureFunctionProvider) {
        _statusMessage =
            (widget.provider as AzureFunctionProvider).statusMessage;
      }
    });

    // 优化滚动行为 - 始终滚动到最新消息
    final history = widget.provider.history;
    if (history.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        // 直接滚动到底部，显示最新内容
        _scrollToBottom();
      });
    }
  }

  // 滚动到底部的方法
  void _scrollToBottom() {
    try {
      if (_scrollController.hasClients && _scrollController.position != null) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    } catch (e, stack) {
      // 捕获并记录错误，但不中断程序流程
      debugPrint('滚动到底部时发生错误: $e');
      // debugPrint('堆栈跟踪: $stack');
    }
  }

  // 开始语音状态健康检查
  void _startSpeechHealthCheck() {
    // 取消已有的定时器
    _speechHealthCheckTimer?.cancel();

    // 每5秒检查一次语音识别状态
    _speechHealthCheckTimer = Timer.periodic(const Duration(seconds: 5), (
      timer,
    ) {
      if (!mounted) {
        timer.cancel();
        return;
      }

      _checkSpeechRecognitionHealth();
    });
  }

  // 检查语音识别健康状态
  void _checkSpeechRecognitionHealth() {
    // 只在语音模式下且非处理中检查
    if (!_isVoiceInputMode || _isProcessing) return;

    // 如果处于等待响应状态，不进行恢复操作
    if (_speechRecognizer.state == SpeechState.waitingForResponse) {
      debugPrint('🎤 健康检查: 当前处于等待AI响应状态，不进行语音识别恢复');
      return;
    }

    debugPrint(
      '调试: 语音识别状态 - 识别中=$_isRecording, 已初始化=$_isSpeechInitialized, 用户意图=$_userWantsVoiceRecognition',
    );

    // 只有当用户明确要求开始语音识别时才尝试恢复
    if (_isVoiceInputMode &&
        !_isProcessing &&
        !_isRecording &&
        _isSpeechInitialized &&
        _userWantsVoiceRecognition &&
        _speechRecognizer.state != SpeechState.waitingForResponse) {
      debugPrint('🎤 健康检查: 检测到用户希望使用语音识别但未运行，尝试恢复');
      _startSpeechRecognition();
    }
  }

  @override
  void dispose() {
    widget.provider.removeListener(_providerListener);
    _textController.dispose();
    _focusNode.dispose();
    _scrollController.removeListener(_scrollListener);
    _scrollController.dispose();
    _recordingAnimationController.dispose();
    _amplitudeAnimationTimer?.cancel();
    _speechHealthCheckTimer?.cancel();

    // 取消语音服务订阅
    _stateSubscription?.cancel();

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = widget.style ?? CustomChatViewStyle.defaultStyle();
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    // 在深色模式下使用更柔和的背景色
    final backgroundColor =
        isDarkMode ? const Color(0xFF1A1A24) : const Color(0xFFFAFCFF);

    // 减少日志输出频率，只在主题变化时记录
    if (_currentIsDarkMode != isDarkMode) {
      _currentIsDarkMode = isDarkMode;
      debugPrint('CustomLlmChatView 重建: 主题模式 = ${isDarkMode ? "深色" : "浅色"}');
    }

    return RepaintBoundary(
      child: Container(
        key: ValueKey('chat_container_${isDarkMode ? "dark" : "light"}'),
        color: backgroundColor,
        child: Stack(
          children: [
            Column(
              children: [
                // 消息列表
                Expanded(
                  child: Stack(
                    children: [
                      _buildMessageList(style),
                      // 底部渐隐效果
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        height: 30,
                        child: Container(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                backgroundColor.withOpacity(0.0),
                                isDarkMode
                                    ? const Color(0xFF1A1A24).withOpacity(0.95)
                                    : const Color(0xFFFAFCFF).withOpacity(0.95),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                // 状态消息条 - 简化为只在处理时显示一个状态条
                if (_isProcessing ||
                    (_statusMessage != null && _statusMessage!.contains('正在')))
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    color:
                        isDarkMode
                            ? const Color(0xFF262636)
                            : const Color(0xFFEDF6FF),
                    child: Text(
                      _statusMessage ?? '处理中...',
                      style: TextStyle(
                        color:
                            isDarkMode
                                ? Colors.white70
                                : const Color(0xFF505050),
                        fontSize: 14,
                      ),
                    ),
                  ),

                // 语音输入中显示中间结果
                if (_isRecording && _textController.text.isNotEmpty)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color:
                          isDarkMode
                              ? const Color(0xFF262636)
                              : const Color(0xFFEDF6FF),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color:
                            isDarkMode
                                ? const Color(0xFF3A3D4A)
                                : const Color(0xFFD5E5FA),
                        width: 1,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withOpacity(0.08),
                          blurRadius: 4,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    margin: const EdgeInsets.all(8),
                    child: Text(
                      _textController.text,
                      style: TextStyle(
                        color:
                            isDarkMode ? Colors.white : const Color(0xFF303030),
                        fontSize: 15,
                        fontStyle: FontStyle.italic,
                      ),
                    ),
                  ),

                // 输入区域
                _buildInputArea(style),
              ],
            ),

            // 滚动到底部指示器
            if (_showScrollIndicator)
              Positioned(
                right: 16,
                bottom: 100,
                child: FloatingActionButton.small(
                  backgroundColor:
                      isDarkMode ? const Color(0xFF353545) : Colors.white,
                  foregroundColor: const Color(0xFF0078D4),
                  elevation: 4,
                  onPressed: _scrollToBottom,
                  child: const Icon(Icons.arrow_downward, size: 20),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildMessageList(CustomChatViewStyle style) {
    final messageList = widget.provider.history.toList();
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;

    // 确保只在最后一次用户消息后才显示思考状态
    bool shouldShowThinking =
        _isProcessing &&
        (messageList.isEmpty ||
            (messageList.isNotEmpty && messageList.last.origin.isUser));

    return ListView.builder(
      controller: _scrollController,
      padding: const EdgeInsets.only(top: 16, left: 16, right: 16, bottom: 24),
      itemCount:
          messageList.isEmpty && widget.welcomeMessage != null
              ? 1
              : messageList.length +
                  (widget.welcomeMessage != null ? 1 : 0) +
                  (shouldShowThinking ? 1 : 0),
      itemBuilder: (context, index) {
        if (index == 0 && widget.welcomeMessage != null) {
          return _buildAssistantMessage(
            widget.welcomeMessage!,
            style,
            isDarkMode,
            isWelcomeMessage: true,
          );
        }

        final actualIndex = widget.welcomeMessage != null ? index - 1 : index;

        // 如果已经处理完所有历史消息且正在处理中，显示"正在思考"状态
        if (shouldShowThinking && actualIndex == messageList.length) {
          return _buildThinkingIndicator(style, isDarkMode);
        }

        if (actualIndex >= messageList.length) return const SizedBox.shrink();

        final message = messageList[actualIndex];
        if (!message.origin.isUser) {
          return _buildAssistantMessage(message.text ?? '', style, isDarkMode);
        } else {
          return _buildUserMessage(message.text ?? '', style, isDarkMode);
        }
      },
    );
  }

  // 添加思考状态指示器组件
  Widget _buildThinkingIndicator(CustomChatViewStyle style, bool isDarkMode) {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 助手头像
          Container(
            width: 32,
            height: 32,
            margin: const EdgeInsets.only(right: 8, top: 2),
            decoration: BoxDecoration(
              color: const Color(0xFF0078D4), // 保持主题蓝色一致
              borderRadius: BorderRadius.circular(16),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.1),
                  blurRadius: 2,
                  offset: const Offset(0, 1),
                ),
              ],
            ),
            child: const Center(
              child: Icon(Icons.cloud_outlined, color: Colors.white, size: 18),
            ),
          ),
          // 思考指示器
          Container(
            padding: const EdgeInsets.all(12),
            margin: const EdgeInsets.only(top: 2),
            decoration: BoxDecoration(
              color:
                  isDarkMode
                      ? const Color(0xFF2A2A3A)
                      : const Color(0xFFF5F9FE),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color:
                    isDarkMode
                        ? const Color(0xFF3A3D4A)
                        : const Color(0xFFE5EFFA),
                width: 1,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.0,
                    valueColor: AlwaysStoppedAnimation<Color>(
                      isDarkMode ? Colors.white70 : const Color(0xFF0078D4),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  '正在思考...',
                  style: TextStyle(
                    color: isDarkMode ? Colors.white70 : Colors.black54,
                    fontSize: 14,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAssistantMessage(
    String content,
    CustomChatViewStyle style,
    bool isDarkMode, {
    bool isWelcomeMessage = false,
  }) {
    final adjustedStyle = isDarkMode ? style : style;

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 助手头像
          Container(
            width: 32,
            height: 32,
            margin: const EdgeInsets.only(right: 8, top: 2),
            decoration: BoxDecoration(
              color: const Color(0xFF0078D4), // 保持主题蓝色一致
              borderRadius: BorderRadius.circular(16),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.1),
                  blurRadius: 2,
                  offset: const Offset(0, 1),
                ),
              ],
            ),
            child: const Center(
              child: Icon(Icons.cloud_outlined, color: Colors.white, size: 18),
            ),
          ),
          // 消息内容
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 消息气泡
                GestureDetector(
                  onTap: () {
                    setState(() {
                      _isHoveringMessage = !_isHoveringMessage;
                    });
                  },
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: adjustedStyle.assistantChatBubbleDecoration,
                    child: MarkdownBody(
                      data: content,
                      styleSheet: MarkdownStyleSheet(
                        p: adjustedStyle.assistantChatTextStyle,
                        h1: adjustedStyle.assistantChatTextStyle.copyWith(
                          fontWeight: FontWeight.bold,
                          fontSize:
                              adjustedStyle.assistantChatTextStyle.fontSize! +
                              6,
                        ),
                        h2: adjustedStyle.assistantChatTextStyle.copyWith(
                          fontWeight: FontWeight.bold,
                          fontSize:
                              adjustedStyle.assistantChatTextStyle.fontSize! +
                              4,
                        ),
                        h3: adjustedStyle.assistantChatTextStyle.copyWith(
                          fontWeight: FontWeight.bold,
                          fontSize:
                              adjustedStyle.assistantChatTextStyle.fontSize! +
                              2,
                        ),
                        strong: adjustedStyle.assistantChatTextStyle.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                        em: adjustedStyle.assistantChatTextStyle.copyWith(
                          fontStyle: FontStyle.italic,
                        ),
                        listBullet: adjustedStyle.assistantChatTextStyle,
                        blockquote: adjustedStyle.assistantChatTextStyle
                            .copyWith(
                              color:
                                  isDarkMode
                                      ? Colors.grey[400]
                                      : Colors.grey[600],
                              fontSize:
                                  adjustedStyle.assistantChatTextStyle.fontSize,
                            ),
                        blockquoteDecoration: BoxDecoration(
                          color:
                              isDarkMode ? Colors.grey[800] : Colors.grey[100],
                          borderRadius: BorderRadius.circular(8),
                          border: Border(
                            left: BorderSide(
                              color:
                                  isDarkMode
                                      ? Colors.grey[700]!
                                      : Colors.grey[400]!,
                              width: 4,
                            ),
                          ),
                        ),
                        code: adjustedStyle.assistantChatTextStyle.copyWith(
                          fontFamily: 'monospace',
                          color:
                              isDarkMode
                                  ? Colors.lightBlue[300]
                                  : Colors.blue[700],
                        ),
                        codeblockDecoration: BoxDecoration(
                          color:
                              isDarkMode
                                  ? const Color(0xFF1E1E24)
                                  : const Color(0xFFF0F5FF),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color:
                                isDarkMode
                                    ? const Color(0xFF3A3D4A)
                                    : const Color(0xFFE5EFFA),
                            width: 1,
                          ),
                        ),
                        codeblockPadding: const EdgeInsets.all(12),
                        tableHead: adjustedStyle.assistantChatTextStyle
                            .copyWith(fontWeight: FontWeight.bold),
                        tableBody: adjustedStyle.assistantChatTextStyle,
                        tableHeadAlign: TextAlign.center,
                        tableBorder: TableBorder.all(
                          color:
                              isDarkMode
                                  ? Colors.grey[700]!
                                  : Colors.grey[300]!,
                          width: 1,
                        ),
                        tableColumnWidth: const FlexColumnWidth(),
                        tableCellsPadding: const EdgeInsets.all(8),
                        a: adjustedStyle.assistantChatTextStyle.copyWith(
                          color: const Color(0xFF0078D4),
                          decoration: TextDecoration.underline,
                        ),
                      ),
                      onTapLink: (text, href, title) {
                        if (href != null) {
                          launchUrl(Uri.parse(href));
                        }
                      },
                    ),
                  ),
                ),
                // 如果是欢迎消息并设置了建议，显示建议按钮
                if (isWelcomeMessage && widget.suggestions.isNotEmpty)
                  Container(
                    margin: const EdgeInsets.only(top: 16),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children:
                          widget.suggestions.map((suggestion) {
                            return ElevatedButton(
                              onPressed: () => _handleSubmitMessage(suggestion),
                              style: ElevatedButton.styleFrom(
                                backgroundColor:
                                    isDarkMode
                                        ? const Color(0xFF363842)
                                        : const Color(0xFFF5F9FE),
                                foregroundColor:
                                    isDarkMode
                                        ? Colors.white
                                        : const Color(0xFF0078D4),
                                elevation: 0,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 10,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(18),
                                  side: BorderSide(
                                    color:
                                        isDarkMode
                                            ? const Color(0xFF3A3D4A)
                                            : const Color(0xFFE5EFFA),
                                    width: 1,
                                  ),
                                ),
                              ),
                              child: Text(suggestion),
                            );
                          }).toList(),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildUserMessage(
    String content,
    CustomChatViewStyle style,
    bool isDarkMode,
  ) {
    final adjustedStyle = isDarkMode ? style : style;

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: Container(
                constraints: const BoxConstraints(maxWidth: 280),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                decoration: adjustedStyle.userChatBubbleDecoration,
                child: Text(
                  content,
                  style: adjustedStyle.userChatTextStyle,
                  textAlign: TextAlign.left,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInputArea(CustomChatViewStyle style) {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;

    return Container(
      decoration: BoxDecoration(
        color: isDarkMode ? const Color(0xFF202030) : Colors.white,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.08),
            blurRadius: 4,
            offset: const Offset(0, -2),
          ),
        ],
        border: Border(
          top: BorderSide(
            color:
                isDarkMode ? const Color(0xFF3A3D4A) : const Color(0xFFE5EFFA),
            width: 1,
          ),
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
      child: Row(
        children: [
          // 模式切换按钮 (左侧)
          Container(
            width: 40,
            height: 40,
            margin: const EdgeInsets.only(right: 4),
            child: IconButton(
              icon: Icon(
                _isVoiceInputMode ? Icons.keyboard : Icons.mic,
                color: const Color(0xFF0078D4), // 保持主题蓝色一致
                size: 24,
              ),
              tooltip: _isVoiceInputMode ? '切换到文本模式' : '切换到语音模式',
              onPressed: () {
                setState(() {
                  _isVoiceInputMode = !_isVoiceInputMode;
                  // 保存用户偏好
                  prefs.setBool(kPreferVoiceInput, _isVoiceInputMode);
                });

                // 如果切换到语音模式，确保语音服务初始化
                if (_isVoiceInputMode) {
                  // 使用异步方式处理语音服务
                  Future.microtask(() async {
                    // 先检查是否初始化
                    if (!_isSpeechInitialized) {
                      debugPrint('🎤 切换到语音模式，初始化语音服务');
                      await _initializeSpeechService();
                    } else {
                      debugPrint('🎤 切换到语音模式，语音服务已初始化');
                    }

                    // 切换到语音模式时不自动启动，等待用户点击麦克风按钮
                    debugPrint('🎤 切换到语音模式，等待用户点击麦克风按钮开始识别');
                    _userWantsVoiceRecognition = false;
                  });
                } else if (!_isVoiceInputMode && _isRecording) {
                  // 如果切换到文本模式，停止语音识别
                  _stopSpeechRecognition();
                  _userWantsVoiceRecognition = false;
                }
              },
            ),
          ),

          // 语音输入按钮 (当是语音模式时显示在中间)
          if (_isVoiceInputMode)
            Expanded(
              child: Container(
                alignment: Alignment.center,
                child: GestureDetector(
                  onTap: () async {
                    if (_isVoiceInputMode &&
                        !_isProcessing &&
                        _speechRecognizer.state !=
                            SpeechState.waitingForResponse) {
                      if (_isRecording) {
                        // 如果正在录音，停止录音
                        await _stopSpeechRecognition();
                        if (mounted) {
                          setState(() {
                            _isRecording = false;
                            _currentAmplitude = 0; // 重置振幅
                          });
                        }
                        // 用户明确停止，设置标志
                        _userWantsVoiceRecognition = false;
                      } else {
                        // 用户明确开始录音，设置标志
                        _userWantsVoiceRecognition = true;
                        // 如果未在录音，开始录音
                        await _startSpeechRecognition();
                      }
                    }
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    width: 60,
                    height: 60,
                    decoration: BoxDecoration(
                      color:
                          _isProcessing
                              ? const Color(0xFF0078D4) // 统一使用蓝色作为沙漏图标背景
                              : const Color(0xFF0078D4), // 统一使用蓝色作为麦克风图标背景
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: const Color(
                            0xFF0078D4,
                          ).withOpacity(0.2), // 统一使用蓝色阴影
                          blurRadius: 4, // 减小阴影
                          spreadRadius: 0, // 减小阴影扩散
                        ),
                      ],
                    ),
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        // 使用波形图替换原来的简单动画圆圈
                        if (_isRecording)
                          ClipOval(
                            child: Container(
                              width: 60,
                              height: 60,
                              color: Colors.transparent,
                              child: Stack(
                                alignment: Alignment.center,
                                children: [
                                  // 波形图
                                  AudioWaveform(
                                    amplitude: _currentAmplitude,
                                    color: Colors.white.withOpacity(0.8),
                                    width: 60,
                                    height: 60,
                                    barCount: 7,
                                  ),
                                ],
                              ),
                            ),
                          ),

                        // 添加过渡动画
                        AnimatedOpacity(
                          opacity: _isProcessing ? 1.0 : 0.0,
                          duration: const Duration(milliseconds: 200),
                          child: const Icon(
                            Icons.hourglass_empty, // 沙漏图标
                            color: Colors.white,
                            size: 28,
                          ),
                        ),

                        // 麦克风图标 - 添加淡入淡出过渡效果
                        AnimatedOpacity(
                          opacity:
                              (!_isRecording && !_isProcessing) ? 1.0 : 0.0,
                          duration: const Duration(milliseconds: 200),
                          child: const Icon(
                            Icons.mic_none,
                            color: Colors.white,
                            size: 28,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

          // 添加一个占位容器，使语音按钮真正居中
          if (_isVoiceInputMode)
            Container(
              width: 40,
              height: 40,
              margin: const EdgeInsets.only(left: 4),
            ),

          // 文本输入框 (当不是语音模式时显示)
          if (!_isVoiceInputMode)
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  color:
                      isDarkMode
                          ? const Color(0xFF2A2A3A)
                          : const Color(0xFFF5F9FE),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color:
                        isDarkMode
                            ? const Color(0xFF3A3D4A)
                            : const Color(0xFFE5EFFA),
                    width: 1,
                  ),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: TextField(
                  controller: _textController,
                  focusNode: _focusNode,
                  minLines: 1,
                  maxLines: 5,
                  textInputAction: TextInputAction.send,
                  keyboardType: TextInputType.multiline,
                  style: TextStyle(
                    color: isDarkMode ? Colors.white : Colors.black87,
                    fontSize: 15,
                  ),
                  onSubmitted: (value) {
                    if (value.trim().isNotEmpty) {
                      _handleSubmitMessage(value);
                    }
                  },
                  decoration: InputDecoration(
                    hintText: '输入消息...',
                    hintStyle: TextStyle(
                      color: isDarkMode ? Colors.grey[400] : Colors.grey[500],
                    ),
                    border: InputBorder.none,
                  ),
                ),
              ),
            ),

          // 发送按钮 (当不是语音模式时显示)
          if (!_isVoiceInputMode)
            Container(
              width: 40,
              height: 40,
              margin: const EdgeInsets.only(left: 4),
              child:
                  _isProcessing
                      ? SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          valueColor: AlwaysStoppedAnimation<Color>(
                            const Color(0xFF0078D4),
                          ),
                        ),
                      )
                      : IconButton(
                        icon: const Icon(Icons.send, size: 24),
                        color: const Color(0xFF0078D4), // 保持主题蓝色一致
                        onPressed: () {
                          final message = _textController.text.trim();
                          if (message.isNotEmpty) {
                            _handleSubmitMessage(message);
                          }
                        },
                      ),
            ),
        ],
      ),
    );
  }

  // 发送消息通用方法
  Future<void> _handleSubmitMessage(String message) async {
    // 如果消息为空，不发送
    if (message.trim().isEmpty) {
      debugPrint('📤 消息为空，不发送');
      return;
    }

    // 清空文本输入框
    _textController.clear();

    debugPrint(
      '📤 开始发送消息: "${message.length > 50 ? message.substring(0, 50) + '...' : message}"',
    );

    // 设置处理状态
    setState(() {
      _isProcessing = true;
      _statusMessage = '正在处理您的指令...';
    });

    // 如果正在语音识别，暂停语音识别
    if (_isRecording && _isSpeechInitialized) {
      debugPrint('🎤 AI响应期间暂停语音识别');
      await _stopSpeechRecognition(); // 使用await确保停止完成
      // 不重置用户意图，因为我们希望AI回答后继续语音识别
      _userWantsVoiceRecognition = true;
      // 将语音状态设置为等待AI响应
      _speechRecognizer.setWaitingForResponseState();

      // 确认状态已正确设置
      debugPrint('🎤 确认当前语音状态: ${_speechRecognizer.state}');
    }

    try {
      // 使用sendMessageStream发送消息
      var stream = widget.provider.sendMessageStream(message);

      // 创建消息累积器，用于只在流式输出结束时输出完整回复
      final StringBuffer responseAccumulator = StringBuffer();

      stream.listen(
        (response) {
          // 累积响应内容
          responseAccumulator.write(response);

          // UI会通过provider监听器自动更新
          if (mounted) {
            setState(() {}); // 触发UI刷新以确保显示最新回复
          }
        },
        onError: (error) {
          debugPrint('📤 消息发送错误: $error');
          if (mounted) {
            setState(() {
              _isProcessing = false;
              _statusMessage = null;
            });

            // 不使用Snackbar提示错误，改为在UI中显示
          }
        },
        onDone: () {
          // 输出完整的响应内容（仅一次）
          final fullResponse = responseAccumulator.toString();
          debugPrint(
            '📤 收到完整响应: "${fullResponse.length > 100 ? '(长度: ${fullResponse.length}字符)' : fullResponse}"',
          );

          if (mounted) {
            setState(() {
              _isProcessing = false;
              _statusMessage = null;
            });

            // 确保所有工具调用已完成，才恢复语音状态
            // 不要在这里执行状态重置，而是把它放在Timer中延迟执行
            // _forceResetStateToIdle();

            // 使用更长的延迟时间，确保有足够的时间完成AI响应处理和UI更新
            Timer(const Duration(milliseconds: 2500), () {
              if (mounted) {
                _scrollToBottom();

                debugPrint('🎤 AI响应完全完成，现在尝试恢复语音状态');

                // 现在恢复语音识别器状态为空闲
                // 先检查当前状态
                if (_speechRecognizer.state == SpeechState.waitingForResponse) {
                  // 如果仍在等待响应状态，使用强制方法重置
                  _forceResetStateToIdle();
                } else {
                  // 正常尝试设置为空闲状态
                  _speechRecognizer.setIdleState();
                  debugPrint('🎤 AI响应完成，尝试恢复语音状态为空闲状态');
                }

                // 如果是语音输入模式且用户之前开启了语音识别，AI回答完成后自动重新启动语音识别
                if (_isVoiceInputMode &&
                    !_isRecording &&
                    _isSpeechInitialized &&
                    _userWantsVoiceRecognition) {
                  debugPrint('🎤 准备自动重新开始语音识别');

                  // 再次添加延迟，确保状态已完全更新
                  Future.delayed(const Duration(milliseconds: 1000), () async {
                    // 再次检查状态，确保不在处理中或等待响应状态
                    if (mounted &&
                        _isVoiceInputMode &&
                        !_isRecording &&
                        !_isProcessing &&
                        _speechRecognizer.state !=
                            SpeechState.waitingForResponse &&
                        _userWantsVoiceRecognition) {
                      // 如果语音服务初始化失败，尝试重新初始化
                      if (!_isSpeechInitialized) {
                        debugPrint('🎤 语音服务未初始化，尝试重新初始化');
                        await _initializeSpeechService();
                      }

                      if (_isSpeechInitialized) {
                        debugPrint('🎤 开始重新启动语音识别');
                        await _startSpeechRecognition();

                        // 如果启动失败，延迟后再尝试一次，但确保仍然符合启动条件
                        if (!_isRecording &&
                            mounted &&
                            _userWantsVoiceRecognition &&
                            _speechRecognizer.state !=
                                SpeechState.waitingForResponse) {
                          Future.delayed(const Duration(seconds: 1), () {
                            if (mounted &&
                                _isVoiceInputMode &&
                                !_isRecording &&
                                !_isProcessing &&
                                _speechRecognizer.state !=
                                    SpeechState.waitingForResponse &&
                                _userWantsVoiceRecognition) {
                              debugPrint('🎤 第一次启动失败，再次尝试');
                              _startSpeechRecognition();
                            }
                          });
                        }
                      }
                    }
                  });
                }
              }
            });
          }
        },
      );

      // 尝试安全地滚动到底部，但不依赖这个操作
      try {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            _scrollToBottom();
          }
        });
      } catch (e) {
        debugPrint('📤 尝试滚动时出错: $e');
      }
    } catch (e, stackTrace) {
      debugPrint('📤 发送消息时发生异常: $e');
      if (mounted) {
        setState(() {
          _isProcessing = false;
          _statusMessage = null;
        });
      }
    }
  }

  // 强制重置语音状态为空闲状态
  void _forceResetStateToIdle() {
    if (_speechRecognizer.state == SpeechState.waitingForResponse) {
      // 检查是否有正在调用工具的状态，由AzureFunctionProvider的statusMessage判断
      final provider = widget.provider;
      String? statusMsg = null;
      if (provider is AzureFunctionProvider) {
        statusMsg = provider.statusMessage;
      }

      if (statusMsg != null && statusMsg.contains('搜索')) {
        debugPrint('🎤 检测到仍在进行工具调用: "$statusMsg"，暂不重置语音状态');
        return;
      }

      debugPrint('🎤 强制将语音状态从waitingForResponse重置为idle');
      // 使用公开的forceSetIdleState方法
      _speechRecognizer.forceSetIdleState();
    }
  }
}
