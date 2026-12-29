# LCDock 架构与实现

本文描述 LCDock 0.1.0 的实现。LCDock 是注入到 LiveContainer **宿主进程**的
动态库，通过 Objective-C runtime 在运行时挂接 LiveContainer 已有的多任务
类和窗口控制器；它不链接 LiveContainer 的 Swift 模块，也不修改其源码。

适配基线：`LiveContainer main`，`527ea7e`。本文涉及以下 LiveContainer 类或
selector 的地方，均属于未公开的内部实现：

- `MultitaskDockManager`（也可能以 Swift 模块名
  `LiveContainerSwiftUI.MultitaskDockManager` 出现）
- `DecoratedAppSceneViewController`
- `LCUITweakHelper`
- App 页中用于运行虚拟 App 的 `appSceneVC`

## 1. 源码布局

| 文件 | 职责 |
| --- | --- |
| `Bootstrap.m` | `__attribute__((constructor))`，进程加载时调用 `LCDockStart` |
| `Entry.swift` | 把启动切换到主队列后交给 `DockCoordinator` |
| `DockCoordinator.swift` | 生命周期、窗口 overlay、抽屉手势状态机、菜单动作和设置注册 |
| `DockHandle.swift` | 边缘 Handle 的视图、点击和拖拽手势 |
| `DockPanel.swift` | Dock 面板、Home 项、App 项、运行中 badge，以及全屏宿主控制器 |
| `DockOverlayHost.swift` | 单窗口的根控制器：把 Handle 和面板放进同一视图层级 |
| `DockOverlayWindow.swift` | 不抢 key window 的 overlay `UIWindow` 和触摸穿透 |
| `WindowChrome.swift` | LiveContainer 多任务窗口的 runtime hook 和 chrome 调整 |
| `RunningRegistry.swift` | 内存中的运行窗口表和状态查询 |
| `AppCatalog.swift` | 私有/共享 Applications 目录扫描和图标加载 |
| `Preferences.swift` | 偏好设置、`PinnedApp` 模型和 UserDefaults 持久化 |
| `SettingsView.swift` | 主设置页、App 设置入口、关于页和宿主导航控制器访问器 |
| `DockAppListView.swift` | 固定 App / 更多 App 管理页 |
| `DockAppearance.swift` | 随浅色/深色主题变化的颜色 |
| `DockInfo.swift` | 关于页使用的版本号和链接 |
| `DockModels.swift` | `DockEntry` 与动作类型 |
| `Runtime.swift` | ObjC runtime / KVC 小工具 |

## 2. 启动与注入检查

`Bootstrap.m` 的 constructor 调用 `LCDockStart()`；后者在主队列上调用
`DockCoordinator.shared.start()`。

`start()` 先判断是否运行在 host 进程：

- 环境变量 `LP_HOME_PATH` 存在时，说明当前是 guest 进程，直接退出；
- `Bundle.main.bundleIdentifier` 必须包含 `livecontainer`；
- `HOME` 与 `LC_HOME_PATH` 都存在时，两者必须相等。

接着检查三个类是否存在。`tick()` 每 0.4 秒运行一次，在 host UI 可用前不会
继续；第一次拿到可用的 `UIWindowScene` 后调用 `bootstrap()`。

`bootstrap()` 会检查下列 selector 是否存在，缺一即把缺少的名字写入日志并
保持 inert：

- manager：`shared`、`addRunningApp:appUUID:view:`、`removeRunningApp:`、
  `isCollapsed`、`notifyDockCollapseChanged`
- decorated controller：`updateVerticalConstraints`、`isMaximized`、
  `navigationBar`、`appSceneVC`、`maximizeWindow`、`minimizeWindow`、
  `closeWindow`

检查通过后，用 `Runtime.swizzle` 把 hook selector 与原实现交换，并保存
`MultitaskDockManager.shared` 的引用。若插件在已有窗口出现后才加载，
`adoptExistingWindows()` 会从 manager 的 `windowHostingView` 中补录它们。

## 3. Window hooks

### `MultitaskDockManager addRunningApp:appUUID:view:` / `removeRunningApp:`

这两个 hook 先更新 `RunningRegistry`，再调用原实现。原实现仍然负责运行
窗口的列表、生命周期和最小化动画；`RunningRegistry` 只是 LCDock 侧的查询
和展示来源。

`RunningWindow` 保存：

