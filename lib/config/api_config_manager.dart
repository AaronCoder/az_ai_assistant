import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';

/// API配置字段定义
class ApiConfigField {
  final String name;
  final String prefsKey;
  final String envKey;
  final String label;
  final String? hintText;
  final bool isUrl;
  final bool isRequired;
  final String? example;
  final String? description;

  const ApiConfigField({
    required this.name,
    required this.prefsKey,
    required this.envKey,
    required this.label,
    this.hintText,
    this.isUrl = false,
    this.isRequired = false,
    this.example,
    this.description,
  });
}

/// 集中管理API配置的类
class ApiConfigManager with ChangeNotifier {
  static final ApiConfigManager _instance = ApiConfigManager._internal();

  /// 单例实例
  factory ApiConfigManager() => _instance;

  ApiConfigManager._internal();

  /// 共享配置实例
  late SharedPreferences _prefs;

  /// 所有API配置字段定义
  final List<ApiConfigField> configFields = [
    // Azure OpenAI配置
    ApiConfigField(
      name: 'Azure OpenAI Endpoint',
      prefsKey: 'azure_endpoint_url',
      envKey: 'AZURE_ENDPOINT_URL',
      label: 'Azure OpenAI Endpoint URL',
      hintText: '请输入Azure OpenAI服务的端点URL',
      isUrl: true,
      isRequired: true,
      example: 'https://your-resource-name.openai.azure.com/',
    ),
    ApiConfigField(
      name: 'Azure OpenAI API Key',
      prefsKey: 'azure_api_key',
      envKey: 'AZURE_API_KEY',
      label: 'Azure OpenAI API Key',
      hintText: '请输入Azure OpenAI服务的API密钥',
      isRequired: true,
    ),
    ApiConfigField(
      name: 'Azure OpenAI Deployment',
      prefsKey: 'azure_deployment_name',
      envKey: 'AZURE_DEPLOYMENT_NAME',
      label: 'Azure OpenAI Deployment Name',
      hintText: '请输入Azure OpenAI的部署名称',
      isRequired: true,
      example: 'gpt-4o或您的自定义部署名称',
    ),

    // Azure语音服务配置
    ApiConfigField(
      name: 'Azure Speech Region',
      prefsKey: 'azure_speech_region',
      envKey: 'AZURE_SPEECH_REGION',
      label: 'Azure Speech Services Region',
      hintText: '请输入Azure语音服务的区域',
      isUrl: true,
      example: 'eastasia',
    ),
    ApiConfigField(
      name: 'Azure Speech API Key',
      prefsKey: 'azure_speech_api_key',
      envKey: 'AZURE_SPEECH_API_KEY',
      label: 'Azure Speech Services API Key',
      hintText: '请输入Azure语音服务的API密钥',
    ),

    // Bing搜索配置
    ApiConfigField(
      name: 'Bing Search Endpoint',
      prefsKey: 'azure_bing_endpoint_url',
      envKey: 'AZURE_BING_ENDPOINT_URL',
      label: 'Bing Search API Endpoint',
      hintText: '请输入Bing搜索API的端点URL',
      isUrl: true,
      example: 'https://api.bing.microsoft.com/',
    ),
    ApiConfigField(
      name: 'Bing Search API Key',
      prefsKey: 'azure_bing_api_key',
      envKey: 'AZURE_BING_API_KEY',
      label: 'Bing Search API Key',
      hintText: '请输入Bing搜索API的密钥',
    ),
  ];

  /// 缓存的配置值
  final Map<String, String?> _configValues = {};

  /// 初始化配置管理器
  Future<void> initialize(SharedPreferences prefs) async {
    _prefs = prefs;

    // 从SharedPreferences加载所有配置
    for (final field in configFields) {
      _configValues[field.prefsKey] = _prefs.getString(field.prefsKey);
    }

    // 尝试从.env文件加载缺失的配置
    try {
      await dotenv.load(fileName: ".env");
      for (final field in configFields) {
        if (_configValues[field.prefsKey] == null ||
            _configValues[field.prefsKey]!.isEmpty) {
          final envValue = dotenv.env[field.envKey];
          if (envValue != null && envValue.isNotEmpty) {
            _configValues[field.prefsKey] = envValue;
            // 保存到SharedPreferences
            await _prefs.setString(field.prefsKey, envValue);
          }
        }
      }
    } catch (e) {
      debugPrint('未找到.env文件或加载失败: $e');
    }

    notifyListeners();
  }

