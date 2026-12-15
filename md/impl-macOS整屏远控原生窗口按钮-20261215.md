# macOS 整屏远控原生窗口按钮实施记录

## 任务概述

修复 macOS 原生客户端整屏远控窗口没有红黄绿系统按钮的问题。网页端已有缩放、记住连接信息和三色按钮功能保持不变。

## 文件变更

- ProxyWindowController.swift 在识别整屏桌面后恢复原生标题栏，保护全屏切换和还原窗口尺寸，桌面窗口手动缩放不再发送远端调整尺寸请求。视频、鼠标和文件拖放使用一致的等比显示区域，黑边不接受新的点击和滚动，已开始的拖动可在边界释放。
- FullDesktopWindowPresentation.swift 集中处理系统按钮、内容与外框换算、等比视频区域和坐标计算。
- Package.swift 增加 OpenUUAppTests 测试目标。
- FullDesktopWindowTests.swift 提供十项离线回归测试，不连接真实设备。
- scripts/test-macos-fullscreen.swift 提供独立 AppKit 测试窗口，验证实际的系统全屏动画、还原尺寸、最小化和关闭，需要在可激活的图形应用进程内运行。
- LiveDockIconExtractor.swift 将等价的颜色距离计算拆为 Int 中间变量，解决 Swift 6.2.4 类型推断超时。
- Cargo.lock 同步 openuu-coord 工作区版本为 0.11.0。
- README.md 与 README.zh-CN.md 同步功能、重建要求和权限提示。

## 核心行为

- 红色按钮关闭本地远控桌面窗口，调用已有 windowClosedByUser 流程，不向远端应用发送退出快捷键。
- 黄色按钮沿用 AppKit 最小化。
- 绿色按钮绑定 NSWindow.toggleFullScreen，整屏窗口启用 fullScreenPrimary。
- 原生标题栏独立于视频内容，不遮挡远端菜单栏或鼠标输入区域。
- AppKit 管理全屏和退出后的窗口还原，视频分辨率或画质变化只调整显示区域。
- 屏幕比例不同会有黑边，画面保持完整且不拉伸。
- 本次只生成 Apple Silicon 本地开发构建，保留上游版本 0.11.0，不发布正式 Release，不修改生产服务器或中继配置。

## 测试验证

- Rust release 静态库完整编译成功。
- Swift release 客户端完整编译及 App 打包成功。
- swift test --package-path apps/macos -c release --arch arm64 共十项通过，零失败。
- 已验证三按钮显示、绿色按钮目标与动作、标题栏空间、单应用与浮层外观保留、窗口拟合、等比坐标、黑边点击过滤、拖动边界释放、桌面帧尺寸保护、红色按钮关闭回调。
- codesign --verify --deep --strict 通过，采用本机已有 Apple Development 开发签名，未公证。
- git diff --check 通过。

## 审查后补充

- 修复远端坐标在边缘达到 width 或 height 的问题，最大值限制为 width−1 和 height−1。
- 整屏在拓扑到达前进入全屏时，将本地窗口尺寸视为已确定，避免退出全屏后的首帧覆盖系统还原尺寸。
- 恢复单应用或浮层外观时一并恢复绿色按钮原始 target/action，避免残留行为。
- remoteWindowID 不变时跳过重复设置与布局。
- 增加拓扑延迟与真实尺寸发送接口的离线回归测试，验证整屏仅在本地缩放、单应用仍发送远端调整。

## 实际图形测试

- 独立 AppKit 测试窗口已通过绿色按钮进入系统全屏 Space，并通过系统通知确认全屏状态。
- 退出全屏后，原窗口尺寸恢复，通过断言。
- 本机带刘海屏会由系统保留顶部区域。屏幕为 1512×982，全屏窗口为 1512×945。图形测试检查全屏样式、全宽和至少 95% 屏幕高度，允许系统保留相机与菜单区域。
- 黄色按钮的自动化测试在最小化阶段超时。补充使用 orca-computer-use 进行后台可访问性点击，动作返回未验证且窗口仍处于可见状态，不能计为通过。
- 红色按钮关闭回调通过原生单元测试。由于顺序图形测试在最小化阶段停止，图形关闭动作未验证。
- 真实 MacBook 至 Mac mini 会话未发起，此项与离线验证分别记录。

## 安装包与当前状态

- 应用构建位于 build/OpenUU.app。
- 桌面交付目录为 ~/Desktop/OpenUU-三色按钮版-20261215，包含 DMG、ZIP、SHA256SUMS.txt 与使用说明.txt。
- DMG 经 hdiutil verify 完整性验证通过，归档文件的 SHA-256 已生成。
- 当前 /Applications/OpenUU.app 未替换或退出，原有进程保持运行。
- 开发包使用本机已有 Apple Development 证书，未公证。签名与官方客户端不同，可能需要重新授予屏幕录制或辅助功能权限。
- 本次只构建 Apple Silicon，不发布 GitHub Release，不修改正式版本号，不触碰上游官方 R2。

## 最终审查与回归

- 第二轮 codex exec 只读审查通过，见同目录第二轮审查文档。
- 原生单元测试十项通过，网页 Chromium 与 WebKit 的连接保存、触控和鼠标回归均通过。
- 保持上游合并脚本不变。中英文 README 明确合并官方更新后需要单独重新构建和运行原生测试，应用内安装官方构建会替换本次客户端修改。
- 两项非阻塞建议留待后续验证。当前窗口控制器设计按远端窗口独立管理，尚无复用控制器触发待执行尺寸任务的复现。绿色按钮退出全屏的实际点击仍需验证，当前退出使用原生 toggleFullScreen 动作。
- 功能提交 `20806e4` 已推送到 `dreamking222233/OpenUU` 的 `web-zoom` 分支。
- 桌面安装包的 SHA-256 复核通过，当前旧客户端进程保持运行，未执行替换安装。