- `appUUID`、窗口名称、弱引用 `view`；
- 通过 `_viewDelegate` 拿到的 `DecoratedAppSceneViewController`；
- 从 `appSceneVC.bundleId` 与 `AppCatalog` 补全的 bundle ID 和相对路径。

`isHidden` 为 `view.isHidden || view.alpha < 0.05`；`isMaximized` 来自
decorated controller 的 `isMaximized` 属性。

### `DecoratedAppSceneViewController updateVerticalConstraints`

hook 先调用原实现，再执行 `WindowChrome.enforce`：

- 隐藏原生顶部导航栏（`navigationBar` 的 `alpha = 0`、`isHidden = true`）；
- 普通窗口状态：停用原来的 `activatedVerticalConstraints`，把
  `appSceneVC.view` 的 `topAnchor` / `bottomAnchor` 改为贴合根视图，替代
  LC 原本为导航栏留出的安全区约束；
- 最大化状态：不替换约束，沿用 LC 自己的折叠布局；
- 在窗口顶部增加 20pt 的透明拖动条，指向 `moveWindow:` 手势；最大化时
  隐藏并禁用；
- 因为 `maximizeWindow` 退出最大化时会在动画完成回调里才把
  `isMaximized` 置回 `false`，`schedulePostTransitionRefresh` 会在 0.36s
  后重新调用 `updateVerticalConstraints` 并再执行一次 `enforce`。

### 官方侧边 Dock

`WindowChrome.collapseNativeDock` 把 manager 的 `isCollapsed` 设为 `true`，
调用 `notifyDockCollapseChanged`，并通过 `Mirror` 找到其私有
`hostingController` 的 view 并隐藏。窗口最小化动画仍由 LC 自己的 manager
驱动。

## 4. 单窗口 Overlay

`DockCoordinator.setupOverlays` 只创建一个全屏透明的 `DockOverlayWindow`：

- `windowLevel = 1990`；`canBecomeKey = false`，不会抢走宿主的键盘焦点；
- `DockOverlayRootController` 是它的根控制器，同时持有两个子控制器：
  `DockPanelHostController`（全屏）和 `DockHandleController`（跟随抽屉移动
  的小视图）；
- 面板宿主内含一个全屏的 `outsideButton` 和 `DockPanelController.view`；
  点击按钮会收起 Dock，且面板窗口本身就是全屏的，所以 UIKit
  的 context menu 能在整个屏幕范围内排版，不会被屏幕边缘裁剪；
- 根视图的 `hitTest` 在没有任何子视图命中时返回 `nil`，戳空白处的触摸
  会穿透到下面的 LiveContainer 主窗口；
- Handle 与面板在同一个窗口、同一窗口层级中，所以图标长按菜单总会盖在
  Handle 之上。

## 5. 抽屉进度与几何

坐标计算以 `scene.coordinateSpace.bounds` 和宿主窗口的
`safeAreaInsets` 为基准。不引入专门的横竖屏常量，旋转后由每 0.4 秒的 tick
或手势回调重新计算。

- 可见胶囊：`10 × 68pt`；
- Handle 的可拖动窗口：`62 × 100pt`，多出的 10pt 位于靠近屏幕边缘的一侧，
  和胶囊到边缘的间距重合；
- 可拖动窗口到屏幕（或安全区）边缘的 x 位置始终包含 10pt 边距；
- Dock 面板宽度：`iconSize + 20`，上下内边距各 12pt；
- 面板高度：Home 项 + 条目图标 + 分隔线行 + 8pt 间距 + 上下 24pt；超过
  `maxHeightRatio` 时可滚动；
- Handle 的垂直位置以可拖动区域中心的归一化 `handleYRatio` 存储（0...1）。

设 `W = panelContentSize.width`，`g = 10`（边缘间距），`p` 为
`drawerProgress`，`e` 为 `drawerElastic`（向内的 Extra 位移）：

- 面板 x（左侧，普通状态）：`safeLeft - W + p*(W+g) + e`；
- 面板 x（右侧，普通状态）：`maxX - safeRight - p*(W+g) - e`；
- Handle x：从安全区边缘起，向左/右移动 `p*(W+g) + e`。

因此 `p = 0` 时 Dock 面板完全在屏幕外；`p = 1` 时面板与安全区之间保持
10pt，Handle 的可拖动窗口紧贴面板内侧，可见胶囊再与面板间隔 10pt。

抽屉状态有四个字段：

