import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
// import 'package:url_launcher/url_launcher.dart';

import 'config/api_config_manager.dart';

class ApiKeyPage extends StatefulWidget {
  const ApiKeyPage({
    required this.title,
    required this.configManager,
    this.onBackPressed,
    super.key,
  });

  final String title;
  final ApiConfigManager configManager;
  final VoidCallback? onBackPressed;

  @override
  State<ApiKeyPage> createState() => _ApiKeyPageState();
}

class _ApiKeyPageState extends State<ApiKeyPage> {
  final Map<String, TextEditingController> _controllers = {};
  final Map<String, bool> _touched = {};
  bool _isLoading = true;
  String? _importExportError;
  final TextEditingController _importController = TextEditingController();
  final Map<String, bool> _passwordVisibility = {};

  @override
  void initState() {
    super.initState();
    _initControllers();
  }

  Future<void> _initControllers() async {
    for (final config in widget.configManager.configFields) {
      // 创建控制器
      final controller = TextEditingController();
      _controllers[config.prefsKey] = controller;
      _touched[config.prefsKey] = false;

      // 从配置管理器获取值
      final savedValue = widget.configManager.getValue(config.prefsKey);

      // 如果存在保存的值，使用它
      if (savedValue != null && savedValue.isNotEmpty) {
        controller.text = savedValue;
        debugPrint('从配置管理器加载 ${config.prefsKey}: $savedValue');
      } else {
        // 配置为空
        controller.text = '';
        debugPrint('${config.prefsKey} 配置为空');
      }
    }

    setState(() {
      _isLoading = false;
    });
  }

  @override
  void dispose() {
    // 释放所有控制器
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    _importController.dispose();
    super.dispose();
  }

  // 验证URL格式
  String? _validateUrl(String? value, bool isRequired) {
    if (value == null || value.isEmpty) {
      return isRequired ? '此字段不能为空' : null;
    }

    // 如果不是空值，检查URL格式
    if (!value.startsWith('http://') && !value.startsWith('https://')) {
      return 'URL必须以http://或https://开头';
    }

    return null;
  }

