// Copyright 2024 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_ai_toolkit/flutter_ai_toolkit.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:http/http.dart' as http;
import 'package:volume_controller/volume_controller.dart';
import 'package:screen_brightness/screen_brightness.dart';
import 'package:flutter/services.dart';
import '../speech/azure_speech_recognizer.dart';

/// 日志级别枚举
enum LogLevel {
  /// 关闭所有日志
  none,

  /// 仅错误
  error,

  /// 错误和警告
  warn,

  /// 错误、警告和重要信息
  info,

  /// 所有日志（详细）
  debug,
}

/// 日志工具类
class Logger {
  /// 当前日志级别
  static LogLevel level = LogLevel.info;

  /// 流处理日志控制
  static int _streamLogCounter = 0;
  static int streamLogInterval = 10; // 每处理10条流数据才输出一次日志

  /// 流式响应内容积累
  static final StringBuffer _accumulatedStreamContent = StringBuffer();

  static final Map<String, int> _streamSessionCounters = {};

  /// 最后一次调试输出时间
  static DateTime? _lastLogTime;
  static const Duration _timeBetweenLogs = Duration(milliseconds: 500);

  /// 错误日志
  static void error(String message) {
    if (level.index >= LogLevel.error.index) {
      debugPrint('❌ $message');
    }
  }

  /// 警告日志
  static void warn(String message) {
    if (level.index >= LogLevel.warn.index) {
      debugPrint('⚠️ $message');
    }
  }

  /// 信息日志
  static void info(String message) {
    if (level.index >= LogLevel.info.index) {
      debugPrint('ℹ️ $message');
    }
  }

  /// 调试日志
  static void debug(String message) {
    if (level.index >= LogLevel.debug.index) {
      debugPrint('🔍 $message');
    }
  }

  /// 开始新的流会话
  static void startStreamSession(String sessionId) {
    if (level.index >= LogLevel.debug.index) {
      _streamSessionCounters[sessionId] = 0;
      _accumulatedStreamContent.clear();
      debugPrint('📊 [开始] 流式响应会话: $sessionId');
    }
  }

  /// 结束流会话并输出统计
  static void endStreamSession(
    String sessionId, {
    bool isError = false,
    String? errorDetails,
  }) {
    if (level.index >= LogLevel.debug.index) {
      final counter = _streamSessionCounters[sessionId] ?? 0;
      final content = _accumulatedStreamContent.toString();
      final icon = isError ? '❌' : '✅';

      // 输出会话结束信息和统计
      debugPrint('$icon [结束] 流式响应会话: $sessionId, 共接收 $counter 次流式响应');

      // 如果有错误，输出错误详情
      if (isError && errorDetails != null) {
        debugPrint('❌ 错误详情: $errorDetails');
      }

      // 输出累积内容预览
      if (content.isNotEmpty) {
        final contentPreview = _getContentPreview(content);
        debugPrint('📋 累积内容预览 (${content.length} 字符):\n$contentPreview');
      }

      // 重置状态
      _streamSessionCounters.remove(sessionId);
      _accumulatedStreamContent.clear();
    }
  }

  /// 流处理日志（只累积不输出）
  static void stream(String message, {String? sessionId}) {
    if (level.index >= LogLevel.debug.index) {
      // 累积内容但减少处理频率
      if (sessionId != null) {
        // 只记录重要的流事件或每10条中的1条
        if (message.contains("工具调用") ||
            message.contains("错误") ||
            (_streamSessionCounters[sessionId] ?? 0) % 10 == 0) {
          _accumulatedStreamContent.writeln(message);
        }
        _streamSessionCounters[sessionId] =
            (_streamSessionCounters[sessionId] ?? 0) + 1;
      } else {
        if (_streamLogCounter % 10 == 0) {
          _accumulatedStreamContent.writeln(message);
        }
        _streamLogCounter++;
      }
    }
  }

  /// 网络请求和响应日志（总是在DEBUG模式下显示）
  static void api(String action, dynamic content, [bool isError = false]) {
    if (level.index >= LogLevel.debug.index) {
      final marker = isError ? '❌' : '🌐';
      String message;

      if (content is String) {
        if (content.length > 500) {
          message =
              '$action:\n${content.substring(0, 500)}...(${content.length}字符)';
        } else {
          message = '$action:\n$content';
        }
      } else {
        try {
          final jsonStr = jsonEncode(content);
          if (jsonStr.length > 500) {
            message =
                '$action:\n${jsonStr.substring(0, 500)}...(${jsonStr.length}字符)';
          } else {
            message = '$action:\n$jsonStr';
          }
        } catch (e) {
          message = '$action: 无法序列化为JSON';
        }
      }

      debugPrint('$marker $message');
    }
  }

  /// 获取内容预览
  static String _getContentPreview(String content) {
    if (content.isEmpty) return '[空内容]';

    final lines = content.split('\n');
    if (lines.length <= 5) return content;

    // 只显示前3行和后2行
    return '${lines.take(3).join('\n')}\n...(省略${lines.length - 5}行)...\n${lines.skip(lines.length - 2).join('\n')}';
  }

  /// 关键点日志（始终输出，但限制频率）
  static void milestone(String message) {
    final now = DateTime.now();
    if (_lastLogTime == null ||
        now.difference(_lastLogTime!) > _timeBetweenLogs) {
      _lastLogTime = now;
      debugPrint('🏁 $message');
    }
  }

  /// 工具调用开始日志（总是显示）
  static void toolStart(String toolName) {
    debugPrint('\n================== 开始执行$toolName ==================');
  }

  /// 工具调用结束日志（总是显示）
  static void toolEnd(String toolName, bool success) {
    debugPrint(
      '================== $toolName${success ? '完成' : '失败'} ==================\n',
    );
  }
}

