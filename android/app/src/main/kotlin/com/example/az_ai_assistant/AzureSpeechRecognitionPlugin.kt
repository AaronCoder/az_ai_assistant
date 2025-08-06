package com.example.az_ai_assistant

import android.content.Context
import androidx.annotation.NonNull
import com.microsoft.cognitiveservices.speech.*
import com.microsoft.cognitiveservices.speech.audio.*

import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import io.flutter.plugin.common.MethodChannel.Result
import io.flutter.plugin.common.EventChannel

import java.util.concurrent.Semaphore
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import android.app.Activity
import android.content.BroadcastReceiver
import android.content.Intent
import android.content.IntentFilter

class AzureSpeechRecognitionPlugin: FlutterPlugin, MethodCallHandler, ActivityAware {
    private lateinit var methodChannel: MethodChannel
    private lateinit var eventChannel: EventChannel
    private lateinit var context: Context
    private var activity: Activity? = null
    
    // 存储配置信息，用于重新初始化
    private var lastSubscriptionKey: String = ""
    private var lastRegion: String = ""
    private var lastLanguage: String = "zh-CN"
    
    // 语音识别相关成员变量
    private var speechConfig: SpeechConfig? = null
    private var speechRecognizer: SpeechRecognizer? = null
    private var audioConfig: AudioConfig? = null
    private val stopRecognitionSemaphore = Semaphore(0)
    private var eventSink: EventChannel.EventSink? = null
    
    // 标记是否需要完全重新初始化
    private var needsFullReinitialize: Boolean = false

    override fun onAttachedToEngine(@NonNull flutterPluginBinding: FlutterPlugin.FlutterPluginBinding) {
        context = flutterPluginBinding.applicationContext
        methodChannel = MethodChannel(flutterPluginBinding.binaryMessenger, "azure_speech_recognition")
        methodChannel.setMethodCallHandler(this)

        // 设置事件通道用于向Flutter发送识别结果
        eventChannel = EventChannel(flutterPluginBinding.binaryMessenger, "azure_speech_recognition_events")
        eventChannel.setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                eventSink = events
            }

