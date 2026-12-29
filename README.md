# LCDock

LiveContainer **main** 的宿主-only 多任务 Dock 插件。它把 LiveContainer
的虚拟多任务窗口收进一个可以从屏幕左/右边缘呼出的竖向 Dock，不依赖
`zcontainer` fork。

当前实现对应 `LiveContainer main` 的 `527ea7e`。除了记录在
[patches/livecontainer-app-settings.patch](patches/livecontainer-app-settings.patch)
里的一个可选 App 设置入口外，不需要改 LiveContainer 源码。

## 功能

- 左右边缘各有可选的细胶囊指示符，隐藏时只在边缘附近留一条半透明胶囊。
- 可见胶囊仍为 10×68pt，实际拖拽区域为 62×100pt：除胶囊本身外，
  还覆盖胶囊到边缘之间的 10pt 空隙。
- 横屏时按当前界面方向使用 `UIWindow.safeAreaInsets`：灵动岛所在侧让出
  安全区，再额外保留 10pt 边距。Dock 面板展开后与 Handle 都不贴边，
  和边缘保持 10pt 间距；竖屏同样如此。
- 默认透明度 0.32；触摸时渐变为 0.96（低透明度），1.2 秒后渐变回 0.32。
- **Handle 驱动的抽屉手势**（起点必须是 handle）：
  - 向内拖动时，Handle 与 Dock 面板一起跟手从边缘拉出，不设“触发点”；
  - 拉到 Dock 完全展开后继续向内拖，会有橡皮筋式的阻尼位移（最多约 35pt），
    松手回弹；
  - Dock 展开后 Handle 停在 Dock 内侧边缘（与面板保持 10pt 间隙），
    从 Handle 向屏幕边缘拖回即可跟手收起；
  - 轻点 Handle 会切换显示/隐藏（收起时打开，展开时收起）；点击 Dock
    外区域、菜单失去焦点、Dock 自动收起或 App 失焦时会动画接回收起状态。
- 长按 Handle 约 0.38 秒进入位置拖动（收起状态）：上下拖动改变垂直位置；
  拖过屏幕中线后松手，吸附到另一侧。位置和侧边持久化。
- Dock 同时显示固定 App 和运行中的 App：
  - 第一个固定图标是 LiveContainer 主界面：点击会最小化所有多任务
    窗口并回到 LiveContainer；
  - 固定项按设置里的顺序排在其后，运行中的固定 App 不重复显示；
  - 未固定的运行中 App 跟随在下面；存在未固定运行中 App 时，在固定项
    和运行中项之间显示一条分割线；
  - 运行中的图标在靠近屏幕边缘的一侧、与图标垂直居中位置显示 macOS
    Dock 风格的小圆点（隐藏/最小化的窗口用橙色圆点区分；图标本身保持
    正常透明度，回到 LiveContainer 后不会变淡）。
- 面板上下内边距为 12pt；背景、描边、图标底、运行时圆点和 Home 回退
  按钮都使用随浅色/深色主题自适应的 `DockAppearance` 颜色，浅色下改用
  深色墨线描边。
- 面板的滚动层会关闭 iOS 26 的 `topEdgeEffect` / `bottomEdgeEffect`，
  不在 Dock 上下两端显示模糊覆盖条。
- 设置页（LiveContainer `设置 → Add-ons → LCDock`）：
  - 启用/关闭、左右边缘、图标大小；
  - Dock 最大高度（超过时内部滚动）、自动收起时间；
  - 与“外观”同级的 **App** 入口：压入 LC 设置的同一个 `UINavigationController`
    栈，成为正常的前进/返回页面（使用系统返回按钮和边缘返回手势）。