/// 工具调用的结果状态
enum ToolCallStatus {
  /// 工具调用成功
  success,

  /// 工具调用失败
  failure,

  /// 搜索未找到结果
  noResults,
}

/// 工具调用的结果
class ToolCallResult {
  /// 创建工具调用结果
  ToolCallResult({required this.status, required this.content, this.error});

  /// 工具调用状态
  final ToolCallStatus status;

  /// 工具调用结果内容
  final String content;

  /// 工具调用错误信息
  final Object? error;

  /// 是否成功
  bool get isSuccess => status == ToolCallStatus.success;
}

/// Azure 函数调用提供程序，使用 Azure OpenAI API 生成响应，支持函数调用。
class AzureFunctionProvider extends LlmProvider with ChangeNotifier {
  /// 创建 [AzureFunctionProvider] 实例。
  AzureFunctionProvider({
    required this.apiKey,
    required this.endpoint,
    required this.deploymentName,
    this.bingEndpointUrl,
    this.bingApiKey,
    this.speechRegion,
    this.speechApiKey,
    Iterable<ChatMessage>? history,
    LogLevel logLevel = LogLevel.info,
  }) : _history = List<ChatMessage>.from(history ?? []) {
    // 设置日志级别
    Logger.level = logLevel;

    // 验证必要参数
    if (apiKey.isEmpty) {
      Logger.error('AzureFunctionProvider: apiKey为空');
    }
    if (endpoint.isEmpty) {
      Logger.error('AzureFunctionProvider: endpoint为空');
    }
    if (deploymentName.isEmpty) {
      Logger.error('AzureFunctionProvider: deploymentName为空');
    }

    Logger.info(
      'AzureFunctionProvider初始化: endpoint=$endpoint, deploymentName=$deploymentName',
    );

    // 记录可选参数状态
    if (bingEndpointUrl != null && bingApiKey != null) {
      Logger.info('Bing搜索功能已配置');
    } else {
      Logger.warn('Bing搜索功能未配置完整，此功能将不可用');
    }

    if (speechRegion != null && speechApiKey != null) {
      Logger.info('语音服务功能已配置');
    } else {
      Logger.warn('语音服务功能未配置完整，此功能将不可用');
    }
  }

  /// Azure OpenAI API 密钥
  final String apiKey;

  /// Azure OpenAI API 端点
  final String endpoint;

  /// Azure OpenAI 部署名称
  final String deploymentName;

  /// Bing 搜索 API 端点
  final String? bingEndpointUrl;

  /// Bing 搜索 API 密钥
  final String? bingApiKey;

  /// Azure 语音服务区域/端点
  final String? speechRegion;

  /// Azure 语音服务 API 密钥
  final String? speechApiKey;

  /// 聊天历史记录
  final List<ChatMessage> _history;

  /// 是否已释放资源
  bool _disposed = false;

  /// HTTP 客户端
  final _client = http.Client();

  /// 获取 API URL
  Uri get _apiUrl => Uri.parse(
    '${endpoint}openai/deployments/$deploymentName/chat/completions?api-version=2024-05-01-preview',
  );

  /// 定义可用的函数
  final List<Map<String, dynamic>> _functions = [
    {
      'name': 'bing_search',
      'description': '使用Bing Search API搜索互联网上的最新信息',
      'parameters': {
        'type': 'object',
        'properties': {
          'query': {'type': 'string', 'description': '搜索查询，应当包含具体和明确的搜索内容'},
          'count': {'type': 'integer', 'description': '返回结果数量', 'default': 3},
        },
        'required': ['query'],
      },
    },
    {
      'name': 'set_volume',
      'description': '调整系统音量到指定的水平',
      'parameters': {
        'type': 'object',
        'properties': {
          'level': {
            'type': 'number',
            'description': '音量水平，范围从0.0（静音）到1.0（最大音量）',
          },
        },
        'required': ['level'],
      },
    },
    {
      'name': 'set_brightness',
      'description': '调整系统屏幕亮度到指定的水平',
      'parameters': {
        'type': 'object',
        'properties': {
          'level': {'type': 'number', 'description': '亮度水平，范围从0.0（最暗）到1.0（最亮）'},
        },
        'required': ['level'],
      },
    },
  ];

  /// 添加状态消息相关字段
  String? _statusMessage;

  /// 当前状态消息
  String? get statusMessage => _statusMessage;

  /// 设置状态消息并通知监听器
  set statusMessage(String? message) {
    if (_statusMessage != message) {
      _statusMessage = message;
      notifyListeners();
    }
  }

  // 添加取消请求相关字段
  StreamController<String>? _currentController;
  bool _requestCancelled = false;

  /// 取消当前请求
  void cancelCurrentRequest() {
    _requestCancelled = true;

    // 关闭当前控制器
    if (_currentController != null && !_currentController!.isClosed) {
      statusMessage = "请求已取消";
      _currentController!.add("\n\n[请求已取消]");
      _currentController!.close();
    }

    Logger.info('用户取消了当前请求');
    notifyListeners();
  }

  /// 重置取消状态
  void _resetCancelState() {
    _requestCancelled = false;
    _currentController = null;
  }

  @override
  void dispose() {
    _disposed = true;
    _client.close();
    super.dispose();
  }

  /// 构建请求中的工具列表
  List<Map<String, dynamic>> _buildTools() {
    return _functions
        .map((fn) => {'type': 'function', 'function': fn})
        .toList();
  }

  /// 安全地获取环境变量，处理.env不存在的情况
  String? _safeGetEnv(String key) {
    try {
      return dotenv.env[key];
    } catch (e) {
      Logger.debug('获取环境变量 $key 失败: $e');
      return null;
    }
  }

