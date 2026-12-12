# SuperXD 建桥版

面向**上海建桥学院**学生的非官方校园应用，在手机上同步课表和成绩、查看校方通知。只支持建桥，不需要选校、下载教务插件或填写教务地址。

**建桥版维护与适配：[过冰客](https://github.com/guobingke)** · 原作者：Galaxyous · [原项目](https://github.com/huverse/SuperXD)

[常见问题](docs/faq.md) · [建桥版源码](https://github.com/guobingke/SuperXD) · [反馈问题](https://github.com/guobingke/SuperXD/issues/new) · [查看发布情况](https://github.com/guobingke/SuperXD/releases)

## 第一次使用

1. 阅读并同意协议，点「登录建桥工作台并同步」，在[校方工作台](https://my.gench.edu.cn/)完成统一身份认证，无需另设教务密码。
2. 首次同步会读取课表、开学日和已公布的成绩。之后点「今天」右上角的同步按钮可一起刷新；在「学业 → 成绩」点「同步」只更新成绩。
3. 「消息」页显示校方手机工作台。若未自动定位到公告，直接在网页里点「通知公告」。

课表和成绩按学号保存在本机，退出应用账号不会注销校方网页。请使用自己的设备。校方网页临时不可用时，可[从电脑离线导入课表](docs/faq.md#离线导入)。教务数据与公告以学校公布的内容为准。

## 安装与更新

是否有可下载的安装包，以本仓库的 [Releases](https://github.com/guobingke/SuperXD/releases) 为准。工作流产物和草稿不代表已经发布。

- **Android 11 及以上**：建桥版提供 arm64-v8a 正式 APK， 沿用建桥版原有正式签名。覆盖更新要求包名、签名一致，不能假定可覆盖原项目或其他人自行签名的安装包。
- **iOS 16 及以上**：`*-ios-unsigned.ipa` 是未签名真机包，不能直接安装。安装和更新都需要自行签名，签名时还要处理小组件扩展。

## 维护者：从同一提交构建双端

以下用 `1.0.0-gench.2`、构建号 `54` 举例。实际出包时请两端一起替换，构建号应高于上一版。

1. **先固定提交。** 确认本地工作区干净、与建桥版远端 `main` 指向同一提交。先为该提交创建并推送轻量标签 `v1.0.0-gench.2`，再开始双端构建。不要移动已有发布标签。
2. **本地构建 Android。** 使用 Flutter 3.47.2、JDK 17 和 Android SDK。将环境变量 `ORG_GRADLE_PROJECT_superxdSigningProperties` 指向仓库外已有的正式签名配置文件，密钥和配置都不要提交。执行：

   ```sh
   flutter pub get --enforce-lockfile
   flutter build apk --release --no-pub --flavor production --split-per-abi --target-platform android-arm64 --build-name=1.0.0-gench.2 --build-number=54
   ```

   在 `build/app/outputs/flutter-apk/` 找到 APK，用 `apksigner verify --print-certs <APK路径>` 核对签名证书与建桥版上一版一致。

3. **手动构建 iOS。** 在 Actions 选择[建桥版 iOS 未签名包](.github/workflows/gench-ios.yml)，从 **main** 运行，填 `version=1.0.0-gench.2`（不带 `v`）和 `build_number=54`。工作流检查标签是否指向本次运行的提交，生成未签名 IPA 和 SHA-256 校验文件，只向对应的 Release 草稿添加附件，不自动发布或覆盖已有文件。iOS 包内短版本号为 `1.0.0`，完整版本见文件名。
4. **核对草稿。** 将同一提交的正式 APK 和校验文件加入同一草稿，复核版本、签名、校验值与下方素材授权，再由维护者决定是否发布。

## 版权与许可

SuperXD 版权所有 (C) 2026 Galaxyous。建桥版沿用 [GNU GPL v3.0](LICENSE)，保留原作者及其他贡献者的版权和许可声明。修改、再分发时请按许可提供对应源码。

字体、第三方 SDK 和其他依赖按各自的许可或使用条款提供，详见[第三方声明](assets/third_party_notices.txt)。
