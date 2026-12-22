# 课程助手 AI

基于 [AneryCoft/course_helper 1.2.7](https://github.com/AneryCoft/course_helper/tree/57b502c9f751d4919a9e8da17475689e6eea226d) 的独立修改版，保留上游署名并按 [GPL-3.0](LICENSE) 分发。项目使用 Flutter，面向雨课堂和学习通。AI 辅助功能用于雨课堂。

**[下载 Android 安装包](https://github.com/18751776273/course-helper-ai/releases/latest)** · [安装、设置和构建](AI-README.md) · [上游项目说明](UPSTREAM.md)

## Android

1. 在 Releases 下载 APK。1.2.9 AI 版可直接覆盖 1.2.8 AI 版，和上游应用使用不同包名。更新会中断当前监听。
2. 在「账号」中选择雨课堂、服务器和登录账号。在「课程」右上角配置自己的 DeepSeek API 密钥。
3. 在「答题」点击「开始监听」，等记录显示「正在监听」后再切换应用。停止时点「停止监听」。一加手机建议开启通知，并在应用详情的耗电管理中选择「完全允许后台行为」。

## 数据与使用范围

启用解析后，题面及可用题图由设备直发 DeepSeek 官方 API，按密钥所属账户计费。安装包不附带个人密钥。启用自动提交会依次处理全部已登录的雨课堂账号，使用前请核对设置。请仅在获得授权并符合课程要求的场景使用。模型可能答错，网络或系统后台限制也可能造成漏题。

Android 1.2.9 的应用内更新检查仍指向上游，请以本仓库的 Releases 为准。构建时须配置自己的签名，地图等第三方功能可能需要另行申请与应用标识对应的授权。

## iOS

[iOS 构建与安装说明](docs/iOS.md) · [GitHub Actions 构建记录](https://github.com/18751776273/course-helper-ai/actions/workflows/ios.yml)

主分支提供 iOS 15+ 实验性适配，支持系统钥匙串和 CSV 文件选择。课堂监听需要亮屏并保持前台，进入后台后会停止。构建生成未签名 IPA，需要自行签名才能在 iPhone 上安装。尚未通过真机验证。