  /// 执行 Bing 搜索
  Future<ToolCallResult> _executeBingSearch(
    String query, {
    int count = 3,
  }) async {
    Logger.toolStart('必应搜索');
    Logger.info('搜索查询: "$query", 请求结果数量: $count');

    try {
      // 优先使用实例配置，如果没有则尝试从环境变量获取（安全访问）
      final bingEndpoint =
          bingEndpointUrl ?? _safeGetEnv('AZURE_BING_ENDPOINT_URL');
      final apiKey = bingApiKey ?? _safeGetEnv('AZURE_BING_API_KEY');

      Logger.debug(
        '必应搜索配置: 端点${bingEndpoint != null ? "已配置" : "未配置"}, API密钥${apiKey != null ? "已配置" : "未配置"}',
      );

      if (bingEndpoint == null || apiKey == null) {
        Logger.error('搜索配置不完整，无法执行搜索');
        return ToolCallResult(
          status: ToolCallStatus.failure,
          content: '搜索配置不完整。请在API配置页面配置必要的Bing搜索API信息。',
          error: Exception('Bing API configuration not found'),
        );
      }

      Logger.info('正在搜索: "$query"，结果数量: $count');

      final url = Uri.parse('$bingEndpoint/v7.0/search');
      final requestParams = {
        'q': query,
        'count': count.toString(),
        'freshness': 'Day', // 最近一天的结果
      };

      Logger.debug('请求URL: $url, 参数: $requestParams');
      Logger.api('必应搜索请求', requestParams);

      final response = await _client
          .get(
            url.replace(queryParameters: requestParams),
            headers: {'Ocp-Apim-Subscription-Key': apiKey},
          )
          .timeout(
            const Duration(seconds: 10),
            onTimeout: () {
              Logger.error('必应搜索请求超时');
              throw TimeoutException('Bing搜索请求超时');
            },
          );

      Logger.debug('响应状态码: ${response.statusCode}');

      if (response.statusCode != 200) {
        Logger.error('搜索请求失败: ${response.statusCode}');
        Logger.api('必应搜索错误响应', response.body, true);
        return ToolCallResult(
          status: ToolCallStatus.failure,
          content: '搜索请求失败(${response.statusCode})。请稍后再试。',
          error: Exception('Bing search failed: ${response.statusCode}'),
        );
      }

      Logger.info('搜索请求成功，处理结果...');
      final data = jsonDecode(response.body);
      Logger.api('必应搜索响应', data);

      final results = data['webPages']?['value'] as List? ?? [];

      Logger.info('获取到结果数量: ${results.length}');

      if (results.isEmpty) {
        Logger.error('未找到相关搜索结果');
        return ToolCallResult(
          status: ToolCallStatus.noResults,
          content: '抱歉，没有找到关于"$query"的相关信息。',
        );
      }

      Logger.info('格式化搜索结果...');
      // 格式化搜索结果
      final timestamp = DateTime.now().toString();
      final formattedResults = results
          .map((result) {
            return '''
标题: ${result['name']}
链接: ${result['url']}
摘要: ${result['snippet']}
''';
          })
          .join('\n\n');

      final finalContent = '''
搜索时间: $timestamp
搜索查询: "$query"

$formattedResults
''';

      Logger.info('搜索完成，返回结果');
      Logger.api('必应搜索结果', finalContent);
      Logger.toolEnd('必应搜索', true);

      // 清除状态消息
      statusMessage = null;

      return ToolCallResult(
        status: ToolCallStatus.success,
        content: finalContent,
      );
    } catch (e) {
      Logger.error('搜索出错: $e');
      Logger.toolEnd('必应搜索', false);

      // 清除状态消息
      statusMessage = null;

      return ToolCallResult(
        status: ToolCallStatus.failure,
        content: '执行搜索时出错: ${e.toString()}',
        error: e,
      );
    }
  }

  /// 执行音量控制
  Future<ToolCallResult> _executeSetVolume(double level) async {
    Logger.toolStart('音量控制');
    Logger.info('目标音量水平: $level');
    Logger.api('音量调整请求', {'level': level});

    try {
      // 限制音量范围在 0.0 到 1.0 之间
      final safeLevel = level.clamp(0.0, 1.0);

      if (safeLevel != level) {
        Logger.info('音量水平已调整到安全范围: $safeLevel');
      }

      // 获取音量控制器实例
      final volumeController = VolumeController.instance;

      // 获取调整前的音量
      final previousVolume = await volumeController.getVolume();
      Logger.info('调整前的音量: $previousVolume');

      // 检查是否需要处理静音状态
      final wasMuted = await volumeController.isMuted();
      Logger.info('之前的静音状态: $wasMuted');

      // 设置音量
      await volumeController.setVolume(safeLevel);
      final newVolume = await volumeController.getVolume();

      // 处理静音状态
      if (safeLevel <= 0.0 && !wasMuted) {
        // 如果音量为0，开启静音
        await volumeController.setMute(true);
        Logger.info('音量为0，已开启静音');
      } else if (safeLevel > 0.0 && wasMuted) {
        // 如果音量大于0，关闭静音
        await volumeController.setMute(false);
        Logger.info('音量大于0，已关闭静音');
      }

      // 获取最终的静音状态
      final isMuted = await volumeController.isMuted();

      Logger.info('音量已设置: $previousVolume -> $newVolume');
      Logger.info('静音状态: $wasMuted -> $isMuted');

      // 生成用户友好的结果消息
      String message = '';
      if (previousVolume != newVolume) {
        message =
            '系统音量已从 ${(previousVolume * 100).toStringAsFixed(0)}% 调整为 ${(newVolume * 100).toStringAsFixed(0)}%';
      } else {
        message = '系统音量保持在 ${(newVolume * 100).toStringAsFixed(0)}%';
      }

      // 添加静音状态信息
      if (isMuted) {
        message += '，系统已静音';
      } else if (wasMuted && !isMuted) {
        message += '，已取消静音';
      }

      Logger.api('音量调整结果', {
        'previousVolume': previousVolume,
        'newVolume': newVolume,
        'previousMuteState': wasMuted,
        'currentMuteState': isMuted,
        'message': message,
      });

      Logger.toolEnd('音量控制', true);

      // 清除状态消息
      statusMessage = null;

      return ToolCallResult(status: ToolCallStatus.success, content: message);
    } catch (e) {
      Logger.error('设置音量时出错: $e');
      Logger.api('音量调整错误', {'error': e.toString()}, true);
      Logger.toolEnd('音量控制', false);

      // 清除状态消息
      statusMessage = null;

      return ToolCallResult(
        status: ToolCallStatus.failure,
        content: '调整音量时出错: ${e.toString()}',
        error: e,
      );
    }
  }

