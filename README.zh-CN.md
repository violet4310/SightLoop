<p align="center"><img src="Assets/SightLoop.png" width="92" alt="SightLoop"></p>
<h1 align="center">SightLoop</h1>
<p align="center"><b>鼠标交给 AI，主意随时改。</b></p>
<p align="center"><a href="https://github.com/violet4310/SightLoop/releases/latest">下载 Apple Silicon 版</a> · <a href="README.md">English</a> · <a href="LICENSE">MIT</a></p>

**Skydive** 给了我们一个灵感。只用现成的多模态模型，能不能做出一个随时能打断的 Mac Agent？就像坐在同事旁边，看他刚点下鼠标，你马上补一句「等等，换一个」。

**SightLoop** 把这个体验装进了 Mac 屏幕底部的一条悬浮栏。它看屏幕、点鼠标、敲键盘。模型还在生成后面的步骤，第一下点击就能先执行。想改口？按 **⌃⌥空格**，补一句，接着干。

## 1.29 秒，它点了。1.30 秒，我们反悔了。

> “在橙色便签上写周五下午三点，带上画面里的编号。”<br>
> “等一下，改到青色便签，周六上午十点。橙色留空。”

![第一次点击后插话，助手改写青色便签并核对编号](docs/interrupt.gif)

**最难的是让橙色便签保持空白。** 光标已经落在橙色便签里，接下来只要多执行一步，字就写错地方了。SightLoop 丢掉旧计划，重新看图，切到青色便签，写下「周六 10:00 · 3449」。到 **4.34 秒**，两张便签都通过了核验。

这是 DeepSeek Flash 在模拟画布上的一次实测。编号随机生成，只出现在画面里。脚本在首次点击后注入改口指令，结束时独立检查两张便签。时间为这次运行的时间戳，回放已放慢。[自己跑一遍](Examples/README.md)

## 一个普通模型，怎么做到边看、边想、边动？

- **本地最高 30 FPS，云端按需看图。** 始终保留最新帧，推理时再发送截图。字太小，模型还能要求局部放大。
- **动作逐条执行，计划随时作废。** 第一条动作通过校验就能执行。画面明显变化时重新观察，用户改口后旧回复失效。
- **只靠画面和键鼠跨应用。** 没有应用专用脚本。换模型只需接入一个 [Brain 协议](Sources/LoopCore/Contracts.swift)。

原生 Swift 6 · 零第三方包依赖 · MIT 开源。当前支持 macOS 14+ 主屏操作与文字插话。

## 第一次打开

