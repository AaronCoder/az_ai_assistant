// Copyright 2024 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import '../main.dart' show prefs; // 导入全局 prefs

/// 语音状态
enum SpeechState {
  /// 未初始化
  uninitialized,

  /// 已初始化但未开始
  idle,

  /// 录音中
  recording,

  /// 处理中
  processing,

  /// 等待chatbot响应中
  waitingForResponse,

  /// 错误状态
  error,
}

/// Azure语音识别器，使用单例模式确保全局只有一个语音服务实例
class AzureSpeechRecognizer with WidgetsBindingObserver {
  /// 私有构造函数
  AzureSpeechRecognizer._() {
    _loadConfig();
    _setupEventChannel();
    // 注册应用生命周期观察者
    WidgetsBinding.instance.addObserver(this);
    debugPrint('AzureSpeechRecognizer: 单例创建');
  }

  /// 全局单例实例
  static final AzureSpeechRecognizer instance = AzureSpeechRecognizer._();

  // 配置信息
  String _region = '';
  String _apiKey = '';
  String _language = 'zh-CN';

  // 当前状态
  SpeechState _state = SpeechState.uninitialized;
  SpeechState get state => _state;

  // 状态锁定标志，防止原生平台事件意外修改状态
  bool _stateLocked = false;

  // 当前振幅 (模拟值，原生平台目前不提供实时振幅)
  double _currentAmplitude = -160.0;
  double get currentAmplitude => _currentAmplitude;

  // 通信通道
  static const MethodChannel _methodChannel = MethodChannel(
    'azure_speech_recognition',
  );
  static const EventChannel _eventChannel = EventChannel(
    'azure_speech_recognition_events',
  );

  // 事件流订阅
  StreamSubscription? _eventSubscription;

  // 振幅模拟定时器
  Timer? _amplitudeSimulator;

  // 回调函数
  Function(String)? onSpeechRecognized;
  Function(String)? onRecognizingResult;
  Function()? onSilenceDetected;
  Function()? onRecordingStarted;
  Function()? onRecordingStopped;
  Function()? onProcessingStarted;
  Function()? onProcessingFinished;

  // 状态变化通知
  final StreamController<SpeechState> _stateController =
      StreamController<SpeechState>.broadcast();
  Stream<SpeechState> get onStateChanged => _stateController.stream;

  // 应用是否在前台
  bool _isAppInForeground = true;