  /// 处理屏幕亮度调整异常
  Future<ToolCallResult> _safelyExecuteSetBrightness(double level) async {
    try {
      return await _executeSetBrightness(level);
    } catch (e) {
      // 捕获所有可能发生的异常
      Logger.error('屏幕亮度调整发生严重错误: $e');
      Logger.api('屏幕亮度调整严重错误', {'error': e.toString(), 'level': level}, true);
      // 返回友好的错误消息而不是崩溃
      return ToolCallResult(
        status: ToolCallStatus.failure,
        content: '无法调整屏幕亮度。您的设备可能不支持此功能，或者应用缺少必要的权限。您可以尝试手动调整屏幕亮度。',
        error: e,
      );
    }
  }

  /// 执行屏幕亮度调整
  Future<ToolCallResult> _executeSetBrightness(double level) async {
    Logger.toolStart('屏幕亮度调整');
    Logger.info('目标亮度水平: $level');
    Logger.api('亮度调整请求', {'level': level});

    try {
      // 限制亮度范围在 0.0 到 1.0 之间
      final safeLevel = level.clamp(0.0, 1.0);

      if (safeLevel != level) {
        Logger.info('亮度水平已调整到安全范围: $safeLevel');
      }

      try {
        // 获取调整前的亮度
        final previousBrightness = await ScreenBrightness.instance.system;
        Logger.info('调整前的亮度: $previousBrightness');

        // 设置亮度
        await ScreenBrightness.instance.setSystemScreenBrightness(safeLevel);

        // 获取调整后的亮度
        final newBrightness = await ScreenBrightness.instance.system;
        Logger.info('亮度已设置: $previousBrightness -> $newBrightness');

        // 记录详细结果
        Logger.api('亮度调整结果', {
          'previousBrightness': previousBrightness,
          'newBrightness': newBrightness,
          'requestedLevel': level,
          'appliedLevel': safeLevel,
        });

        Logger.toolEnd('屏幕亮度调整', true);

        // 清除状态消息
        statusMessage = null;

        // 生成用户友好的结果消息
        String message = '';
        if ((previousBrightness - newBrightness).abs() > 0.01) {
          message =
              '系统屏幕亮度已从 ${(previousBrightness * 100).toStringAsFixed(0)}% 调整为 ${(newBrightness * 100).toStringAsFixed(0)}%';
        } else {
          message = '系统屏幕亮度保持在 ${(newBrightness * 100).toStringAsFixed(0)}%';
        }

        return ToolCallResult(status: ToolCallStatus.success, content: message);
      } catch (e) {
        // 处理特定的平台相关错误
        if (e.toString().contains(
          'Could not found application screen brightness',
        )) {
          Logger.error('设备不支持调整屏幕亮度功能: $e');
          Logger.api('屏幕亮度调整平台错误', {'error': e.toString()}, true);
          return ToolCallResult(
            status: ToolCallStatus.failure,
            content: '很抱歉，您的设备或平台（如Windows）不支持通过应用程序调整屏幕亮度。请尝试使用系统设置来手动调整屏幕亮度。',
            error: e,
          );
        }

        // 其他错误
        rethrow;
      }
    } catch (e) {
      Logger.error('设置屏幕亮度时出错: $e');
      Logger.api('亮度调整错误', {'error': e.toString()}, true);
      Logger.toolEnd('屏幕亮度调整', false);

      // 清除状态消息
      statusMessage = null;

      return ToolCallResult(
        status: ToolCallStatus.failure,
        content: '调整屏幕亮度时出错: ${e.toString()}',
        error: e,
      );
    }
  }