1. 下载 [Apple Silicon 版压缩包](https://github.com/violet4310/SightLoop/releases/latest)，解压后把 `SightLoop.app` 拖到「应用程序」并打开。只有源码时请按下方说明构建。预编译版使用临时签名，尚未经过 Apple 公证，其他 Mac 上可能受到 Gatekeeper 限制。
2. 默认进入「演示」。点悬浮条的箭头即可试用模拟便签。离线演示无需注册、密钥、联网或桌面操作权限。
3. 要操作电脑，点「演示」→「真实桌面」，使用[自己的 DeepSeek API Key](https://platform.deepseek.com/api_keys)，粘贴一次并点「保存到钥匙串」。可点「测试连接」确认 [模型列表](https://api-docs.deepseek.com/zh-cn/api/list-models/) 中包含 DeepSeek Flash。此检查不上传截图，不验证余额或桌面权限。
4. 点「检查权限」，按 macOS 提示在「隐私与安全性」允许屏幕录制和辅助功能，必要时退出并重开。授权对应具体应用，升级签名发生变化时系统可能要求再次确认。
5. 选择「完成」。下次启动会恢复上次模式，桌面模式自动读取密钥，始终等待你主动提交任务。模型调用费用由各自的 DeepSeek 账号承担。

## 密钥管理

- 密钥只保存在当前用户的 macOS 登录钥匙串，项目、偏好设置、发布包均不携带密钥。移动应用不会把密钥带到别人的 Mac。更换电脑或用户时需重新配置。删除应用不会删除钥匙串项。
- 在「桌面」设置中可以测试连接、更换或移除本机密钥。移除不会吊销云端密钥。密钥如出现在聊天、截图或提交记录中，建议在 DeepSeek 后台撤销旧密钥，再在此处更换。
- 也支持从设置了 `DEEPSEEK_API_KEY` 的终端直接启动应用内可执行文件。本机已保存密钥优先，没有时才使用环境变量。应用不会自动保存环境变量，不扫描项目里的 `.env`，不需要修改源码或配置文件。
- 钥匙串操作失败时先检查登录钥匙串是否锁定。重建或更换应用签名后，macOS 可能询问是否允许访问该项。请核对应用来源后再操作。
- 也可使用下列终端入口。配置命令从终端隐藏输入读取，先验证后保存，并选择桌面模式。检查命令只读本机钥匙串，不向终端输出完整密钥。

```sh
dist/SightLoop.app/Contents/MacOS/SightLoop --configure
dist/SightLoop.app/Contents/MacOS/SightLoop --check-connection
```

## 从源码构建

macOS 14+，安装包含 Swift 6 的 Xcode 或 Command Line Tools。从项目根目录执行

```sh
./swift-local test
./build-app.sh
open dist/SightLoop.app
```

可用环境变量 `SIGN_IDENTITY` 指定自己的签名身份。运行 `SIGHTLOOP_TEST_KEYCHAIN=1 ./swift-local test` 可额外验证系统钥匙串读写，使用独立随机测试项并在结束后移除。

### 悬浮条

打开后，屏幕底部是一个 432 × 56 点的半透明输入条。拖动左侧光标图案可移动。按回车或点击箭头提交，执行时自动缩为 292 × 50 点。空闲时点菜单栏图标可收起或唤回，也可以按 Esc 收起。结果只显示一行，点它可查看完整内容和上次画面。点「演示」或「桌面」可打开模式设置和任务记录。

- 建议先打开一张空白便签再点悬浮条，输入「在当前空白便签写入 今天是晴天，核对后告诉我结果」。开始后悬浮条显示进度、暂停与停止按钮。避免在多屏、机密页面、不可撤销操作或不受信任的内容上试运行。
- **⌃⌥空格** 暂停并插话，输入新要求后继续。留空继续会保留原目标。**⌃⌥Esc** 停止。也可点菜单栏图标暂停。真实运行时检测到其他来源的鼠标点击、滚动或按键也会尝试暂停。也可以直接点悬浮条上的方块停止。已经发出的系统事件无法撤销。

真实模式会向 DeepSeek 发送用户指令、近期投递记录（输入文字最多保留前 100 个字符）、反馈和模型需要的主屏 JPEG，可附加局部高清图。通知与其他窗口可能包含私人信息。最近一次推理图与会话记录留在进程内供查看，新任务重置。机密输入请先暂停并自行完成。真实模式需要联网并使用你的 API 额度。

**操作边界**　键鼠事件直接作用于系统当前焦点。敏感操作前询问由模型提示词约束，程序没有办法仅根据坐标判断点击的业务含义。画面采样可能漏掉小区域变化，焦点变化、网络延迟、键盘布局和应用对合成事件的兼容性仍可能造成误操作。建议在隔离的桌面会话中有人监督地运行。

## 不调用外部模型的实机验收

[单窗口实测入口](Examples/WindowCheck.md) 使用 SightLoop 的 ScreenCaptureKit、Harness、动作解析和 CGEvent，由外部操作者逐轮查看 JPEG 并提交下一批动作。可在命令行独立运行。该入口无需 API Key，会操作真实窗口并把截图写到指定文件。

## 四个模块

| 入口 | 运行机制 |
| --- | --- |
| [Eyes](Sources/LoopCore/ScreenEyes.swift) | ScreenCaptureKit 采集主屏原生分辨率，最高 30 FPS。串行回调提取 128 × 72 亮度样本，锁内覆盖最新帧。推理时按需编码，长边在 1024、1152、1440、1920 间切换。zoom 从同一帧原图裁切，长边上限 1600。 |
| [Brain](Sources/LoopCore/Brain.swift) | DeepSeek Flash，关闭 thinking，Chat Completions SSE。按换行增量解析 JSON，每轮最多六条。返回坐标按本轮全屏截图的实际像素校验，在模型接口层转为内部千分坐标。更换模型实现 [Brain 协议](Sources/LoopCore/Contracts.swift) 即可，保持统一的 Step 流。 |
| [Hands](Sources/LoopCore/KeyboardHands.swift) | 只使用 CGEvent 模拟 move、click、double、right、drag、scroll、key、type。坐标为主屏左上到右下 0…1000，按键采用美式虚拟键位。Unicode 分块直接输入，不改剪贴板。 |
| [Harness](Sources/LoopCore/Harness.swift) | 主 actor 管理目标、版本号、取消、执行和短期反馈。独立任务接收模型流，首条完整动作即可执行。采集与收流并行，键鼠顺序投递，后续推理使用更新后的画面。 |

每次执行前检查推理依据，超过 20 秒或超过 3.5% 样本显著变化就丢弃后续计划。动作之间留 85 ms 给系统刷新。每轮等待两个安静采样点，上限约 650 ms。静止画面可复用同一帧。连续四个动作轮次几乎无变化，或连续推理 40 轮，暂停交给用户。暂停、停止和改口取消模型生产者和执行任务，拖动中断会发送松开事件。网络中断不自动重放动作。

模型可输出 zoom、wait、ask、done 四种调度指令。ask 暂停并保留上下文，done 需要独立观察轮。每次只保留一条有效推理流，不并发执行冲突计划。画面变化只在本地比较，普通模型不会在同一条已发送的请求中看到后续帧。

## 验证

`./swift-local test` 使用合成图、模拟模型和截获 CGEvent 的接收器，不调用云端或操作真实桌面。图像测试需要系统图像服务可用。覆盖流式分片、非法动作、提前执行、取消与迟到回复、旧画面重看、局部高清、暂停恢复、坐标和中文输入、拖动释放。GUI 与真实模型联调可按上面的运行步骤复现。

接口依据见 [DeepSeek 图像理解](https://api-docs.deepseek.com/zh-cn/guides/vision/)、[Chat Completions](https://api-docs.deepseek.com/api/create-chat-completion/) 和 [Apple ScreenCaptureKit](https://developer.apple.com/documentation/screencapturekit/capturing-screen-content-in-macos)。

## 许可

[MIT](LICENSE) © 2026 violet4310