- App 列表页面参考 CarPlay 的 App 管理布局：
  - 分为「固定的 App」和「更多 App」两块；
  - 固定的 App 左侧红色减号移除，更多 App 左侧绿色加号添加；所有已安装
    App 都可添加和移除，操作即写回 `DockPreferences.pinned`；
  - 固定的 App 始终显示 SwiftUI 拖拽手柄，可直接拖动排序；
  - 右上角「清空」会先确认，然后清空全部固定 App，它们回到「更多 App」；
  - 固定的 LiveContainer Home 图标不在这份可编辑列表中。
- App 列表直接扫描 LC 的私有/共享 Applications 目录，用 `Info.plist`
  读取名称、Bundle ID 和图标；不依赖 `LCAppInfo` 实例或 Swift 内部模型，
  因此 LC 有已安装 App 时就会列出。
- 长按 Dock 图标菜单（窗口管理仅保留在这里）：
  - 窗口、全屏/退出全屏、隐藏、退出；
  - 固定 / 取消固定；
  - 设置（打开 LC 的 App 设置页）；
  - 打开数据文件夹（使用 LC 的 `shareddocuments://` 方式）。
- Handle 与 Dock 面板位于同一个全屏透明窗口中（同一窗口层级）：正常时
  Handle 在面板之上可拖拽；长按图标时 UIKit 的菜单容器在二者之上，不会被
  Handle 遮挡。窗口只在 Handle / Dock 区域接收触摸，其余触摸穿透到宿主。
  菜单失去焦点即关闭 Dock，而不是等点击图标。
- 隐藏官方侧边 Dock，隐藏窗口原生顶部栏；顶部保留一条不可见拖动区。
- 自动弹出运行时 Dock 窗口不成为 key window；滚动会重置自动收起的
  计时，长按菜单打开期间暂停计时，菜单失去焦点时直接收起 Dock。

## 安装

1. 取 `dist/LCDock.dylib`（或自行构建）。
2. 放进 LiveContainer 的 `Tweaks/UIAddOns/` 目录。
3. 确保 LiveContainer 的 UI Add-ons 功能处于启用状态；重启后进入
   `设置 → Add-ons` 启用 LCDock。
4. 同一页的 LCDock 行可进入 LCDock 设置。

只装在 LiveContainer 宿主进程；插件检测到 guest 进程会自行退出。

仓库内 `dist/LCDock.dylib` 是本次构建产物，SHA-256 见
`dist/SHA256SUMS`。

## 关于「设置」菜单项：唯一需要的主机补丁

Dock 的这个菜单项要打开的是 App 页长按菜单里的同一个 `LCAppSettingsView`。
它在 main 里是 `internal` SwiftUI View，`openSettings` 是 private Swift 方法，
而 Swift framework 不会导出这些内部符号。纯外部 dylib 因而无法构造该页面。

`patches/livecontainer-app-settings.patch` 只做一件事：给
`LCUITweakHelper` 增加一个 Objective-C 可见的 class method
`lcdockOpenAppSettingsForRelativeBundlePath:`，由它查找 `LCAppModel` 并把
同一个 `LCAppSettingsView` push 到当前导航栈。补丁只在
`LiveContainerSwiftUI/Utilities/Shared.swift` 末尾追加约 50 行。

```sh
cd ~/GitHub/LiveContainer/LiveContainer
git apply ../LCDock/patches/livecontainer-app-settings.patch
# 然后按原来的方式重新构建 / 安装 LiveContainer
```

未应用补丁时，LCDock 的其他功能正常；「设置」菜单项会显示说明并提示查看
此 README，而不会错误地打开不相关的全局设置页。

## 构建

要求：带 iOS 26+ SDK 的 Xcode、XcodeGen。仓库带着生成好的
`LCDock.xcodeproj`；修改 `project.yml` 后重新生成。

```sh
cd ~/GitHub/LiveContainer/LCDock
scripts/build.sh          # 无签名 dylib → dist/LCDock.dylib
```

本机（macOS 14.4 + Xcode 15.3，没有安装 iOS platform）这次实际是在
`xtool 2.0.0-beta.6` + Xcode 27.2 SDK + Swift 6.4.2 的 Docker 容器里交叉
编译的，命令为：