  /// 处理工具调用时优化错误处理
  Future<
    ({
      List<Map<String, dynamic>> messages,
      bool firstChunkYielded,
      StreamController<String> controller,
    })
  >
  _handleToolCall({
    required List<Map<String, dynamic>> baseMessages,
    required String toolId,
    required String toolName,
    required String arguments,
    required bool firstChunkYielded,
  }) async {
    final controller = StreamController<String>();

    try {
      // 解析参数
      Map<String, dynamic> parsedArgs;
      try {
        parsedArgs = jsonDecode(arguments);
      } catch (e) {
        // 尝试修复损坏的JSON
        Logger.debug('JSON参数解析失败，尝试修复: $e');
        final fixedJson = arguments
            .replaceAll(RegExp(r',\s*}'), '}')
            .replaceAll(RegExp(r',\s*,'), ',')
            .replaceAll(RegExp(r'{\s*,'), '{')
            .replaceAll(RegExp(r'\s*'), '');
        parsedArgs = jsonDecode(fixedJson);
      }

      // 创建一个新的消息列表，避免修改原始列表
      final messages = List<Map<String, dynamic>>.from(baseMessages);

      if (toolName == 'bing_search') {
        // 执行搜索
        final searchResult = await _executeBingSearch(
          parsedArgs['query'],
          count: parsedArgs['count'] ?? 3,
        );

        // 准备助手消息
        final assistantMessage = <String, dynamic>{
          'role': 'assistant',
          'content': null,
        };

        // 添加工具调用信息
        assistantMessage['tool_calls'] = <Map<String, dynamic>>[
          <String, dynamic>{
            'id': toolId,
            'type': 'function',
            'function': <String, String>{
              'name': toolName,
              'arguments': arguments,
            },
          },
        ];

        // 添加助手消息
        messages.add(assistantMessage);

        // 添加工具结果消息
        messages.add({
          'role': 'tool',
          'tool_call_id': toolId,
          'content': searchResult.content,
        });

        // 记录完整的消息流
        Logger.stream('搜索工具调用完成，工具ID: $toolId');
        Logger.stream('搜索结果: ${searchResult.content}');
      } else if (toolName == 'set_volume') {
        // 解析音量级别
        final level = double.tryParse(parsedArgs['level'].toString()) ?? 0.5;

        // 执行音量调整
        final volumeResult = await _executeSetVolume(level);

        // 准备助手消息，注意这里不要将content设为空字符串
        final assistantMessage = <String, dynamic>{
          'role': 'assistant',
          'content': null, // 使用null而不是空字符串
          'tool_calls': <Map<String, dynamic>>[
            <String, dynamic>{
              'id': toolId,
              'type': 'function',
              'function': <String, String>{
                'name': toolName,
                'arguments': arguments,
              },
            },
          ],
        };

        // 添加助手消息
        messages.add(assistantMessage);

        // 添加工具结果消息
        messages.add({
          'role': 'tool',
          'tool_call_id': toolId,
          'content': volumeResult.content,
        });

        // 添加一个临时助手消息来确保模型看到工具结果
        messages.add({'role': 'assistant', 'content': volumeResult.content});

        // 记录完整的消息流
        Logger.stream('音量工具调用完成，工具ID: $toolId');
        Logger.stream('音量调整结果: ${volumeResult.content}');
      } else if (toolName == 'set_brightness') {
        // 解析亮度级别
        final level = double.tryParse(parsedArgs['level'].toString()) ?? 0.5;

        // 执行亮度调整 - 使用安全版本的方法
        final brightnessResult = await _safelyExecuteSetBrightness(level);

        // 准备助手消息，注意这里不要将content设为空字符串
        final assistantMessage = <String, dynamic>{
          'role': 'assistant',
          'content': null, // 使用null而不是空字符串
          'tool_calls': <Map<String, dynamic>>[
            <String, dynamic>{
              'id': toolId,
              'type': 'function',
              'function': <String, String>{
                'name': toolName,
                'arguments': arguments,
              },
            },
          ],
        };

        // 添加助手消息
        messages.add(assistantMessage);

        // 添加工具结果消息
        messages.add({
          'role': 'tool',
          'tool_call_id': toolId,
          'content': brightnessResult.content,
        });

        // 添加一个临时助手消息来确保模型看到工具结果
        messages.add({
          'role': 'assistant',
          'content':
              brightnessResult.isSuccess
                  ? brightnessResult.content
                  : brightnessResult.content,
        });

        // 记录完整的消息流
        Logger.stream('亮度工具调用完成，工具ID: $toolId');
        Logger.stream('亮度调整结果: ${brightnessResult.content}');
      } else {
        // 未知工具处理
        Logger.error('未知工具: $toolName');

        // 添加助手消息
        messages.add(<String, dynamic>{
          'role': 'assistant',
          'content': '',
          'tool_calls': <Map<String, dynamic>>[
            <String, dynamic>{
              'id': toolId,
              'type': 'function',
              'function': <String, String>{
                'name': toolName,
                'arguments': arguments,
              },
            },
          ],
        });

        // 添加工具结果
        messages.add({
          'role': 'tool',
          'tool_call_id': toolId,
          'content': '工具调用成功，但该工具未实现具体功能。',
        });
      }

      return (
        messages: messages,
        firstChunkYielded: firstChunkYielded,
        controller: controller,
      );
    } catch (e) {
      // 处理工具调用过程中的错误
      Logger.error('工具调用处理错误: $e');
      controller.add('执行操作时遇到了问题，请稍后再试。');

      // 创建一个带有错误信息的消息列表
      final messages = List<Map<String, dynamic>>.from(baseMessages);
      messages.add({'role': 'assistant', 'content': '抱歉，执行操作时出现了技术问题: $e'});

      return (
        messages: messages,
        firstChunkYielded: true,
        controller: controller,
      );
    }
  }

