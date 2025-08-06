package com.example.az_ai_assistant

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugins.GeneratedPluginRegistrant

class MainActivity: FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        
        // 先注册生成的插件
        GeneratedPluginRegistrant.registerWith(flutterEngine)
        
        // 再注册自定义的插件
        flutterEngine.plugins.add(AzureSpeechRecognitionPlugin())
    }
} 