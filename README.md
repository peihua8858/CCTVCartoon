# 央视动画播放器

Flutter 共享应用，支持 Android 与 HarmonyOS：自动读取央视动画官方目录，解析公开分集，并通过原生播放器播放公开 HLS。

## Android 运行与构建

工程使用标准 Flutter Gradle 插件，可直接在 Android Studio 中选择设备后运行，或执行：

```bash
flutter run
```

签名 release 包时在项目根目录执行：

```bash
bash scripts/build_android.sh
```

脚本会依次提示输入密钥库密码和密钥密码（均为 `testkey` 时分别输入），使用 `android/keystores/KeyStores` 和别名 `testkey` 生成：

```text
build/cctv-animation-release.apk
```

密码也可通过 `CCTV_KEYSTORE_PASSWORD`、`CCTV_KEY_PASSWORD` 环境变量提供；别名默认 `testkey`，可用 `CCTV_KEY_ALIAS` 覆盖。脚本不会把密码写入工程。

## HarmonyOS 构建

Windows 下进入项目目录，在 CMD 或 PowerShell 中执行：

```bat
scripts\build_ohos.bat
```

也可以直接双击 `scripts\build_ohos.bat` 构建 debug；构建 release 使用：

```bat
scripts\build_ohos.bat release
```

在 Git Bash 中仍可执行 `bash scripts/build_ohos.sh [debug|release]`。两种方式都要求先将标准环境变量 `FLUTTER_ROOT` 指向 **Flutter-OHOS 分支**的 SDK 根目录。本工程使用与已安装 HarmonyOS API 20 SDK 匹配的 Flutter-OHOS 3.22.1 初始版工具链：

```bat
set FLUTTER_ROOT=D:\WorkSpace\flutter-ohos-3.27.5
set DEVECO_SDK_HOME=C:\Program Files\Huawei\DevEco Studio\sdk
```

Flutter-OHOS 3.41 的嵌入层引用了 API 26 类型，不能直接使用 API 20 SDK 编译；使用 3.41 时需要同时安装 DevEco Studio 26 与 HarmonyOS API 26 SDK。构建脚本会使用 DevEco 自带 hvigor，并生成项目本地 ohpm 启动器以兼容 Windows Node 24。

默认输出 `build/cctv-animation-debug.hap`。未配置签名时产物明确标记为 unsigned，不能直接安装；请在 DevEco Studio 中打开 `ohos` 工程，通过 `File > Project Structure > Signing Configs` 勾选 `Automatically generate signature` 后重新构建。普通 Flutter SDK 不支持 `flutter build hap`，也不能用于替代 Flutter-OHOS SDK。
