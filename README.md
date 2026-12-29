# Verba TV

一个面向 Android TV 和 Google TV 的独立应用。用遥控器浏览 YouTube 首页、搜索视频、查看订阅动态或选择订阅频道。视频在电视上由 Media3 播放，译文跟随本机播放器的时间轴。

## 安装和登录

1. 将构建生成的 `youtube-tv-debug.apk` 安装到 Android TV 6.0 或更新版本，从电视启动器打开「Verba TV」。
2. 支持账号登录的版本会在左栏显示「登录」。用遥控器点一次，电视会向 Google 申请配对码，并显示二维码和一次性代码。
3. 用手机扫描二维码，或打开电视显示的 Google 验证网址，输入一次性代码，选择自己的 Google 账号并确认授权。手机提示登录时，在 Google 页面输入账号和密码。配对成功后电视会自动刷新。应用使用 YouTube 只读权限，授权令牌保存在电视的 Android Keystore 加密存储中。[Google 电视设备授权指南](https://developers.google.com/identity/protocols/oauth2/limited-input-device)
4. 首页收到 YouTube 个性化推荐时显示「为你推荐」。如果电视接口拒绝访问，应用会用已授权的 YouTube Data API 读取订阅频道的公开视频，标题显示「来自订阅频道」。在首页或「订阅」选择「我的订阅频道」可直接按频道浏览。游客也可以搜索公开视频。[YouTube 订阅接口](https://developers.google.com/youtube/data/reference/rest/v3/subscriptions/list)

如果电视提示当前版本尚未开通 Google 登录，这个安装包只能以访客身份使用。需要安装发布方已配置 Google 登录的版本才能配对。

## 使用 AI 字幕

1. 打开「字幕设置」，填写支持 OpenAI Chat Completions 协议的 HTTPS 服务地址和 API 密钥。在「模型」中从服务获取可用模型并选择，也可以手动输入模型 ID。服务地址可以包含 `/v1`，也可以使用完整的 `/chat/completions` 地址。
2. 选择目标语言和「双语」或「仅译文」。默认目标语言是简体中文。开启翻译后，英文字幕文本会分批发给所选模型，可能产生模型服务费用。
3. 播放视频时，应用先选人工英文字幕，再选 YouTube 自动生成的英文字幕，也支持英美等地区变体。视频开始后在后台读取字幕，优先翻译正在看的几句，再陆续补齐后面的内容。快进或快退后会调整翻译优先级。
4. 按遥控器确定键显示播放控件，进入「CC 字幕」查看字幕来源、翻译进度、切换模式或重试。等待译文时显示英文。翻译结果按视频、字幕轨、服务地址、模型和目标语言缓存在电视上。

没有英文字幕时会提示字幕不可用。播放需要 YouTube 为当前账号和设备请求提供可用的 HLS、DASH 或直接媒体地址。遇到登录验证、地区限制或不支持的媒体格式时，播放器会显示原因。YouTube 电视端的推荐和播放接口可能随服务更新而变化。

## 构建和测试

在仓库根目录使用 JDK 17 和 Android SDK 36 运行：

```powershell
.\gradlew.bat :youtube-tv:assembleDebug :youtube-tv:lintDebug :youtube-tv:checkFixtures
```

安装包位于 `youtube-tv/build/outputs/apk/debug/youtube-tv-debug.apk`。字幕与目录回归测试使用本地样本，可覆盖人工字幕优先、ASR 回退、按时间显示、跳转、缓存、模型返回乱序和限流。

发行带登录功能的安装包时，由发布方为这款应用启用 YouTube Data API v3，注册「电视和受限输入设备」类型的 Google OAuth 客户端，并配置 YouTube 只读权限。外部应用处于测试阶段时，发布方需把获准试用的 Google 账号加入测试名单。[Google OAuth 客户端管理](https://support.google.com/cloud/answer/15549257)

发布方可从 Google 控制台下载该电视客户端的 JSON，保存在本机。若存入 Git 已忽略的 `.local-tools/youtube-tv/oauth-client.json`，请在仓库根目录的 `local.properties` 添加以下配置。

```properties
youtubeTvOAuthClientFile=.local-tools/youtube-tv/oauth-client.json
```

路径可以相对仓库根目录，也可以使用绝对路径。在 Windows 上可用正斜杠。构建时会读取 JSON 的 `installed.client_id` 和 `installed.client_secret`。发布方也可在用户级 `gradle.properties` 同时设置 `youtubeTvClientId` 和 `youtubeTvClientSecret`，这组配置优先生效。

重新构建并安装后，观众即可用自己的 Google 账号扫码授权。未指定发布方配置时，构建产物为访客版。显式指定的文件缺失或内容有误时，构建会提示发布方修正配置。
