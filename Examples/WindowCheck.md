# 在单个真实窗口上逐轮实测

此命令行入口把人工判断或当前对话中的模型作为 Brain。它通过 ScreenCaptureKit **仅采集指定窗口**，每轮覆盖指定 JPEG 文件，等待标准输入中的动作，再由 Harness 调度 KeyboardHands 发送系统键鼠事件。整个入口没有 HTTP 客户端调用。终端进程的录屏和辅助功能权限与独立发布的 SightLoop.app 可能不同。

在 SightLoop 根目录执行以下命令。示例要求计算器已经打开，且当前没有未完成的输入。只在专用测试窗口使用，指定的输出文件会被覆盖。

```sh
./swift-local build -c release --product WindowCheck
"$(./swift-local build -c release --show-bin-path)/WindowCheck" com.apple.calculator .build/Calculator.jpg
```

每次显示 FRAME 后查看该图，输入一行包含 1 到 6 条操作的 JSON 数组。点击坐标按 JPEG 左上角开始的实际像素给出。空行可刷新，输入超过 20 秒后旧图对应的动作自动过期。只能点击指定窗口的可见点，数字键需目标应用在前台。窗口移动、被关闭或落点被其他窗口遮住都会中止。避免把终端窗口挡在目标按钮上。使用 Ctrl-C 或关闭输入结束测试。

```json
[{"op":"wait","ms":300}]
[{"op":"done","text":"完成核验"}]
```

命令行按调用方提供的 bundle ID 选择已打开的窗口。它不读取应用控件树，也没有内置计算器按键位置或计算逻辑。独立应用默认的主屏采集和云端推理路径不变。
