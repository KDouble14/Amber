# Flutter 自带的 flutter_proguard_rules.pro 会由 Gradle 插件自动合并，这里只放项目需要的补充规则。

# google_mlkit_text_recognition 的 Kotlin 代码同时 import 了四种非拉丁脚本的 Options 类，
# 但宿主只打包了中文模型；R8 会为其余三种报 "Missing class"。它们不会被实际调用，忽略即可。
-dontwarn com.google.mlkit.vision.text.devanagari.**
-dontwarn com.google.mlkit.vision.text.japanese.**
-dontwarn com.google.mlkit.vision.text.korean.**

# ML Kit 自带 consumer rules，这里再保险一下
-keep class com.google.mlkit.** { *; }
-dontwarn com.google.mlkit.**