- `drawerProgress`（0...1），
- `drawerElastic`（超过完全打开后的额外位移），
- `drawerPanActive`（手势进行中），
- `isDrawerAnimating`（动画中）。

`tick()` 在这两个进行中状态下不重算几何，避免 0.4s 定时器打断手势或
动画；还会在旋转后把 overlay window 的 frame 对齐到 scene 的 bounds。

## 6. 手势

所有抽屉手势都从 Handle 区域开始：

- **Pan**：`UIPanGestureRecognizer` 在 `.began` 时读取初始平移，
  `.changed` 时使用稳定的 window 坐标测量总位移（因为 Handle 视图本身
  会跟随移动）。
  - 起点为收起态：进度从 0 开始；
  - 起点为完全展开态：进度从 1 开始，继续向内先在 `p = 1` 停住，再产生
    弹性位移 `35 * (1 - 1 / (1 + d / 75))`，其中 d 是超出完全打开位置的
    手指位移；
  - 拖动距离按 `W + 10` 归一化，所以普通区间内 Handle 和面板精确跟随
    手指；
  - 松手后按进度 0.5、速度 ±350 pt/s 和是否有弹性位移决定吸附到 0 或 1，
    使用 spring 动画；
  - 手势中取消自动收起；手势结束后重新排程。
- **Tap**：`UITapGestureRecognizer` 切换 `panelIsOpen`。面板打开时 tap
  Handle 会收起；面板收起的 tap 会播放 0→1 的打开动画。
- **Long press**：`UILongPressGestureRecognizer`（0.38s、16pt 容差），只在
  收起态且无动画时生效。它移动的是 Handle 视图而非窗口；释放时按视图
  中点所在左右半边决定 `DockSide`，按中心 y 求 `handleYRatio`，写入偏好
  设置并吸附到最近的边缘。

点击/触摸 Handle 还会触发透明度反馈：默认 `alpha = 0.32`，触摸时 0.16s
渐变到 `0.96`，1.2s 后 0.55s 渐回。`prepareForDisplay()` 只在 Handle
从隐藏变为可见时调用。

## 7. 面板和菜单

`DockPanelController` 使用 UIKit：

- blurred background（`systemChromeMaterial`）+ 自适应 tint；
- 纵向 `UIStackView`：Home、固定 App、可选分隔线、未固定的运行中 App；
- 每个 `DockItemView` 是 `UIButton`，安装
  `UIContextMenuInteraction`；图标上的上下文菜单打开时暂停自动收起；
- 条目本身不再加 0.5pt 边框，只保留圆角裁切；布局为零间距的全宽 scroll
  view，使运行中 badge 可以放到图标外侧；
- 运行中 badge 是 `6pt` 圆点，放在靠近屏幕边缘的一侧、与图标垂直居中；
  左侧 Dock 放在图标左侧，右侧 Dock 放在图标右侧。隐藏窗口用橙色圆点，
  图标本身不再整体降透明度；
- 显示/隐藏图标取决于是否存在未固定的运行中 App，条件为
  `0 < pinnedCount < entries.count`，在固定项之后插入一条 5pt 高的分隔线。

`DockItemView` 的菜单由 `DockCoordinator.menu(for:)` 生成。菜单按三组
`UIMenu(options: .displayInline)` 排列，组间由系统绘制分隔线：

1. 窗口状态：`全屏` 或 `退出全屏`，以及 `显示窗口`（隐藏时）或
   `隐藏窗口`（可见时）；
2. App 配置：`固定` 或 `取消固定`、`打开数据文件夹`；
3. `退出`，仅运行中的窗口有，放在最后并标为 destructive。

窗口动作直接调用 LC 的 `maximizeWindow` / `minimizeWindow` /
`closeWindow`；`focus` 会取消隐藏、降 alpha 1、重置 transform、置前并
重新套用 `WindowChrome.enforce`。全屏操作在切换前会保证窗口可见。

## 8. App 目录和图标

`AppCatalog` 扫描以下目录：

- `Documents/Applications`（私有 App）；
- `NSHomeDirectory()/Documents/Applications`（回退）；
- 通过 `LCSharedUtils.appGroupPath` 得到的共享
  `LiveContainer/Applications`（也有已知 app group 的回退路径）。

对每个 `.app` bundle 读取 `Info.plist` 和 `LCAppInfo.plist`，得到名称、
`CFBundleIdentifier`、`LCDataUUID` 以及共享标记。不会读取或依赖
`LCAppInfo` 的 Swift 对象。

图标加载顺序：