  /// 发送继续请求
  Future<void> _sendContinueRequest({
    required String sessionId,
    required Uri url,
    required List<Map<String, dynamic>> messages,
    required http.Request originalRequest,
    required StreamController<String> controller,
    required bool firstChunkYielded,
  }) async {
    final continuationId = '$sessionId-continuation';
    Logger.startStreamSession(continuationId);

    try {
      // 准备请求体
      final continueBody = {
        'messages': messages,
        'stream': true,
        'temperature': 0.7,
        'max_tokens': 4000,
        'top_p': 0.95,
        'frequency_penalty': 0,
        'presence_penalty': 0,
        'tools': _buildTools(),
        'tool_choice': 'auto',
      };

      // 发送请求
      Logger.stream('继续请求，消息数: ${messages.length}', sessionId: continuationId);
      Logger.api('发送继续请求', continueBody);

      final continueRequest = http.Request('POST', url);
      continueRequest.headers.addAll(originalRequest.headers);
      continueRequest.body = jsonEncode(continueBody);

      final continueResponse = await _client.send(continueRequest);
      Logger.stream(
        '继续请求状态: ${continueResponse.statusCode}',
        sessionId: continuationId,
      );

      // 处理响应
      if (continueResponse.statusCode == 200) {
        var yieldedFirstChunk = firstChunkYielded;
        var continueContent = StringBuffer();

        await for (final continueLine in continueResponse.stream
            .transform(utf8.decoder)
            .transform(const LineSplitter())) {
          if (_disposed) break;

          // 累积而不是每行输出
          Logger.stream(continueLine, sessionId: continuationId);

          if (continueLine.startsWith('data: ')) {
            final continueData = continueLine.substring(6).trim();
            if (continueData == '[DONE]') {
              Logger.stream('接收到[DONE]标记，流结束', sessionId: continuationId);
              break;
            }
            if (continueData.isEmpty) continue;

            try {
              final continueJson = jsonDecode(continueData);
              final deltaContent =
                  continueJson['choices']?[0]?['delta']?['content'];

              if (deltaContent != null && deltaContent.isNotEmpty) {
                if (!yieldedFirstChunk) {
                  Logger.stream('产生第一块内容...', sessionId: continuationId);
                  yieldedFirstChunk = true;
                }
                continueContent.write(deltaContent);
                controller.add(deltaContent);
              }

              // 检查是否有工具调用
              final deltaTool =
                  continueJson['choices']?[0]?['delta']?['tool_calls'];
              if (deltaTool != null && deltaTool.isNotEmpty) {
                Logger.stream(
                  '检测到继续请求中的工具调用: $deltaTool',
                  sessionId: continuationId,
                );
                // 记录完整的工具调用内容
                Logger.api('工具调用内容', deltaTool);
              }

              // 检查完成原因
              final finishReason =
                  continueJson['choices']?[0]?['finish_reason'];
              if (finishReason != null) {
                Logger.stream(
                  '检测到完成原因: $finishReason',
                  sessionId: continuationId,
                );
              }
            } catch (e) {
              Logger.stream('处理继续响应错误: $e', sessionId: continuationId);
              // 不中断流，尝试处理下一行
            }
          }
        }

        // 记录完整的响应内容
        if (continueContent.isNotEmpty) {
          Logger.api('继续请求完整响应', continueContent.toString());
        }

        // 输出会话结束信息
        Logger.endStreamSession(continuationId);
      } else {
        // 请求失败
        final errorBody = await continueResponse.stream.bytesToString();
        final errorMessage =
            '继续请求失败: ${continueResponse.statusCode}, $errorBody';
        Logger.error(errorMessage);
        Logger.api('继续请求错误', errorBody, true);
        Logger.endStreamSession(
          continuationId,
          isError: true,
          errorDetails: errorMessage,
        );
        throw Exception(errorMessage);
      }
    } catch (e) {
      Logger.error('发送继续请求错误: $e');
      Logger.endStreamSession(
        continuationId,
        isError: true,
        errorDetails: e.toString(),
      );
      controller.addError(LlmFailureException('获取后续响应失败: $e'));
    }
  }

