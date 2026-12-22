# iPhone 构建和验证

## 使用范围

此分支提供面向 iOS 15 及以上设备的实验版本。Android 的前台服务不适用于 iOS。监听时请在前台使用并保持亮屏。切换应用或锁屏导致应用进入后台时，独立监听会主动停止，返回后需要重新点「开始监听」。系统后台任务不能保证持续处理课堂消息，参见 [Apple 后台执行说明](https://developer.apple.com/forums/thread/685525)。

密钥通过系统钥匙串保存，仅限本机解锁时读取。关闭解析、清空密钥后保存可以移除。课表通过系统文件选择器导入，支持 1 MiB 以内的 UTF-8 CSV。课表、登录状态和设置不随构建包分发。Android 和 iOS 数据相互独立。

## 获取未签名 IPA

1. 打开 [iOS unsigned build](https://github.com/18751776273/course-helper-ai/actions/workflows/ios.yml)，进入需要的成功构建，在 Artifacts 下下载 iOS-unsigned。GitHub 下载工作流产物通常需要登录。产物保留 14 天，包含 IPA 和 SHA-256 文件。
2. 仓库维护者可点击 Run workflow 选择分支重新生成。使用 GitHub 托管的 macOS 环境，构建只需要仓库读取权限。无需上传个人 API 密钥或 Android 签名文件。
3. 未签名 IPA 用于产物检查和后续签名，无法直接安装到普通 iPhone。请使用自己的 Apple 开发者签名及匹配设备的描述文件。不要向第三方上传个人证书私钥。

## 在 Mac 上安装开发版

在安装了 Xcode、CocoaPods 和 Flutter 3.41.8 的 Mac 上检出主分支，在仓库根目录执行以下命令。

```sh
flutter pub get
(cd ios && pod install)
open ios/Runner.xcworkspace
```

在 Xcode 的 Runner 目标中选择 Signing & Capabilities，启用自动签名并选择自己的 Team。把 Bundle Identifier 改成自己账号下可用的唯一标识，选择已连接并信任的 iPhone 运行。地图等第三方能力可能要求对应应用标识的 SDK 授权。发布到 TestFlight 或 App Store 需要另行完成签名和分发配置。参见 [Flutter iOS 发布指南](https://docs.flutter.dev/deployment/ios)。

## 真机检查清单

- 首次启动和再次打开应用均能进入「课程」「答题」「账号」。
- 使用无效测试字符串验证钥匙串保存、重启回读和删除。测试时关闭自动提交。
- 在「文件」中取消选择、导入有效课表、尝试超限文件，确认有对应结果。
- 在获授权的测试课堂验证前台接收消息、切后台停止、返回后手动重启。确认没有重复处理。
- 构建通过仅代表应用已编译和打包，签名、真机启动、钥匙串、第三方 SDK 和真实课堂仍需逐项验收。