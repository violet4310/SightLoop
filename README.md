<p align="center"><img src="Assets/SightLoop.png" width="92" alt="SightLoop"></p>
<h1 align="center">SightLoop</h1>
<p align="center"><b>Give AI the mouse. Keep the last word.</b></p>
<p align="center"><a href="https://github.com/violet4310/SightLoop/releases/latest">Download for Apple Silicon</a> · <a href="README.zh-CN.md">简体中文</a> · <a href="LICENSE">MIT</a></p>

Inspired by **Skydive**, we wanted to see how far we could get with an off-the-shelf vision model. Could you steer an AI working on your Mac as naturally as you'd redirect a teammate sitting next to you?

**SightLoop** lives in a floating bar. It sees your screen and uses your mouse and keyboard. The first click can land while the model is still streaming the next move. Change your mind? Press **⌃⌥Space**, type a correction and let it pick up from there.

## At 1.29 s it clicked. At 1.30 s we changed our minds.

> “Write Friday at 3 PM in the orange note. Include the number on screen.”<br>
> “Wait. Use the teal note, Saturday at 10 AM. Leave orange blank.”

![SightLoop switches notes after an interruption, then checks the time and on-screen number](docs/interrupt.gif)

**The hard part was leaving the orange note blank.** The cursor was already there. One more step from the old plan would put the text in the wrong place. SightLoop dropped the old plan, looked again, switched to teal and typed “周六 10:00 · 3449”. By **4.34 s**, both notes passed the check.

These are timestamps from one DeepSeek Flash run on a simulated canvas. The random number appeared only on screen. A script injected the correction after the first click and checked both notes independently. Playback is slowed for readability. [Run it yourself](Examples/README.md).

## How does a Mac act while the model is still thinking?

- **Watch locally at up to 30 FPS.** Send snapshots on demand, with a closer crop when the model needs to read fine print.
- **Think and act in parallel.** The first validated action can run as the next one streams in. A major screen change triggers a fresh look. An interruption invalidates late replies.
- **Work across apps with pixels, clicks and keystrokes.** No per-app scripts. Swap models by implementing the [Brain protocol](Sources/LoopCore/Contracts.swift).

Native Swift 6 · Zero third-party dependencies · MIT licensed

## Try it in a minute

1. [Download the macOS app](https://github.com/violet4310/SightLoop/releases/latest), unzip it and move SightLoop to Applications. Requires macOS 14+ on Apple Silicon. The build is ad hoc signed and has no Apple notarization. Gatekeeper may block it. You can also [build from source](#build-from-source).
2. Open the floating bar and click the arrow in **演示** (Demo). This offline rehearsal needs no account, network, screen capture or control permissions. The current UI is in Chinese.
3. For real tasks, click **演示 → 真实桌面** (Desktop). Enter [your own DeepSeek key](https://platform.deepseek.com/api_keys) and choose **保存到钥匙串** (Save to Keychain). **测试连接** checks model access without sending screenshots.
4. Use **检查权限** to grant Screen Recording and Accessibility in System Settings. Reopen the app if prompted. Click **完成**, open a blank note and ask SightLoop to type a short greeting and check it.

**Control + Option + Space** pauses the task. Type a correction and press Return to resume, or leave it blank to keep the goal. **Control + Option + Esc** stops it. The app also tries to pause on outside clicks, scrolling or key presses. Events already sent to macOS cannot be undone.

## How it works

SightLoop can execute the first complete, validated action while the model is still streaming the rest. Capture continues locally. A new instruction cancels the active plan and invalidates delayed responses. Only one plan can drive the mouse and keyboard at a time.

| Component | Responsibility |
| --- | --- |
| [Eyes](Sources/LoopCore/ScreenEyes.swift) | ScreenCaptureKit samples the main display at up to 30 FPS. Keeps the latest frame, measures change locally and encodes a JPEG on demand. |
| [Brain](Sources/LoopCore/Brain.swift) | Streams up to six steps per turn from DeepSeek Flash. Implement the [Brain protocol](Sources/LoopCore/Contracts.swift) to use another model. |
| [Hands](Sources/LoopCore/KeyboardHands.swift) | Sends native mouse and keyboard events. Works from screen coordinates without app-specific scripts, DOM access or clipboard pasting. |
| [Harness](Sources/LoopCore/Harness.swift) | Checks for stale plans before actions, handles interruptions and requires a separate observation turn before accepting completion. |

The model sees snapshots at request time. It can ask for a detailed crop on the next turn. The current app supports text interruptions on the main display.

## Privacy and control

- Desktop mode sends your instructions, recent actions (including typed text), feedback and selected main-display images to DeepSeek. Notifications and other windows may be visible. API usage is billed to your account.
- Saved keys live in your macOS login Keychain and persist across launches. Remove or replace them in Desktop settings. Launching the executable with `DEEPSEEK_API_KEY` also works when no key is saved.
- Run under supervision on a clean desktop. Screen changes can be missed, on-screen instructions can mislead the model, and keyboard input follows focus. Confirmation for sensitive actions relies on the model. Pause before entering secrets and keep irreversible tasks out of the session.

## Build from source

Use macOS 14+ and Xcode or Command Line Tools with Swift 6. There are no third-party package dependencies.

```sh
git clone https://github.com/violet4310/SightLoop.git
cd SightLoop
./swift-local test
./build-app.sh
open dist/SightLoop.app
```

The default tests use synthetic frames and intercepted input events. They make no model calls and send no real clicks. For a manual test on a real window, see [WindowCheck](Examples/WindowCheck.md).

## License

[MIT](LICENSE) © 2026 violet4310