1. `LCAppIconLight.png` / `LCAppIconDark.png` 缓存；
2. `CFBundleIconFile`、`CFBundleIconName`、`CFBundleIcons`（及
   `CFBundleIcons~ipad`）、`CFBundleIconFiles` 声明的名字；
3. 对声明名字先尝试 `UIImage(named:in:compatibleWith:)` 以读取 asset
   catalog 中的原图；
4. 再试声明的 loose PNG 名字（含 `@2x` / `@3x` / ipad 变体），取像素面积
   最大者；
5. 只有以上都没有时，才扫描文件名含 `icon` 的 PNG，并排除
   `DefaultIcon`。LiveContainer bundle 里的 `DefaultIcon.png` 是蓝图占位
   图，不能当作 Home 图标。

Home 图标单独由 `AppCatalog.hostIcon()` 从主 bundle 读取并缓存。

## 9. 设置与 App 管理页

设置入口通过 `LCUITweakHelper.registerSettingsPage:` 注册，返回一个
`UIHostingController(rootView: DockSettingsView())`。主设置页是 SwiftUI
`Form`，包含：

- Dock：启用开关、左右侧选择；
- 外观：图标大小（30–76）、最大高度（25%–88%）、自动收起（0.8–10s）；
- App 入口；
- 关于：版本、GitHub 仓库链接、AGPL-3.0 协议链接。

`DockSettingsView` 通过一个 `UIViewControllerRepresentable` 读取附带在宿主
`UINavigationController` 上的导航控制器。点击 App 入口会创建
`UIHostingController(rootView: DockAppListView())`，设置标题并通过
`pushViewController` 进入；因此 App 列表是设置导航栈里的正常页面，有系统
返回按钮和边缘返回手势。如果运行时无法取得 navigation controller，则用
`NavigationStack` + `fullScreenCover` 的模态路径兜底。

`DockAppListView` 有两个 Section：

- 固定的 App：每行左侧红色减号移除；`ForEach.onMove` 回调调用
  `DockPreferences.movePin`。列表通过持久的 `EditMode.active` 一直显示
  SwiftUI 原生拖拽手柄；
- 更多 App：每行左侧绿色加号添加；数据来自 `AppCatalog.apps` 减去已固定
  ID，并排除 LiveContainer 宿主。

右上角「清空」会先弹确认，确认后 `pinned = []`。页面 `onAppear` 时重新
加载目录，并清除历史遗留的 LiveContainer 固定项。

## 10. 偏好设置

`DockPreferences` 在 `UserDefaults.standard` 的 `LCDock.` 前缀下保存：

| 键 | 默认 | 范围 |
| --- | --- | --- |
| `LCDock.enabled` | true | — |
| `LCDock.side` | right | left / right |
| `LCDock.handleYRatio` | 0.5 | 0...1 |
| `LCDock.iconSize` | 52 | 30...76 |
| `LCDock.maxHeightRatio` | 0.66 | 0.25...0.88 |
| `LCDock.autoHideDelay` | 2.8 | 0.8...10 |
| `LCDock.pinned` | [] | JSON 编码的 `[PinnedApp]` |

`PinnedApp.id` 是 `relativeBundlePath`；固定时同时保存显示名、bundle ID、
共享标志和当时的容器 UUID。

## 11. 自动收起和失焦

- 打开/松手落到完全展开后，`scheduleAutoHide` 在
  `clampedAutoHideDelay`（默认 2.8s）后收起；
- Dock 内滚动会调用 `noteInteraction` 重置计时；
- 长按菜单打开时 `menuHoldCount` 阻止自动收起；菜单关闭后立即收起；
- 点击面板外的 `outsideButton` 立即收起；
- `UIApplication.willResignActiveNotification` 时收起，且不播放动画；
- 收起是 `drawerProgress → 0` 的几何动画；完成后隐藏面板宿主并刷新
  Handle。

## 12. 已知边界

- LiveContainer 一次只为一个 App 保留一个多任务窗口；目前没有 window
  group / 分屏抽象；
- 共享 App 没有私有数据目录，因此 `打开数据文件夹` 对它们禁用；
- `WindowChrome` 依赖 LC 的私有属性与约束实现，LiveContainer main 更新
  这些内部实现后必须重新验证；
- 所有 hook 都只在 host 进程、且所有要求 selector 都存在时才会安装；
- 运行时没有自动化 UI 测试，`CI` 只负责编译与产物验证。