  @override
  Stream<String> generateStream(
    String prompt, {
    Iterable<Attachment> attachments = const [],
  }) {
    if (_disposed) return const Stream.empty();

    // 创建流控制器
    final controller = StreamController<String>();
    // 创建会话ID
    final sessionId = 'stream-${DateTime.now().millisecondsSinceEpoch}';

    // 开始处理
    () async {
      try {
        // 重置状态消息
        statusMessage = null;

        // 标记流开始
        Logger.startStreamSession(sessionId);

        // 构建初始消息列表
        final initialMessages =
            _history
                .map(
                  (msg) => {
                    'role': msg.origin.isUser ? 'user' : 'assistant',
                    'content': msg.text ?? '',
                  },
                )
                .toList();

        initialMessages.add({'role': 'user', 'content': prompt});

        // 构建初始请求
        final url = _apiUrl;
        final initialBody = {
          'messages': initialMessages,
          'stream': true,
          'temperature': 0.7,
          'max_tokens': 4000,
          'top_p': 0.95,
          'frequency_penalty': 0,
          'presence_penalty': 0,
          'tools': _buildTools(),
          'tool_choice': 'auto',
        };

        Logger.info('处理用户请求: "$prompt"');
        Logger.debug('请求URL: $url');
        Logger.api('发送请求', initialBody);

        // 发送初始请求
        final request = http.Request('POST', url);
        request.headers['api-key'] = apiKey;
        request.headers['Content-Type'] = 'application/json';
        request.headers['Accept'] = 'text/event-stream';
        request.headers['Cache-Control'] = 'no-cache';
        request.body = jsonEncode(initialBody);

        http.StreamedResponse response;
        try {
          Logger.milestone('发送请求...');
          response = await _client
              .send(request)
              .timeout(const Duration(seconds: 120));
          Logger.milestone('收到响应，状态码: ${response.statusCode}');

          if (_disposed) {
            if (!controller.isClosed) controller.close();
            Logger.endStreamSession(
              sessionId,
              isError: true,
              errorDetails: '处理过程被中断',
            );
            return;
          }

          if (response.statusCode != 200) {
            final responseBody = await response.stream.bytesToString();
            Logger.error('错误响应体: $responseBody');
            Logger.api('请求错误响应', responseBody, true);
            String errorMessage = 'Unknown error';
            try {
              final errorJson = jsonDecode(responseBody);
              errorMessage = errorJson['error']?['message'] ?? responseBody;
            } catch (_) {
              errorMessage = responseBody;
            }

            Logger.endStreamSession(
              sessionId,
              isError: true,
              errorDetails: errorMessage,
            );
            controller.addError(
              LlmFailureException(
                'API请求失败: ${response.statusCode}\n$errorMessage',
              ),
            );
            return;
          }

          String toolName = '';
          String toolId = '';
          String argumentsBuffer = '';
          bool isToolCall = false;
          bool firstChunkYielded = false;
          bool hasToolCallCompleted = false;
          int lineCounter = 0;

          Logger.milestone('开始处理流...');
          await for (final line in response.stream
              .transform(utf8.decoder)
              .transform(const LineSplitter())) {
            if (_disposed) break;

            lineCounter++;
            if (lineCounter % 20 == 0) {
              Logger.milestone('已处理 $lineCounter 行数据');
            }

            // 仅收集内容，但不输出每行日志
            Logger.stream(line, sessionId: sessionId);

            if (line.startsWith('data: ')) {
              final data = line.substring(6).trim();
              if (data == '[DONE]') {
                Logger.milestone('流结束为[DONE]');

                // 检查是否有未完成的工具调用
                if (isToolCall &&
                    toolName.isNotEmpty &&
                    argumentsBuffer.isNotEmpty &&
                    toolId.isNotEmpty) {
                  Logger.info('在流结束时发现未完成的工具调用: $toolName');
                  try {
                    // 处理工具调用
                    final result = await _handleToolCall(
                      baseMessages: initialMessages,
                      toolId: toolId,
                      toolName: toolName,
                      arguments: argumentsBuffer,
                      firstChunkYielded: firstChunkYielded,
                    );

                    // 更新状态
                    firstChunkYielded = result.firstChunkYielded;

                    // 清除状态消息
                    statusMessage = null;

                    // 发送继续请求
                    await _sendContinueRequest(
                      sessionId: sessionId,
                      url: url,
                      messages: result.messages,
                      originalRequest: request,
                      controller: controller,
                      firstChunkYielded: firstChunkYielded,
                    );
                  } catch (e) {
                    Logger.error('处理工具调用错误: $e');
                    controller.add('\n\n抱歉，处理操作时出现了技术问题，请重试您的请求。');
                  }
                }

                break;
              }

              if (data.isEmpty) continue;

              try {
                final json = jsonDecode(data);

                if (json['choices'] == null || json['choices'].isEmpty) {
                  continue;
                }

                final delta = json['choices'][0]['delta'];
                if (delta == null) {
                  continue;
                }

                // 检查是否有工具调用
                final deltaTool = delta['tool_calls'];
                if (deltaTool != null && deltaTool.isNotEmpty) {
                  isToolCall = true;
                  final toolCall = deltaTool[0];

                  // 获取工具ID
                  if (toolCall['id'] != null && toolId.isEmpty) {
                    toolId = toolCall['id'];
                    Logger.debug('工具ID: $toolId');
                  }

                  // 获取工具名称
                  if (toolCall['function']?['name'] != null &&
                      toolName.isEmpty) {
                    toolName = toolCall['function']['name'];
                    Logger.info('检测到工具调用: $toolName');
                    Logger.api('工具调用开始', {'name': toolName, 'id': toolId});

                    // 设置状态消息（但不添加到聊天历史）
                    if (toolName == 'set_volume' && !firstChunkYielded) {
                      statusMessage = '正在调整系统音量...';
                      firstChunkYielded = true;
                    } else if (toolName == 'set_brightness' &&
                        !firstChunkYielded) {
                      statusMessage = '正在调整屏幕亮度...';
                      firstChunkYielded = true;
                    } else if (toolName == 'bing_search' &&
                        !firstChunkYielded) {
                      statusMessage = '正在搜索信息...';
                      firstChunkYielded = true;
                    }
                  }

                  // 累积参数
                  if (toolCall['function']?['arguments'] != null) {
                    argumentsBuffer += toolCall['function']['arguments'];
                    Logger.stream('更新参数缓冲区: $argumentsBuffer');

                    // 当参数累积到一定程度时打印预览
                    if (argumentsBuffer.length > 50 &&
                        argumentsBuffer.endsWith("}")) {
                      Logger.api('工具调用参数', argumentsBuffer);
                    }
                  }

                  // 检查工具调用是否完成
                  final finishReason = json['choices'][0]['finish_reason'];

                  if (finishReason == 'tool_calls' &&
                      hasToolCallCompleted == false) {
                    Logger.milestone('工具调用完成，准备执行: $toolName');
                    hasToolCallCompleted = true;

                    // 记录完整参数
                    Logger.api('工具调用完整参数', {
                      'name': toolName,
                      'id': toolId,
                      'arguments': argumentsBuffer,
                    });

                    try {
                      if (toolName.isNotEmpty && argumentsBuffer.isNotEmpty) {
                        // 处理工具调用
                        final result = await _handleToolCall(
                          baseMessages: initialMessages,
                          toolId: toolId,
                          toolName: toolName,
                          arguments: argumentsBuffer,
                          firstChunkYielded: firstChunkYielded,
                        );

                        // 更新状态
                        firstChunkYielded = result.firstChunkYielded;

                        // 清除状态消息
                        statusMessage = null;

                        // 发送继续请求
                        await _sendContinueRequest(
                          sessionId: sessionId,
                          url: url,
                          messages: result.messages,
                          originalRequest: request,
                          controller: controller,
                          firstChunkYielded: firstChunkYielded,
                        );
                      }
                    } catch (e) {
                      Logger.error('处理工具调用错误: $e');
                      Logger.api('工具调用错误', {
                        'name': toolName,
                        'error': e.toString(),
                      }, true);
                      controller.add('\n\n抱歉，执行操作时出现了问题: $e');
                      break;
                    }

                    continue;
                  }
                  continue;
                }

                // 处理普通响应
                if (!isToolCall && delta['content'] != null) {
                  final content = delta['content'];
                  if (content.isNotEmpty) {
                    if (!firstChunkYielded) {
                      Logger.milestone('开始生成回复...');
                      firstChunkYielded = true;
                    }
                    controller.add(content);
                  }
                }
              } catch (e) {
                Logger.error('处理响应错误: $e');
                Logger.debug('问题行: $line');
                // 继续处理下一行，不中断流
                continue;
              }
            }
          }
        } on TimeoutException catch (e) {
          Logger.error('请求超时: $e');
          Logger.endStreamSession(
            sessionId,
            isError: true,
            errorDetails: '请求超时: $e',
          );
          if (!_disposed && !controller.isClosed) {
            controller.addError(LlmFailureException('API请求超时: $e'));
          }
        } catch (e) {
          Logger.error('意外错误: $e');
          Logger.endStreamSession(
            sessionId,
            isError: true,
            errorDetails: '意外错误: $e',
          );
          if (!_disposed && !controller.isClosed) {
            controller.add('\n\n抱歉，我遇到了技术问题，无法完成您的请求。请重试。');
            controller.addError(LlmFailureException('生成响应失败: $e'));
          }
        } finally {
          // 确保控制器在操作完成时关闭
          if (!controller.isClosed) {
            await controller.close();
          }
        }
      } catch (e) {
        Logger.error('生成流总体错误: $e');
        Logger.endStreamSession(
          sessionId,
          isError: true,
          errorDetails: '生成流总体错误: $e',
        );

        // 确保控制器在出现错误时也关闭
        if (!controller.isClosed) {
          controller.addError(LlmFailureException('生成流程出现致命错误: $e'));
          await controller.close();
        }
      }

      // 清除状态消息
      statusMessage = null;
    }();

    // 返回控制器流
    return controller.stream;
  }