  Widget _buildTextField(ApiConfigField config) {
    final controller =
        _controllers[config.prefsKey] ??= TextEditingController(
          text: widget.configManager.getValue(config.prefsKey) ?? '',
        );

    final isUrlField = config.prefsKey.toLowerCase().contains('url');
    final isKeyField = config.prefsKey.toLowerCase().contains('key');
    final isPasswordVisible = _passwordVisibility[config.prefsKey] ?? false;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8.0),
      child: TextFormField(
        controller: controller,
        decoration: InputDecoration(
          labelText: config.label,
          helperText: config.description,
          errorText:
              _touched[config.prefsKey] == true ? _getErrorText(config) : null,
          border: const OutlineInputBorder(),
          suffixIcon: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isKeyField)
                IconButton(
                  icon: Icon(
                    isPasswordVisible ? Icons.visibility : Icons.visibility_off,
                  ),
                  onPressed: () {
                    setState(() {
                      _passwordVisibility[config.prefsKey] = !isPasswordVisible;
                    });
                  },
                  tooltip: isPasswordVisible ? '隐藏' : '显示',
                ),
              if (controller.text.isNotEmpty)
                IconButton(
                  icon: const Icon(Icons.clear),
                  onPressed: () {
                    controller.clear();
                    setState(() {
                      _touched[config.prefsKey] = true;
                    });
                  },
                  tooltip: '清除',
                ),
            ],
          ),
        ),
        obscureText: isKeyField && !isPasswordVisible,
        onChanged: (value) {
          setState(() {
            _touched[config.prefsKey] = true;
          });
        },
        validator:
            (value) =>
                isUrlField
                    ? _validateUrl(value, config.isRequired)
                    : _getErrorText(config),
      ),
    );
  }

  String? _getErrorText(ApiConfigField config) {
    final value = _controllers[config.prefsKey]?.text ?? '';

    if (config.isRequired && value.isEmpty) {
      return '此字段不能为空';
    }

    // 对URL字段进行特殊验证
    if (value.isNotEmpty && config.prefsKey.toLowerCase().contains('url')) {
      return _validateUrl(value, config.isRequired);
    }

    return null;
  }

  // 显示顶部提示消息
  void _showTopMessage(String message) {
    // 先移除所有现有的SnackBar
    ScaffoldMessenger.of(context).clearSnackBars();

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating, // 使用浮动样式
        margin: EdgeInsets.only(
          bottom: MediaQuery.of(context).size.height - 100,
          right: 20,
          left: 20,
        ),
      ),
    );
  }

  Future<void> _saveAllConfigs() async {
    // 标记所有字段为已触摸
    for (final key in _touched.keys) {
      _touched[key] = true;
    }

    // 验证所有必填字段
    bool hasError = false;
    for (final config in widget.configManager.configFields) {
      if (config.isRequired && _getErrorText(config) != null) {
        hasError = true;
      }
    }

    setState(() {});

    if (hasError) return;

    // 收集所有要保存的配置值
    Map<String, String> configsToSave = {};
    for (final config in widget.configManager.configFields) {
      final value = _controllers[config.prefsKey]?.text ?? '';
      configsToSave[config.prefsKey] = value;
    }

    try {
      // 显示保存中状态
      if (mounted) {
        _showTopMessage('正在保存配置...');
      }

      // 使用配置管理器批量保存所有配置
      final success = await widget.configManager.setValues(configsToSave);

      if (success) {
        debugPrint('所有配置已成功保存');

        // 先检查是否所有必填字段都已填写
        final allRequired = widget.configManager.areRequiredConfigsSet();

        // 如果组件已经卸载，直接返回
        if (!mounted) return;

        // 如果所有必填字段都已设置，显示成功消息并返回
        if (allRequired) {
          _showTopMessage('配置已保存成功');

          // 给提示消息一点显示时间
          await Future.delayed(const Duration(milliseconds: 300));

          // 再次检查mounted状态
          if (mounted && widget.onBackPressed != null) {
            // 直接调用返回回调，无需等待用户点击返回
            widget.onBackPressed!();
          }
        } else {
          // 如果有必填字段未设置，显示提示
          _showTopMessage('已保存配置，但某些必填字段仍未设置');
        }
      } else {
        debugPrint('部分或全部配置保存失败');
        // 显示错误提示
        if (mounted) {
          _showTopMessage('保存配置时出错，请重试');
        }
      }
    } catch (e) {
      debugPrint('保存配置时发生错误: $e');
      if (mounted) {
        _showTopMessage('保存配置时出错: $e');
      }
    }
  }

  // 导出配置为Base64
  Future<void> _exportConfig() async {
    try {
      final base64Config = widget.configManager.exportConfigAsBase64();

      // 复制到剪贴板
      await Clipboard.setData(ClipboardData(text: base64Config));

      // 添加mounted检查
      if (!mounted) return;

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('配置已复制到剪贴板')));
    } catch (e) {
      debugPrint('导出配置时出错: $e');

      // 添加mounted检查
      if (!mounted) return;

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('导出配置失败: $e')));
    }
  }

  // 显示导入配置对话框
  void _showImportDialog() {
    // 清除之前的错误
    setState(() {
      _importExportError = null;
    });

    showDialog(
      context: context,
      builder:
          (context) => StatefulBuilder(
            builder:
                (context, setDialogState) => AlertDialog(
                  title: const Text('导入配置'),
                  content: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('请粘贴Base64编码的配置字符串:'),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _importController,
                        decoration: const InputDecoration(
                          border: OutlineInputBorder(),
                          hintText: '粘贴配置字符串...',
                        ),
                        maxLines: 3,
                      ),
                      if (_importExportError != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 8.0),
                          child: Text(
                            _importExportError!,
                            style: const TextStyle(color: Colors.red),
                          ),
                        ),
                    ],
                  ),
                  actions: [
                    TextButton(
                      onPressed: () {
                        Navigator.of(context).pop();
                        _importController.clear();
                      },
                      child: const Text('取消'),
                    ),
                    ElevatedButton(
                      onPressed: () async {
                        final base64String = _importController.text.trim();
                        if (base64String.isEmpty) {
                          setDialogState(() {
                            _importExportError = '请输入有效的配置字符串';
                          });
                          return;
                        }

                        try {
                          final success = await widget.configManager
                              .importConfigFromBase64(base64String);
                          if (success) {
                            if (context.mounted) {
                              Navigator.of(context).pop(); // 关闭导入对话框
                              _importController.clear();

                              // 刷新控制器内容
                              await _initControllers();

                              // 显示简单的成功提示
                              _showTopMessage('配置导入成功');
                            }
                          } else {
                            setDialogState(() {
                              _importExportError = '导入配置失败，请检查字符串格式';
                            });
                          }
                        } catch (e) {
                          setDialogState(() {
                            _importExportError = '导入出错: ${e.toString()}';
                          });
                        }
                      },
                      child: const Text('导入'),
                    ),
                  ],
                ),
          ),
    );
  }

  void _showExportPreview() {
    final envContent = widget.configManager.exportConfigAsEnv();
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;

    showDialog(
      context: context,
      builder:
          (context) => AlertDialog(
            title: const Text('配置内容预览'),
            content: Container(
              width: double.maxFinite,
              height: 300,
              decoration: BoxDecoration(
                color: isDarkMode ? Colors.grey[850] : Colors.grey[200],
                borderRadius: BorderRadius.circular(8),
              ),
              padding: const EdgeInsets.all(16),
              child: SingleChildScrollView(
                child: SelectableText(
                  envContent,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    color: isDarkMode ? Colors.grey[300] : Colors.black87,
                  ),
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('关闭'),
              ),
              ElevatedButton(
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: envContent));
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('配置内容已复制到剪贴板')),
                    );
                  }
                },
                child: const Text('复制内容'),
              ),
            ],
          ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.title),
      leading: IconButton(
        icon: const Icon(Icons.arrow_back),
        onPressed: () {
          if (widget.onBackPressed != null) {
            widget.onBackPressed!();
            return;
          }

          if (widget.configManager.areRequiredConfigsSet()) {
            Navigator.of(context).pop();
          } else {
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(const SnackBar(content: Text('请先完成必填配置项再返回')));
          }
        },
        tooltip: '返回',
      ),
      actions: [
        IconButton(
          icon: const Icon(Icons.file_upload_outlined),
          tooltip: '导入配置',
          onPressed: _showImportDialog,
        ),
        IconButton(
          icon: const Icon(Icons.file_download_outlined),
          tooltip: '导出配置',
          onPressed: _exportConfig,
        ),
        IconButton(
          icon: const Icon(Icons.preview_outlined),
          tooltip: '预览配置',
          onPressed: _showExportPreview,
        ),
        IconButton(
          icon: const Icon(Icons.info_outline),
          onPressed: () {
            showDialog(
              context: context,
              builder:
                  (context) => AlertDialog(
                    title: const Text('配置说明'),
                    content: const SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('所有配置将保存在本地，应用重启后仍然有效。'),
                          SizedBox(height: 8),
                          Text('URL类型的字段必须以http://或https://开头，并以/结尾。'),
                          SizedBox(height: 8),
                          Text('如果您没有某项服务的密钥，可以暂时留空，但相关功能可能无法使用。'),
                          SizedBox(height: 8),
                          Text('您可以使用导入/导出功能在不同设备间共享配置。'),
                        ],
                      ),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('确定'),
                      ),
                    ],
                  ),
            );
          },
        ),
      ],
    ),
    body:
        _isLoading
            ? const Center(child: CircularProgressIndicator())
            : SingleChildScrollView(
              child: Padding(
                padding: const EdgeInsets.all(16.0),
                child: Center(
                  child: Container(
                    constraints: const BoxConstraints(maxWidth: 800),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          '请配置以下API服务以启用完整功能',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 24),

                        ..._buildConfigGroup('Azure OpenAI 配置（必填）', 0, 3),
                        const SizedBox(height: 24),

                        ..._buildConfigGroup('Azure 语音服务配置（可选）', 3, 5),
                        const SizedBox(height: 24),

                        ..._buildConfigGroup('Bing 搜索配置（可选）', 5, 7),
                        const SizedBox(height: 32),

                        Center(
                          child: ElevatedButton(
                            onPressed: _saveAllConfigs,
                            style: ElevatedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 32,
                                vertical: 16,
                              ),
                            ),
                            child: const Text(
                              '保存所有配置',
                              style: TextStyle(fontSize: 18),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
  );

  List<Widget> _buildConfigGroup(
    String groupTitle,
    int startIndex,
    int endIndex,
  ) {
    final configFields = widget.configManager.configFields;

    return [
      Text(
        groupTitle,
        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
      ),
      const SizedBox(height: 8),
      ...List.generate(endIndex - startIndex, (index) {
        final configIndex = startIndex + index;
        if (configIndex >= configFields.length) return const SizedBox.shrink();

        final config = configFields[configIndex];
        return _buildTextField(config);
      }),
    ];
  }
}