```sh
cd /work/LCDock
export PATH=/opt/swift642/usr/bin:$PATH
taskset -c 0 xtool dev build --configuration release --scheme LCDockBuildHost
cp xtool/LCDockBuildHost.app/LCDock.dylib dist/LCDock.dylib
```

`LCDockBuildHost` 只存在，是为了让 xtool 的 iOS 构建有 application target；
它不是发布物。`project.yml` 中 `LCDock` 是真正的 dynamic library 目标。

## 实现说明

- `DockCoordinator`：定时检查、窗口生命周期、边缘胶囊与 Dock 面板的显示、
  手势、自动收起和菜单动作。
- `WindowChrome`：运行时 hook。
  - `MultitaskDockManager addRunningApp:appUUID:view:` / `removeRunningApp:`：
    建立运行窗口表（因为 main 的 `apps` 等是 Swift 内部状态，不适合直接
    KVC）。
  - `DecoratedAppSceneViewController updateVerticalConstraints`：
    在普通窗口状态强制采用无导航栏的约束；最大化时沿用 main 自己的
    `isCollapsed` 路径。窗口顶部的透明拖动条通过 `moveWindow:` 保持可拖动。
  - 通过设置 `isCollapsed=true` 并 `Mirror` 拿到 `hostingController` 的 view
    将其隐藏，接管官方 Dock 的展示。
- 进入新窗口（例如点击一个未运行的固定 App 后）时，插件用 LC 自己的
  `livecontainer://livecontainer-launch?...` URL 走正常启动流程。
- `AppCatalog` 直接扫描 LC 的私有/共享 Applications 目录，并从每个 bundle 的 `Info.plist` / `LCAppInfo.plist` 读取图标、名称和容器。宿主 Home 图标只使用 `CFBundleIcons` / `CFBundleIconName` 声明的真实 AppIcon，不再把无前缀的 `DefaultIcon.png` 占位图当作候选。
- `DockPanelController` 用 UIKit 实现固定项、分隔线和可滚动的图标栈；每个
  图标挂原生 `UIContextMenuInteraction`，菜单打开期间暂停自动收起。
  App 设置页通过宿主 `UINavigationController` push 一个 `UIHostingController`，
  不额外嵌套 SwiftUI 导航容器；用 SwiftUI `List` + `ForEach.onMove` 实现
  常驻编辑模式的拖拽排序，并用加号/减号在“固定的 App”和“更多 App”两个分区
  之间移动 App。若运行时无法取得宿主导航控制器，才退回带自绘返回按钮的
  `NavigationStack` 全屏模态兜底。
## 兼容性和已知限制

- 目标多任务模式：LC 的 virtual-window 模式；iPad 为主要目标。
- 所有 host 入口在启动时检查；缺少关键 selector 时插件保持 inert。
  main 以后改动这些内部 selector 时，需要按新符号重新验证。
- 面板和胶囊的位置按屏幕可用安全区计算，并每 0.4 秒对旋转/尺寸变化做
  一次校正；尚未在真机上做交互测试。
- 未实现分屏；下一期可把运行窗口表扩展为 window-group（Dock 项和窗口
  身份分开，不以 `appUUID` 唯一）。当前 main 的 `DockAppModel` 本身仍是
  一 App 一窗口。
- 多容器场景下，固定项记录创建固定时的容器；如需切换容器，可用 App 页
  的菜单，或重新固定。
- 非共享 App 才显示「打开数据文件夹」，与 App 页菜单一致。
- 不适用于 zcontainer fork：二者的类、状态字段和窗口实现不同。

## 文件

```text
LCDock/
  LCDock/                  Swift + Objective-C 源码
  LCDockBuildHost/         仅 xtool 构建用的空壳 App
  patches/                 可选的最小宿主补丁
  scripts/build.sh         Xcode 构建
  project.yml              XcodeGen 配置
  dist/LCDock.dylib        本次构建产物
```