  @override
  Stream<String> sendMessageStream(
    String prompt, {
    Iterable<Attachment> attachments = const [],
  }) {
    if (_disposed) return const Stream.empty();

    // 创建一个流控制器来管理响应
    final controller = StreamController<String>();
    _currentController = controller; // 保存当前控制器引用
    _resetCancelState(); // 重置取消状态

    // 异步处理响应
    () async {
      try {
        // 重置状态消息
        statusMessage = null;

        final userMessage = ChatMessage.user(prompt, attachments);
        final llmMessage = ChatMessage.llm();
        _history.addAll([userMessage, llmMessage]);
        notifyListeners(); // 在添加用户消息后立即通知UI更新

        Logger.info('处理用户提问: "$prompt"');

        // 启动generateStream并将结果流式传输到控制器
        generateStream(prompt, attachments: attachments).listen(
          (chunk) {
            if (_requestCancelled) return; // 检查是否已取消

            if (!_disposed && !controller.isClosed) {
              // 更新消息
              llmMessage.append(chunk);
              notifyListeners();

              // 将块传递到输出流
              controller.add(chunk);
            }
          },
          onError: (error) {
            // 清除状态消息
            statusMessage = null;

            if (!_disposed && !controller.isClosed) {
              // 显示友好的错误消息
              final errorMessage =
                  error is LlmFailureException
                      ? error.toString()
                      : '抱歉，发生了技术问题，请稍后重试。';

              // 显示错误
              llmMessage.append('\n\n$errorMessage');
              notifyListeners();

              // 将错误传递到控制器
              controller.addError(error);
            }
          },
          onDone: () {
            // 清除状态消息
            statusMessage = null;

            if (llmMessage.text?.isEmpty ?? true) {
              llmMessage.append('抱歉，我无法处理您的请求。请稍后再试。');
              notifyListeners();
            }

            // 完成控制器，但仅在它仍然打开时
            if (!controller.isClosed) controller.close();
            _currentController = null; // 清除当前控制器引用
          },
        );
      } catch (e) {
        // 清除状态消息
        statusMessage = null;

        if (!_disposed && !controller.isClosed) {
          // 在LLM消息框中显示错误消息
          final llmMessage = _history.last;
          llmMessage.append('\n\n抱歉，我无法处理您的请求: ${e.toString()}');
          notifyListeners();

          // 记录错误
          Logger.error('发送消息流错误: $e');

          // 将错误传递到控制器
          controller.addError(e);
          controller.close();
          _currentController = null; // 清除当前控制器引用
        }
      }
    }();

    // 返回流
    return controller.stream;
  }

  /// 获取历史记录
  @override
  List<ChatMessage> get history => List.unmodifiable(_history);

  /// 设置历史记录
  @override
  set history(Iterable<ChatMessage> messages) {
    _history.clear();
    _history.addAll(messages);
    notifyListeners();
  }

  /// 重新初始化语音服务
  /// 在权限变更后调用以确保语音识别正常工作
  Future<bool> reinitializeSpeechService() async {
    if (speechRegion == null || speechApiKey == null) {
      debugPrint('语音服务配置信息不完整');
      return false;
    }

    try {
      // 更新语音识别器的配置
      final recognizer = AzureSpeechRecognizer.instance;
      recognizer.updateConfig(region: speechRegion!, apiKey: speechApiKey!);

      // 初始化语音识别器
      final success = await recognizer.initialize();
      debugPrint('语音服务重新初始化${success ? '成功' : '失败'}');
      return success;
    } catch (e) {
      debugPrint('语音服务重新初始化失败: $e');
      return false;
    }
  }
}
