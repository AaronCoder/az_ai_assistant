// Copyright 2024 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'package:flutter/material.dart';
import 'package:flutter_ai_toolkit/flutter_ai_toolkit.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:permission_handler/permission_handler.dart';

import 'dark_style.dart';
import 'api_key_page.dart';
import 'llm_provider/azure_function_provider.dart';
import 'custom_views/custom_llm_chat_view.dart';
import 'custom_views/custom_chat_style.dart';
import 'config/api_config_manager.dart';
import 'speech/azure_speech_recognizer.dart';

// 声明配置键，用于优先使用语音输入
const String kPreferVoiceInput = 'prefer_voice_input';

late SharedPreferences prefs;
// 全局变量，存储麦克风权限状态
bool hasMicrophonePermission = false;
// 添加变量跟踪权限是否在本次启动新授予
bool isPermissionNewlyGranted = false;

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // 初始化共享偏好设置
  prefs = await SharedPreferences.getInstance();

  // 默认启用语音输入模式
  if (!prefs.containsKey(kPreferVoiceInput)) {
    await prefs.setBool(kPreferVoiceInput, true);
  }

  // 检查之前的权限状态
  final previousPermissionStatus =
      prefs.getBool('microphone_permission_granted') ?? false;

  // 应用启动时立即请求麦克风权限
  hasMicrophonePermission = await requestMicrophonePermission();

  // 判断权限是否在本次启动新授予
  isPermissionNewlyGranted =
      !previousPermissionStatus && hasMicrophonePermission;

  // 保存当前权限状态以便下次比较
  await prefs.setBool('microphone_permission_granted', hasMicrophonePermission);

  debugPrint(
    '应用启动时麦克风权限状态: ${hasMicrophonePermission ? "已获得" : "未获得"}, 本次新授权: $isPermissionNewlyGranted',
  );

  // 初始化配置管理器
  final configManager = ApiConfigManager();
  await configManager.initialize(prefs);

  // 使用 MaterialApp.router 和自定义导航器实现更健壮的导航
  runApp(AppRoot(configManager: configManager));
}

// 请求麦克风权限的函数
Future<bool> requestMicrophonePermission() async {
  // 请求麦克风权限
  final status = await Permission.microphone.status;
  if (!status.isGranted) {
    final result = await Permission.microphone.request();
    debugPrint('麦克风权限请求结果: ${result.isGranted ? "已获得" : "未获得"}');
    return result.isGranted;
  } else {
    debugPrint('麦克风权限已获得');
    return true;
  }
}

// 应用根组件，处理配置和页面管理
class AppRoot extends StatefulWidget {
  final ApiConfigManager configManager;

  const AppRoot({super.key, required this.configManager});

  @override
  State<AppRoot> createState() => _AppRootState();
}

class _AppRootState extends State<AppRoot> {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  ThemeMode _themeMode = ThemeMode.light;