  // 监听应用生命周期变化
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        debugPrint('AzureSpeechRecognizer: 应用恢复到前台');
        _isAppInForeground = true;
        // 如果之前在录音，则重新初始化语音服务
        if (_state == SpeechState.recording || _state == SpeechState.error) {
          debugPrint('AzureSpeechRecognizer: 恢复前台时，强制重新初始化语音服务');
          forceReinitialize();
        }
        break;
      case AppLifecycleState.inactive:
      case AppLifecycleState.paused:
        debugPrint('AzureSpeechRecognizer: 应用进入后台');
        _isAppInForeground = false;
        // 暂停任何正在进行的语音识别
        if (_state == SpeechState.recording) {
          debugPrint('AzureSpeechRecognizer: 进入后台时暂停语音识别');
          stopListening();
        }
        break;
      case AppLifecycleState.detached:
        debugPrint('AzureSpeechRecognizer: 应用分离');
        _isAppInForeground = false;
        dispose();
        break;
      default:
        break;
    }
  }

  /// 从共享偏好设置加载配置
  void _loadConfig() {
    _region = prefs.getString('azure_speech_region') ?? '';
    _apiKey = prefs.getString('azure_speech_api_key') ?? '';
    debugPrint('AzureSpeechRecognizer: 加载配置完成');
  }

  /// 设置事件通道监听
  void _setupEventChannel() {
    _eventSubscription = _eventChannel.receiveBroadcastStream().listen(
      (dynamic event) {
        if (event is Map) {
          final eventType = event['eventType'] as String?;

          switch (eventType) {
            case 'recognizingStarted':
              _updateState(SpeechState.recording);
              _startAmplitudeSimulation(); // 开始模拟振幅
              onRecordingStarted?.call();
              break;

            case 'recognizing':
              // 识别过程中的临时结果，用于UI实时显示
              final text = event['text'] as String? ?? '';
              debugPrint('AzureSpeechRecognizer: 识别中: "$text"');
              onRecognizingResult?.call(text);
              break;

            case 'recognized':
              if (event['status'] == 'success') {
                final text = event['text'] as String? ?? '';
                debugPrint('AzureSpeechRecognizer: 识别结果: "$text"');
                _processSpeechResult(text);
              }
              break;

            case 'sessionStopped':
              _stopAmplitudeSimulation(); // 停止模拟振幅

              // 如果状态已锁定，不改变状态
              if (_stateLocked) {
                debugPrint('AzureSpeechRecognizer: 会话停止事件，但状态已锁定，不改变状态');
              }
              // 如果当前是waitingForResponse状态，则不改变状态
              else if (_state == SpeechState.waitingForResponse) {
                debugPrint('AzureSpeechRecognizer: 会话停止事件，但保持等待AI响应状态不变');
              } else {
                _updateState(SpeechState.idle);
              }

              onRecordingStopped?.call();
              onProcessingFinished?.call();
              break;

            case 'canceled':
              _stopAmplitudeSimulation(); // 停止模拟振幅
              final reason = event['reason'] as String? ?? '';
              final errorDetails = event['errorDetails'] as String? ?? '';
              debugPrint(
                'AzureSpeechRecognizer: 取消事件 - $reason: $errorDetails',
              );
              _updateState(SpeechState.error);
              onRecordingStopped?.call();
              onProcessingFinished?.call();
              break;

            case 'permissionNeeded':
              debugPrint('AzureSpeechRecognizer: 需要麦克风权限');
              _updateState(SpeechState.error);
              break;
          }
        }
      },
      onError: (dynamic error) {
        debugPrint('AzureSpeechRecognizer: 事件通道错误: $error');
        _updateState(SpeechState.error);
      },
    );
  }

  /// 开始模拟振幅变化，用于UI显示
  void _startAmplitudeSimulation() {
    _stopAmplitudeSimulation(); // 先停止已有的模拟

    // 重置初始振幅
    _currentAmplitude = -80.0;

    // 创建定时器模拟振幅变化
    _amplitudeSimulator = Timer.periodic(Duration(milliseconds: 100), (timer) {
      if (_state != SpeechState.recording) {
        _stopAmplitudeSimulation();
        return;
      }

      // 模拟随机振幅变化
      final random = DateTime.now().millisecondsSinceEpoch % 100 / 100;
      _currentAmplitude = -80.0 + (random * 45); // 在-80到-35之间变化

      // 限制在合理范围
      if (_currentAmplitude < -100) _currentAmplitude = -100;
      if (_currentAmplitude > 0) _currentAmplitude = 0;
    });
  }

  /// 停止振幅模拟
  void _stopAmplitudeSimulation() {
    _amplitudeSimulator?.cancel();
    _amplitudeSimulator = null;
    _currentAmplitude = -160.0; // 重置为静音状态
  }

  /// 更新配置
  void updateConfig({String? region, String? apiKey, String? language}) {
    if (region != null) _region = region;
    if (apiKey != null) _apiKey = apiKey;
    if (language != null) _language = language;
    debugPrint('AzureSpeechRecognizer: 配置已更新');
  }

  /// 初始化语音识别
  Future<bool> initialize() async {
    // 如果已经初始化，直接返回成功
    if (_state != SpeechState.uninitialized) {
      debugPrint('AzureSpeechRecognizer: 已经初始化，无需重复初始化');
      return true;
    }

    try {
      // 检查是否配置了API密钥和区域
      if (_apiKey.isEmpty || _region.isEmpty) {
        debugPrint('AzureSpeechRecognizer: API密钥或区域未配置');
        return false;
      }

      // 检查麦克风权限
      final hasPermission =
          await _methodChannel.invokeMethod<bool>(
            'checkMicrophonePermission',
          ) ??
          false;

      if (!hasPermission) {
        debugPrint('AzureSpeechRecognizer: 没有麦克风权限');
        _updateState(SpeechState.error);
        return false;
      }

      // 初始化原生插件
      final result =
          await _methodChannel.invokeMethod<bool>('initialize', {
            'subscriptionKey': _apiKey,
            'region': _region,
            'language': _language,
          }) ??
          false;

      if (result) {
        _updateState(SpeechState.idle);
        debugPrint('AzureSpeechRecognizer: 初始化成功');
        return true;
      } else {
        debugPrint('AzureSpeechRecognizer: 初始化失败');
        _updateState(SpeechState.error);
        return false;
      }
    } catch (e) {
      debugPrint('AzureSpeechRecognizer: 初始化异常: $e');
      _updateState(SpeechState.error);
      return false;
    }
  }

  /// 强制重新初始化
  Future<bool> forceReinitialize() async {
    debugPrint('AzureSpeechRecognizer: 强制重新初始化');

    // 确保停止当前识别
    await stopListening();

    try {
      // 调用原生插件的强制重新初始化方法
      final result =
          await _methodChannel.invokeMethod<bool>('forceReinitialize') ?? false;

      if (result) {
        _updateState(SpeechState.idle);
        debugPrint('AzureSpeechRecognizer: 强制重新初始化成功');
        return true;
      } else {
        debugPrint('AzureSpeechRecognizer: 强制重新初始化失败');
        _updateState(SpeechState.error);
        return false;
      }
    } catch (e) {
      debugPrint('AzureSpeechRecognizer: 强制重新初始化异常: $e');
      // 出现异常时尝试完全初始化
      _updateState(SpeechState.uninitialized);
      return initialize();
    }
  }

  /// 开始语音识别
  Future<bool> startListening() async {
    // 如果应用不在前台，不允许开始语音识别
    if (!_isAppInForeground) {
      debugPrint('AzureSpeechRecognizer: 应用不在前台，无法开始语音识别');
      return false;
    }

    // 如果当前不是闲置状态，先停止
    if (_state != SpeechState.idle) {
      debugPrint('AzureSpeechRecognizer: 当前状态不是闲置状态，先停止当前活动');
      await stopListening();
      // 给系统一些时间稳定
      await Future.delayed(Duration(milliseconds: 300));
    }

    // 确保初始化成功
    if (_state == SpeechState.uninitialized) {
      final success = await initialize();
      if (!success) return false;
    }

    // 如果处于错误状态，尝试强制重新初始化
    if (_state == SpeechState.error) {
      final success = await forceReinitialize();
      if (!success) return false;
    }

    try {
      // 调用原生方法开始连续识别
      final result =
          await _methodChannel.invokeMethod<bool>(
            'startContinuousRecognition',
          ) ??
          false;

      if (!result) {
        debugPrint('AzureSpeechRecognizer: 启动语音识别失败');
        return false;
      }

      // 状态更新会在事件通道收到recognizingStarted事件时完成
      debugPrint('AzureSpeechRecognizer: 已发送开始识别请求');
      return true;
    } catch (e) {
      debugPrint('AzureSpeechRecognizer: 开始语音识别异常: $e');
      _updateState(SpeechState.error);
      return false;
    }
  }

  /// 停止语音识别
  Future<void> stopListening() async {
    // 如果未在录音，则不执行任何操作
    if (_state != SpeechState.recording && _state != SpeechState.processing) {
      debugPrint('AzureSpeechRecognizer: 当前未在录音，无需停止');
      return;
    }

    _updateState(SpeechState.processing);
    onProcessingStarted?.call();

    try {
      // 调用原生方法停止连续识别
      await _methodChannel.invokeMethod<bool>('stopContinuousRecognition');
      debugPrint('AzureSpeechRecognizer: 已发送停止识别请求');

      // 状态更新会在事件通道收到sessionStopped事件时完成
    } catch (e) {
      debugPrint('AzureSpeechRecognizer: 停止语音识别异常: $e');
      _updateState(SpeechState.idle);
      onProcessingFinished?.call();
    }
  }

  /// 更新状态并发送通知
  void _updateState(SpeechState newState) {
    // 如果状态锁定且尝试从waitingForResponse变为其他状态，则忽略此次状态更新
    if (_stateLocked &&
        _state == SpeechState.waitingForResponse &&
        newState != SpeechState.waitingForResponse) {
      debugPrint('AzureSpeechRecognizer: 状态已锁定，忽略从 $_state 到 $newState 的状态变化');
      return;
    }

    if (_state == newState) return;

    debugPrint('AzureSpeechRecognizer: 状态变化 $_state -> $newState');
    _state = newState;
    _stateController.add(newState);
  }

  /// 释放资源
  Future<void> dispose() async {
    await stopListening();
    _stopAmplitudeSimulation();

    try {
      // 取消事件订阅
      await _eventSubscription?.cancel();

      // 调用原生方法释放资源
      await _methodChannel.invokeMethod<bool>('dispose');

      // 关闭控制器
      await _stateController.close();

      // 取消应用生命周期观察
      WidgetsBinding.instance.removeObserver(this);

      debugPrint('AzureSpeechRecognizer: 资源已释放');
    } catch (e) {
      debugPrint('AzureSpeechRecognizer: 释放资源时出错: $e');
    }

    _updateState(SpeechState.uninitialized);
  }

  /// 设置等待AI响应状态
  void setWaitingForResponseState() {
    _updateState(SpeechState.waitingForResponse);
    // 锁定状态，防止原生平台事件意外修改状态
    _stateLocked = true;
    debugPrint('AzureSpeechRecognizer: 设置为等待AI响应状态，并锁定状态');
  }

  /// 设置空闲状态
  void setIdleState() {
    if (_state != SpeechState.idle &&
        _state != SpeechState.recording &&
        _state != SpeechState.waitingForResponse) {
      // 如果当前是等待响应状态，记录详细日志
      if (_state == SpeechState.waitingForResponse) {
        debugPrint('AzureSpeechRecognizer: 从等待AI响应状态恢复为空闲状态');
      }
      _updateState(SpeechState.idle);
      debugPrint('AzureSpeechRecognizer: 设置为空闲状态');
    } else if (_state == SpeechState.waitingForResponse) {
      debugPrint('AzureSpeechRecognizer: 当前处于等待AI响应状态，暂时不恢复为空闲状态');
    }
  }

  /// 强制设置为空闲状态，无视当前状态检查
  /// 仅在确认AI已完全响应结束时使用
  void forceSetIdleState() {
    // 解除状态锁定
    _stateLocked = false;

    if (_state == SpeechState.waitingForResponse) {
      debugPrint('AzureSpeechRecognizer: 强制从等待AI响应状态恢复为空闲状态，并解除状态锁定');
      _updateState(SpeechState.idle);
    } else {
      debugPrint(
        'AzureSpeechRecognizer: forceSetIdleState被调用时状态为: $_state，无需强制重置，已解除状态锁定',
      );
    }
  }

  // 处理语音识别结果回调
  void _processSpeechResult(String text) {
    // 如果当前处于等待AI响应状态，不处理语音输入结果
    if (_state == SpeechState.waitingForResponse) {
      debugPrint('AzureSpeechRecognizer: 当前处于等待AI响应状态，忽略语音识别结果: "$text"');
      return;
    }

    // 调用用户设置的回调
    if (text.isNotEmpty && onSpeechRecognized != null) {
      onSpeechRecognized!(text);
    }
  }
}
