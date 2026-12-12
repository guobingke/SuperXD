# SuperXD 建桥版

面向**上海建桥学院**学生的非官方校园应用，在手机上同步课表和成绩、查看校方通知。只支持建桥，不需要选校、下载教务插件或填写教务地址。

**建桥版维护与适配：[过冰客](https://github.com/guobingke)** · 原作者：Galaxyous · [原项目](https://github.com/huverse/SuperXD)

[常见问题](docs/faq.md) · [建桥版源码](https://github.com/guobingke/SuperXD) · [反馈问题](https://github.com/guobingke/SuperXD/issues/new) · [查看发布情况](https://github.com/guobingke/SuperXD/releases)

## 第一次使用

1. 阅读并同意协议，点「登录建桥工作台并同步」，在[校方工作台](https://my.gench.edu.cn/)完成统一身份认证，无需另设教务密码。
2. 首次同步会读取课表、开学日和已公布的成绩。之后点「今天」右上角的同步按钮可一起刷新；在「学业 → 成绩」点「同步」只更新成绩。
3. 首次进入「消息」时点「同步公告」，核对学号后即可查看校方公告列表。以后进入时先显示本机缓存，距上次同步超过 10 分钟时自动刷新列表。需要认证时才会显示工作台登录页。同步列表不会打开公告；**点开未读公告时，校方会将该条标记为已读**。

课表、成绩和公告按学号保存在本机。每个学号最多保留 100 条公告的标题、来源、日期（若有）、已读状态，以及点开后保存的纯文本正文，离线也能查阅。附件请以校方原文为准。[公告与蓝牙分享说明](docs/faq.md#校内公告)

退出应用账号不会注销校方网页。请使用自己的设备。校方网页临时不可用时，可[从电脑离线导入课表](docs/faq.md#离线导入)。教务数据与公告以学校公布的内容为准。

## 安装与更新

是否有可下载的安装包，以本仓库的 [Releases](https://github.com/guobingke/SuperXD/releases) 为准。工作流产物和草稿不代表已经发布。

建桥版只发布 **Android 11 及以上（arm64-v8a）** 的正式签名 APK。覆盖更新要求包名、签名一致，不能直接覆盖调试版。

## 维护者：构建 Android 安装包

1. **固定版本和提交。** 在 pubspec.yaml 更新版本号，构建号应高于上一版。确认工作区干净，发布标签应指向所用提交，不移动已有标签。
2. **本地构建 Android。** 使用 Flutter 3.47.2、JDK 17 和 Android SDK。将环境变量 `ORG_GRADLE_PROJECT_superxdSigningProperties` 指向仓库外已有的正式签名配置文件，密钥和配置都不要提交。执行：

   ```sh
   flutter pub get --enforce-lockfile
   flutter build apk --release --no-pub --flavor production --split-per-abi --target-platform android-arm64
   ```

   在 `build/app/outputs/flutter-apk/` 找到 APK，用 `apksigner verify --print-certs <APK路径>` 核对签名证书与建桥版上一版一致。

3. **核对草稿。** 只附上同一提交的正式 APK 和 SHA-256 校验文件，复核版本、签名、校验值和素材授权后再发布。

## 版权与许可

SuperXD 版权所有 (C) 2026 Galaxyous。建桥版沿用 [GNU GPL v3.0](LICENSE)，保留原作者及其他贡献者的版权和许可声明。修改、再分发时请按许可提供对应源码。

字体、第三方 SDK 和其他依赖按各自的许可或使用条款提供，详见[第三方声明](assets/third_party_notices.txt)。