  /// 获取配置值，确保安全
  String? getValue(String key) {
    final value = _configValues[key];
    // 无需记录每次获取值的操作
    return value;
  }

  /// 获取配置值或返回默认值
  String getValueOrDefault(String key, String defaultValue) {
    return _configValues[key] ?? defaultValue;
  }

  /// 设置配置值
  Future<bool> setValue(String key, String value) async {
    final oldValue = _configValues[key];
    _configValues[key] = value;
    debugPrint('设置配置: $key = $value (原值: $oldValue)');

    final result = await _prefs.setString(key, value);
    if (result) {
      debugPrint('配置已保存到SharedPreferences: $key = $value');
      // 始终通知监听器，确保UI能够更新
      notifyListeners();
      debugPrint('已通知监听器配置变更');
    } else {
      debugPrint('保存配置到SharedPreferences失败: $key = $value');
    }
    return result;
  }

  /// 批量设置配置值
  Future<bool> setValues(Map<String, String> values) async {
    bool allSuccess = true;

    debugPrint('批量设置${values.length}个配置项...');

    for (final entry in values.entries) {
      final oldValue = _configValues[entry.key];

      final success = await _prefs.setString(entry.key, entry.value);
      if (success) {
        _configValues[entry.key] = entry.value;
        debugPrint('配置已保存: ${entry.key} = ${entry.value} (原值: $oldValue)');
      } else {
        debugPrint('保存配置失败: ${entry.key} = ${entry.value}');
        allSuccess = false;
      }
    }

    // 始终通知监听器，确保UI能够更新
    debugPrint('配置已更新，通知所有监听器');
    notifyListeners();

    return allSuccess;
  }

  /// 检查是否所有必需的配置都已设置
  bool areRequiredConfigsSet() {
    debugPrint('检查必填配置状态...');
    List<String> missingFields = [];

    for (final field in configFields.where((f) => f.isRequired)) {
      final value = _configValues[field.prefsKey];
      if (value == null || value.isEmpty) {
        missingFields.add(field.name);
      }
    }

    if (missingFields.isEmpty) {
      debugPrint('所有必填配置已完成');
      return true;
    } else {
      debugPrint('以下必填配置未设置: ${missingFields.join(", ")}');
      return false;
    }
  }

  /// 重置所有配置
  Future<void> resetAllConfigs() async {
    for (final field in configFields) {
      _configValues[field.prefsKey] = null;
      await _prefs.remove(field.prefsKey);
    }
    notifyListeners();
  }

  /// 导出配置为.env格式
  String exportConfigAsEnv() {
    final buffer = StringBuffer();

    for (final field in configFields) {
      final value = _configValues[field.prefsKey];
      if (value != null && value.isNotEmpty) {
        buffer.writeln('${field.envKey}=$value');
      }
    }

    return buffer.toString();
  }

  /// 导出配置为Base64编码的字符串
  String exportConfigAsBase64() {
    final envContent = exportConfigAsEnv();
    return base64Encode(utf8.encode(envContent));
  }

  /// 从.env格式内容导入配置
  Future<bool> importConfigFromEnv(String envContent) async {
    try {
      final lines = envContent.split('\n');
      final newConfigs = <String, String>{};

      for (final line in lines) {
        final trimmedLine = line.trim();
        if (trimmedLine.isEmpty || trimmedLine.startsWith('#')) continue;

        final parts = trimmedLine.split('=');
        if (parts.length >= 2) {
          final key = parts[0].trim();
          final value = parts.sublist(1).join('=').trim();

          // 查找对应的配置字段
          for (final field in configFields) {
            if (field.envKey == key) {
              newConfigs[field.prefsKey] = value;
              break;
            }
          }
        }
      }

      // 批量设置新配置
      return await setValues(newConfigs);
    } catch (e) {
      debugPrint('导入配置时出错: $e');
      return false;
    }
  }

  /// 从Base64编码的字符串导入配置
  Future<bool> importConfigFromBase64(String base64String) async {
    try {
      final bytes = base64Decode(base64String);
      final envContent = utf8.decode(bytes);
      return await importConfigFromEnv(envContent);
    } catch (e) {
      debugPrint('从Base64导入配置时出错: $e');
      return false;
    }
  }

  /// 获取所有API配置，用于创建提供者实例
  Map<String, String?> getAllConfigs() {
    return Map.from(_configValues);
  }
}