            override fun onCancel(arguments: Any?) {
                eventSink = null
            }
        })
    }

    override fun onMethodCall(@NonNull call: MethodCall, @NonNull result: Result) {
        when (call.method) {
            "initialize" -> {
                val subscriptionKey = call.argument<String>("subscriptionKey") ?: ""
                val region = call.argument<String>("region") ?: ""
                val language = call.argument<String>("language") ?: "zh-CN"
                
                if (subscriptionKey.isEmpty() || region.isEmpty()) {
                    result.error("INVALID_ARGUMENT", "需要提供有效的订阅密钥和区域", null)
                    return
                }
                
                // 保存配置以便后续重新初始化
                lastSubscriptionKey = subscriptionKey
                lastRegion = region
                lastLanguage = language
                
                try {
                    // 如果标记为需要完全重新初始化，强制释放资源
                    if (needsFullReinitialize) {
                        disposeSpeechResources()
                        needsFullReinitialize = false
                    }
                    
                    initializeSpeechRecognizer(subscriptionKey, region, language)
                    result.success(true)
                } catch (e: Exception) {
                    result.error("INITIALIZATION_ERROR", "初始化语音识别器失败: ${e.message}", e.toString())
                }
            }
            "startContinuousRecognition" -> {
                try {
                    // 如果之前有错误，尝试重新初始化
                    if (speechRecognizer == null || needsFullReinitialize) {
                        if (lastSubscriptionKey.isNotEmpty() && lastRegion.isNotEmpty()) {
                            disposeSpeechResources()
                            initializeSpeechRecognizer(lastSubscriptionKey, lastRegion, lastLanguage)
                            needsFullReinitialize = false
                        }
                    }
                    
                    startContinuousRecognition()
                    result.success(true)
                } catch (e: Exception) {
                    result.error("RECOGNITION_ERROR", "开始连续识别失败: ${e.message}", e.toString())
                }
            }
            "stopContinuousRecognition" -> {
                try {
                    stopContinuousRecognition()
                    result.success(true)
                } catch (e: Exception) {
                    result.error("RECOGNITION_ERROR", "停止连续识别失败: ${e.message}", e.toString())
                }
            }
            "dispose" -> {
                disposeSpeechResources()
                result.success(true)
            }
            "checkMicrophonePermission" -> {
                val permissionStatus = checkMicrophonePermission()
                result.success(permissionStatus)
            }
            "forceReinitialize" -> {
                // 新增方法，强制完全重新初始化
                disposeSpeechResources()
                if (lastSubscriptionKey.isNotEmpty() && lastRegion.isNotEmpty()) {
                    try {
                        initializeSpeechRecognizer(lastSubscriptionKey, lastRegion, lastLanguage)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("REINITIALIZATION_ERROR", "强制重新初始化失败: ${e.message}", e.toString())
                    }
                } else {
                    result.error("CONFIG_MISSING", "无法重新初始化，配置信息不完整", null)
                }
            }
            else -> {
                result.notImplemented()
            }
        }
    }

    override fun onDetachedFromEngine(@NonNull binding: FlutterPlugin.FlutterPluginBinding) {
        methodChannel.setMethodCallHandler(null)
        disposeSpeechResources()
    }
    
    // ActivityAware实现
    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
    }

    override fun onDetachedFromActivityForConfigChanges() {
        // 配置变更时设置标记
        needsFullReinitialize = true
        activity = null
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        activity = binding.activity
    }

    override fun onDetachedFromActivity() {
        // 从Activity分离时设置标记
        needsFullReinitialize = true
        activity = null
    }

    // 初始化语音识别器
    private fun initializeSpeechRecognizer(subscriptionKey: String, region: String, language: String) {
        // 检查当前配置是否与新配置相同，如果相同则不需要重新初始化
        if (speechConfig != null && 
            speechRecognizer != null && 
            !needsFullReinitialize &&
            try { 
                speechConfig?.getProperty(PropertyId.SpeechServiceConnection_Region) == region &&
                speechConfig?.speechRecognitionLanguage == language
            } catch (e: Exception) {
                false // 出现异常时默认为配置不同
            }
        ) {
            println("Azure语音: 当前配置与新配置相同，跳过释放与重新初始化")
            return
        }
        
        // 释放之前的资源
        disposeSpeechResources()
        
        try {
            // 检查麦克风权限
            val permissionGranted = checkMicrophonePermission()
            if (!permissionGranted) {
                println("Azure语音: 麦克风权限未授予，无法初始化语音识别器")
                eventSink?.success(mapOf(
                    "eventType" to "permissionNeeded",
                    "permission" to "microphone",
                    "errorDetails" to "麦克风权限未授予，需要请求权限"
                ))
                return
            }
            
            // 确保等待一小段时间，让系统完全应用权限变更
            Thread.sleep(100)
        } catch (e: Exception) {
            println("Azure语音: 检查权限时出错: ${e.message}")
        }
        
        // 创建语音配置
        speechConfig = SpeechConfig.fromSubscription(subscriptionKey, region)
        speechConfig?.speechRecognitionLanguage = language
        
        println("Azure语音初始化: 区域=$region, 语言=$language")
        
        // 简化的语音配置设置
        try {
            // 设置语义分割和超时参数（简化后只保留必要的设置）
            speechConfig?.setProperty(PropertyId.Speech_SegmentationSilenceTimeoutMs, "1500")
            speechConfig?.setProperty(PropertyId.SpeechServiceConnection_InitialSilenceTimeoutMs, "8000")
            speechConfig?.setProperty(PropertyId.SpeechServiceConnection_EndSilenceTimeoutMs, "3000")
            
            println("Azure语音配置: 语音识别参数已设置")
        } catch (e: Exception) {
            println("Azure语音配置警告: 无法设置某些属性: ${e.message}")
        }
        
        try {
            // 从麦克风创建音频配置
            audioConfig = AudioConfig.fromDefaultMicrophoneInput()
            println("Azure语音音频配置: 使用默认麦克风")
        } catch (e: Exception) {
            println("Azure语音错误: 无法访问麦克风: ${e.message}")
            eventSink?.success(mapOf(
                "eventType" to "canceled",
                "reason" to "Error",
                "errorDetails" to "无法访问麦克风: ${e.message}"
            ))
            return
        }
        
        try {
            // 创建语音识别器
            speechRecognizer = SpeechRecognizer(speechConfig, audioConfig)
            println("Azure语音识别器已创建")
            
            // 设置事件监听器
            setupRecognitionEventListeners()
        } catch (e: Exception) {
            println("Azure语音错误: 创建识别器失败: ${e.message}")
            eventSink?.success(mapOf(
                "eventType" to "canceled",
                "reason" to "Error",
                "errorDetails" to "创建识别器失败: ${e.message}"
            ))
        }
    }

    // 设置识别事件监听器
    private fun setupRecognitionEventListeners() {
        speechRecognizer?.let { recognizer ->
            // 识别中事件
            recognizer.recognizing.addEventListener { _, e ->
                val result = e.result
                val text = result.text
                println("Azure语音事件: 识别中 - '${text}'")
                val map = mapOf(
                    "eventType" to "recognizing",
                    "text" to text,
                    "offset" to result.offset,
                    "duration" to result.duration
                )
                // 使用主线程发送事件，确保UI组件能正确响应
                android.os.Handler(android.os.Looper.getMainLooper()).post {
                    try {
                        eventSink?.success(map)
                        println("Azure语音事件: recognizing事件发送成功")
                    } catch (e: Exception) {
                        println("Azure语音事件: 发送recognizing事件失败 - ${e.message}")
                    }
                }
            }

            // 已识别事件
            recognizer.recognized.addEventListener { _, e ->
                val result = e.result
                when (result.reason) {
                    ResultReason.RecognizedSpeech -> {
                        println("Azure语音事件: 已识别(成功) - '${result.text}'")
                        
                        // 添加详细日志，跟踪事件发送
                        println("Azure语音事件: 准备发送recognized事件到Flutter, text='${result.text}', eventSink=${eventSink != null}")
                        
                        val map = mapOf(
                            "eventType" to "recognized",
                            "text" to result.text,
                            "offset" to result.offset,
                            "duration" to result.duration,
                            "status" to "success"
                        )
                        
                        // 使用主线程发送事件，避免线程问题
                        android.os.Handler(android.os.Looper.getMainLooper()).post {
                            try {
                                eventSink?.success(map)
                                println("Azure语音事件: recognized事件发送成功")
                            } catch (e: Exception) {
                                println("Azure语音事件: 发送recognized事件失败 - ${e.message}")
                            }
                        }
                    }
                    ResultReason.NoMatch -> {
                        println("Azure语音事件: 已识别(无匹配)")
                        val map = mapOf(
                            "eventType" to "recognized",
                            "status" to "noMatch",
                            "reason" to "没有识别到语音"
                        )
                        eventSink?.success(map)
                    }
                    else -> {
                        println("Azure语音事件: 已识别(其他) - ${result.reason}")
                        val map = mapOf(
                            "eventType" to "recognized",
                            "status" to "unknown",
                            "reason" to result.reason.toString()
                        )
                        eventSink?.success(map)
                    }
                }
            }

            // 取消事件
            recognizer.canceled.addEventListener { _, e ->
                if (e.reason == CancellationReason.Error) {
                    println("Azure语音事件: 取消(错误) - ${e.errorCode}: ${e.errorDetails}")
                    // 设置标志，下次需要完全重新初始化
                    needsFullReinitialize = true
                } else {
                    println("Azure语音事件: 取消 - ${e.reason}")
                }
                val map = mapOf(
                    "eventType" to "canceled",
                    "reason" to e.reason.toString(),
                    "errorCode" to (if (e.reason == CancellationReason.Error) e.errorCode.toString() else ""),
                    "errorDetails" to (if (e.reason == CancellationReason.Error) e.errorDetails else "")
                )
                eventSink?.success(map)
                stopRecognitionSemaphore.release()
            }

            // 会话停止事件
            recognizer.sessionStopped.addEventListener { _, _ ->
                println("Azure语音事件: 会话已停止")
                val map = mapOf(
                    "eventType" to "sessionStopped"
                )
                eventSink?.success(map)
                stopRecognitionSemaphore.release()
            }
            
            println("Azure语音事件监听器设置完成")
        }
    }

    // 开始连续识别
    private fun startContinuousRecognition() {
        println("Azure语音: 开始连续识别")
        try {
            // 检查麦克风权限
            val permissionGranted = checkMicrophonePermission()
            if (!permissionGranted) {
                println("Azure语音: 麦克风权限未授予")
                eventSink?.success(mapOf(
                    "eventType" to "permissionNeeded",
                    "permission" to "microphone",
                    "errorDetails" to "麦克风权限未授予，需要请求权限"
                ))
                return
            }
            
            // 如果需要完全重新初始化，先执行初始化
            if (needsFullReinitialize && lastSubscriptionKey.isNotEmpty() && lastRegion.isNotEmpty()) {
                disposeSpeechResources()
                initializeSpeechRecognizer(lastSubscriptionKey, lastRegion, lastLanguage)
                needsFullReinitialize = false
            }

            // 重置信号量状态
            while (stopRecognitionSemaphore.tryAcquire()) {
                // 消耗所有可能的许可
            }
            
            // 使用异步方式启动，不要阻塞UI线程
            val future = speechRecognizer?.startContinuousRecognitionAsync()
            
            // 使用线程处理异步结果
            Thread {
                try {
                    // 等待异步操作完成
                    future?.get()
                    
                    println("Azure语音: 连续识别异步启动成功")
                    // 通知Flutter端识别已开始
                    if (eventSink != null) {
                        android.os.Handler(android.os.Looper.getMainLooper()).post {
                            eventSink?.success(mapOf(
                                "eventType" to "recognizingStarted",
                                "status" to "started"
                            ))
                        }
                    }
                } catch (exception: Exception) {
                    println("Azure语音: 连续识别异步启动失败 - ${exception.message}")
                    // 标记需要重新初始化
                    needsFullReinitialize = true
                    if (eventSink != null) {
                        android.os.Handler(android.os.Looper.getMainLooper()).post {
                            eventSink?.success(mapOf(
                                "eventType" to "canceled",
                                "reason" to "Error",
                                "errorDetails" to "启动识别失败: ${exception.message}"
                            ))
                        }
                    }
                }
            }.start()
        } catch (e: Exception) {
            println("Azure语音: 启动连续识别失败 - ${e.message}")
            // 标记需要重新初始化
            needsFullReinitialize = true
            eventSink?.success(mapOf(
                "eventType" to "canceled",
                "reason" to "Error",
                "errorDetails" to "启动识别异常: ${e.message}"
            ))
            throw e
        }
    }

    // 检查麦克风权限
    private fun checkMicrophonePermission(): Boolean {
        try {
            val packageManager = context.packageManager
            val packageName = context.packageName
            val permission = android.Manifest.permission.RECORD_AUDIO
            val permissionCheck = packageManager.checkPermission(permission, packageName)
            
            val isGranted = permissionCheck == android.content.pm.PackageManager.PERMISSION_GRANTED
            println("Azure语音: 麦克风权限状态 = $isGranted")
            return isGranted
        } catch (e: Exception) {
            println("Azure语音: 检查麦克风权限时出错 - ${e.message}")
            return false
        }
    }

    // 停止连续识别
    private fun stopContinuousRecognition() {
        println("Azure语音: 尝试停止连续识别")
        try {
            // 使用异步方式停止，不阻塞UI线程
            val future = speechRecognizer?.stopContinuousRecognitionAsync()
            
            // 使用线程处理异步结果
            Thread {
                try {
                    // 等待异步操作完成
                    future?.get()
                    
                    println("Azure语音: 停止指令已异步发送成功")
                    
                    // 添加超时机制，最多等待3秒
                    if (!stopRecognitionSemaphore.tryAcquire(3, java.util.concurrent.TimeUnit.SECONDS)) {
                        println("Azure语音: 等待停止识别超时，强制发送停止事件")
                        // 手动发送一个停止事件
                        if (eventSink != null) {
                            android.os.Handler(android.os.Looper.getMainLooper()).post {
                                eventSink?.success(mapOf(
                                    "eventType" to "sessionStopped"
                                ))
                            }
                        }
                    } else {
                        println("Azure语音: 停止识别信号量已获取，正常完成")
                    }
                } catch (exception: Exception) {
                    println("Azure语音: 发送停止指令失败 - ${exception.message}")
                    // 标记需要完全重新初始化
                    needsFullReinitialize = true
                    if (eventSink != null) {
                        android.os.Handler(android.os.Looper.getMainLooper()).post {
                            eventSink?.success(mapOf(
                                "eventType" to "canceled",
                                "reason" to "Error",
                                "errorDetails" to "停止识别失败: ${exception.message}"
                            ))
                        }
                    }
                }
            }.start()
        } catch (e: Exception) {
            println("Azure语音: 停止识别异常 - ${e.message}")
            // 标记需要完全重新初始化
            needsFullReinitialize = true
            // 记录异常但不抛出，以避免Flutter端崩溃
            eventSink?.success(mapOf(
                "eventType" to "canceled",
                "reason" to "Error",
                "errorDetails" to "停止识别时发生错误: ${e.message}"
            ))
        }
    }

    // 释放资源
    private fun disposeSpeechResources() {
        println("Azure语音: 开始释放资源")
        try {
            // 尝试停止识别但不等待结果
            speechRecognizer?.stopContinuousRecognitionAsync()
            println("Azure语音: 已发送停止指令")
        } catch (e: Exception) {
            println("Azure语音: 释放资源时停止识别失败 - ${e.message}")
        }
        
        try {
            speechRecognizer?.close()
            println("Azure语音: 识别器已关闭")
        } catch (e: Exception) {
            println("Azure语音: 关闭识别器失败 - ${e.message}")
        }
        speechRecognizer = null
        
        try {
            audioConfig?.close()
            println("Azure语音: 音频配置已关闭")
        } catch (e: Exception) {
            println("Azure语音: 关闭音频配置失败 - ${e.message}")
        }
        audioConfig = null
        
        try {
            speechConfig?.close()
            println("Azure语音: 语音配置已关闭")
        } catch (e: Exception) {
            println("Azure语音: 关闭语音配置失败 - ${e.message}")
        }
        speechConfig = null
        
        println("Azure语音: 资源释放完成")
    }
} 