  // 添加一个全局键，用于重建整个MaterialApp
  final GlobalKey _appKey = GlobalKey();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 每次依赖变化时（包括主题变化）输出调试信息
    debugPrint('AppRoot 依赖已变化，当前主题模式: $_themeMode');
  }

  @override
  void initState() {
    super.initState();
    _initializeApp();
    widget.configManager.addListener(_handleConfigChange);
  }

  @override
  void dispose() {
    widget.configManager.removeListener(_handleConfigChange);
    super.dispose();
  }

  Future<void> _initializeApp() async {
    // 加载主题
    final isDark = prefs.getBool('is_dark_mode') ?? false;
    setState(() {
      _themeMode = isDark ? ThemeMode.dark : ThemeMode.light;
    });
    debugPrint('应用初始化完成: 主题=${_themeMode.toString()}');
  }

  void _handleConfigChange() {
    // 强制刷新当前页面以反映新配置
    if (mounted) {
      debugPrint('配置已更改，刷新路由...');
      setState(() {}); // 只刷新状态，不进行导航
    }
  }

  void _toggleTheme() {
    final newThemeMode =
        _themeMode == ThemeMode.light ? ThemeMode.dark : ThemeMode.light;

    setState(() {
      _themeMode = newThemeMode;
      // 保存到SharedPreferences
      prefs.setBool('is_dark_mode', _themeMode == ThemeMode.dark);
    });

    // 输出日志，方便调试
    debugPrint('主题已切换: ${_themeMode == ThemeMode.dark ? "深色模式" : "浅色模式"}');

    // 使用Future.microtask确保在当前构建周期之后执行导航
    Future.microtask(() {
      // 强制重新创建主页面
      _navigatorKey.currentState?.pushNamedAndRemoveUntil(
        '/chat',
        (route) => false, // 移除所有路由
      );
    });
  }

  // 统一的导航方法，使用命名路由
  void _navigateToSettingsPage() {
    debugPrint('导航到设置页面');
    _navigatorKey.currentState?.pushNamed('/settings');
  }

  void _navigateToChatPage() {
    debugPrint('导航到聊天页面');

    // 强制使用pushAndRemoveUntil而不是pushReplacement
    // 这确保了完全重建而不是仅仅替换
    _navigatorKey.currentState?.pushNamedAndRemoveUntil(
      '/chat',
      (route) => false, // 移除所有路由
    );
  }

  Future<void> _handleError(FlutterErrorDetails details) async {
    debugPrint('捕获到错误: ${details.exception}');
    debugPrint('堆栈跟踪: ${details.stack}');

    // 显示错误屏幕，并提供重置选项
    if (_navigatorKey.currentState?.overlay?.context != null) {
      final context = _navigatorKey.currentState!.overlay!.context;

      showDialog(
        context: context,
        barrierDismissible: false,
        builder:
            (context) => AlertDialog(
              title: const Text('应用程序发生错误'),
              content: SingleChildScrollView(
                child: Text('${details.exception}\n\n${details.stack}'),
              ),
              actions: [
                TextButton(
                  onPressed: () {
                    Navigator.of(context).pop();
                    _navigateToSettingsPage(); // 导航到设置页面重新设置
                  },
                  child: const Text('重置配置'),
                ),
              ],
            ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    // 处理全局错误
    FlutterError.onError = _handleError;

    // 确定初始路由
    final hasRequiredConfigs = widget.configManager.areRequiredConfigsSet();
    final initialRoute = hasRequiredConfigs ? '/chat' : '/settings';

    debugPrint(
      '初始化路由: $initialRoute (必填配置完成=${hasRequiredConfigs ? "是" : "否"})',
    );

    return MaterialApp(
      key: _appKey, // 添加key用于整体重建
      navigatorKey: _navigatorKey,
      title: App.title,
      theme: ThemeData.light(),
      darkTheme: ThemeData.dark().copyWith(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.blue,
          brightness: Brightness.dark,
        ),
        appBarTheme: AppBarTheme(
          backgroundColor: Colors.grey[900],
          foregroundColor: Colors.white,
        ),
        dialogTheme: DialogTheme(
          backgroundColor: Colors.grey[850],
          contentTextStyle: TextStyle(color: Colors.white),
          titleTextStyle: TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.bold,
          ),
        ),
        snackBarTheme: SnackBarThemeData(
          backgroundColor: Colors.grey[800],
          contentTextStyle: TextStyle(color: Colors.white),
        ),
        inputDecorationTheme: darkInputDecorationTheme(),
      ),
      themeMode: _themeMode,
      initialRoute: initialRoute,
      onGenerateRoute: (settings) {
        debugPrint('生成路由: ${settings.name}');

        Widget page;
        switch (settings.name) {
          case '/settings':
            page = ApiKeyPage(
              title: App.title,
              configManager: widget.configManager,
              onBackPressed: hasRequiredConfigs ? _navigateToChatPage : null,
            );
            break;

          case '/chat':
          default:
            page = ChatPage(
              onOpenSettings: _navigateToSettingsPage,
              onThemeToggle: _toggleTheme,
              isDarkMode: _themeMode == ThemeMode.dark,
              configManager: widget.configManager,
            );
        }

        return MaterialPageRoute(
          settings: settings,
          builder: (context) => SafeArea(child: page),
        );
      },
      debugShowCheckedModeBanner: false,
    );
  }
}

class App {
  static const title = 'AI Assistant';
}

class ChatPage extends StatefulWidget {
  const ChatPage({
    required this.onOpenSettings,
    required this.onThemeToggle,
    required this.isDarkMode,
    required this.configManager,
    super.key,
  });

