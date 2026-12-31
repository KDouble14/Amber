package io.github.kdouble14.amber

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // pub 插件由 GeneratedPluginRegistrant 自动注册；amber/media 是本项目自己的原生通道
        flutterEngine.plugins.add(AmberMediaPlugin())
        // amber/onnx：端上 Chinese-CLIP 文字编码器（M4 离线语义，onnxruntime-android）
        AmberOnnxPlugin().also { it.attach(flutterEngine) }
    }
}