  final ApiConfigManager configManager;
  final void Function() onOpenSettings;
  final void Function() onThemeToggle;
  final bool isDarkMode;

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animationController;
  AzureFunctionProvider? _provider;
  final TextEditingController _textController = TextEditingController();
  String? _errorMessage;
  final GlobalKey _pageKey = GlobalKey();

  // 使用全局权限状态
  // 标记语音服务初始化状态
  bool _isSpeechServiceInitializing = false;
  // 标记语音识别器是否已重新初始化
  bool _speechRecognizerReinitialized = false;

  @override
  void initState() {
    super.initState();

    _animationController = AnimationController(
      duration: const Duration(seconds: 1),
      vsync: this,
      lowerBound: 0.25,
      upperBound: 1.0,
    );

    // 初始化提供者
    _initializeProvider();
    _resetAnimation();

    // 添加配置变更监听器
    widget.configManager.addListener(_handleConfigChange);

    // 延迟检查权限状态
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkPermanentlyDeniedPermissions();

      // 如果权限是本次启动新授予的，需要延迟重新初始化语音服务
      if (isPermissionNewlyGranted && !_speechRecognizerReinitialized) {
        _reinitializeSpeechRecognizer();
      }
    });
  }

  @override
  void dispose() {
    // 移除配置监听器
    widget.configManager.removeListener(_handleConfigChange);
    _animationController.dispose();
    _provider?.dispose();
    _textController.dispose();
    super.dispose();
  }

  // 处理配置变更
  void _handleConfigChange() {
    debugPrint('ChatPage: 检测到配置变更，重新初始化提供者');
    _initializeProvider();
  }

  // 检查是否永久拒绝了权限
  Future<void> _checkPermanentlyDeniedPermissions() async {
    if (!hasMicrophonePermission) {
      if (await Permission.microphone.isPermanentlyDenied) {
        _showPermissionSettingsDialog();
      }
    }
  }

  // 检查麦克风权限状态
  Future<bool> _checkMicrophonePermission() async {
    // 直接使用全局变量的权限状态
    if (hasMicrophonePermission) return true;

    // 如果全局变量显示没有权限，再次尝试请求
    final hasPermission = await requestMicrophonePermission();

    // 更新全局权限状态
    hasMicrophonePermission = hasPermission;

    if (!hasPermission && mounted) {
      // 如果用户永久拒绝，提供打开设置的引导
      if (await Permission.microphone.isPermanentlyDenied) {
        _showPermissionSettingsDialog();
      }
    }

    return hasPermission;
  }

  // 显示权限设置对话框
  void _showPermissionSettingsDialog() {
    if (!mounted) return;

    showDialog(
      context: context,
      builder:
          (context) => AlertDialog(
            title: const Text('需要麦克风权限'),
            content: const Text('语音输入功能需要麦克风权限。请在设置中开启麦克风权限。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('取消'),
              ),
              TextButton(
                onPressed: () {
                  Navigator.of(context).pop();
                  openAppSettings();
                },
                child: const Text('去设置'),
              ),
            ],
          ),
    );
  }

  @override
  void didUpdateWidget(ChatPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 当主题变化时，强制刷新UI
    if (oldWidget.isDarkMode != widget.isDarkMode) {
      debugPrint('ChatPage: 检测到主题变化 ${widget.isDarkMode ? "深色" : "浅色"}');
      // 延迟一帧后强制刷新状态，确保主题变化能够被组件树捕获
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    }
  }

  Future<void> _initializeProvider() async {
    try {
      // 从配置管理器获取所有配置
      final configs = widget.configManager.getAllConfigs();

      // 检查必要的配置
      final apiKey = configs['azure_api_key'] ?? '';
      final endpoint = configs['azure_endpoint_url'] ?? '';
      final deploymentName = configs['azure_deployment_name'] ?? '';

      if (apiKey.isEmpty || endpoint.isEmpty || deploymentName.isEmpty) {
        setState(() {
          _errorMessage = '配置不完整，无法初始化AI服务';
        });
        return;
      }

      // 如果已存在提供者实例，先释放资源
      _provider?.dispose();

      // 创建新的提供者实例
      _provider = AzureFunctionProvider(
        apiKey: apiKey,
        endpoint: endpoint,
        deploymentName: deploymentName,
        bingEndpointUrl: configs['azure_bing_endpoint_url'],
        bingApiKey: configs['azure_bing_api_key'],
        speechRegion: configs['azure_speech_region'],
        speechApiKey: configs['azure_speech_api_key'],
      );

      debugPrint('AI服务提供者初始化成功');
      setState(() {
        _errorMessage = null;
      });
    } catch (e) {
      debugPrint('初始化AI服务提供者时出错: $e');
      setState(() {
        _errorMessage = '初始化AI服务时出错: $e';
      });
    }
  }

  void _resetAnimation() {
    _animationController.value = 1.0;
    _animationController.reverse();
  }

  // 重新初始化语音识别器
  Future<void> _reinitializeSpeechRecognizer() async {
    if (_speechRecognizerReinitialized) return;

    debugPrint('重新初始化语音识别器，确保权限生效');
    _speechRecognizerReinitialized = true;

    // 给系统一些时间处理权限变更
    await Future.delayed(const Duration(milliseconds: 500));

    // 重新初始化提供者
    if (_provider != null) {
      debugPrint('重新创建语音识别器确保权限正确应用');

      // 使用统一的语音服务初始化方法
      await _provider!.reinitializeSpeechService();
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    // 禁止通过系统返回键返回，因为这是根页面
    canPop: false,
    child: _buildView(context),
  );

  Widget _buildView(BuildContext context) => RepaintBoundary(
    child: Scaffold(
      key: _pageKey,
      appBar: AppBar(
        automaticallyImplyLeading: false, // 禁用自动添加返回按钮
        title: const Row(
          children: [
            Icon(
              Icons.cloud_outlined,
              color: Color(0xFF0078D4), // Azure 蓝色
              size: 26,
            ),
            SizedBox(width: 8),
            Text(App.title),
          ],
        ),
        actions: [
          IconButton(
            onPressed: widget.onOpenSettings,
            tooltip: '设置',
            icon: const Icon(Icons.settings),
          ),
          IconButton(
            onPressed: _clearHistory,
            tooltip: 'Clear History',
            icon: const Icon(Icons.history),
          ),
          IconButton(
            onPressed: () {
              // 触发主题切换
              widget.onThemeToggle();

              // 强制重建界面以立即应用新主题
              setState(() {});
            },
            tooltip: widget.isDarkMode ? 'Light Mode' : 'Dark Mode',
            icon: const Icon(Icons.brightness_4_outlined),
          ),
        ],
      ),
      body:
          _errorMessage != null || _provider == null
              ? _buildErrorView()
              : Column(
                children: [
                  // 聊天消息列表
                  Expanded(
                    child: CustomLlmChatView(
                      key: ValueKey(
                        'chat_view_${widget.isDarkMode}_${DateTime.now().millisecondsSinceEpoch}',
                      ),
                      provider: _provider!,
                      style:
                          widget.isDarkMode
                              ? CustomChatViewStyle.darkStyle()
                              : CustomChatViewStyle.defaultStyle(),
                      welcomeMessage: '您好！ 我是您的AI助手, 有什么可以帮您的?',
                      suggestions: [
                        '请查询今天的新闻',
                        '北京未来3天的气温是多少',
                        '请把系统音量调到50%',
                        '请把系统音量调到静音',
                        // '请把屏幕亮度调到80%',
                        // '请把屏幕调暗一点',
                      ],
                    ),
                  ),
                ],
              ),
    ),
  );

  void _clearHistory() {
    if (_provider != null) {
      _provider!.history = [];
      _resetAnimation();
    }
  }

  // 构建错误页面
  Widget _buildErrorView() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(
              Icons.warning_amber_rounded,
              size: 64,
              color: Colors.orange,
            ),
            const SizedBox(height: 16),
            const Text(
              'AI服务初始化失败',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Text(_errorMessage ?? '未知错误', textAlign: TextAlign.center),
            const SizedBox(height: 24),
            ElevatedButton(
              onPressed: () async {
                await _initializeProvider();
              },
              child: const Text('重试'),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: widget.onOpenSettings,
              child: const Text('检查设置'),
            ),
          ],
        ),
      ),
    );
  }
}
