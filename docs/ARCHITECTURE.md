# LCDock 架构与实现

本文描述 LCDock 0.2.1 的实现。LCDock 是注入到 LiveContainer **宿主进程**的
动态 framework，通过 Objective-C runtime 在运行时挂接 LiveContainer 已有的多任务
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
| `DockCoordinator.swift` | 生命周期、窗口 overlay、手势/布局调度和窗口动作 |
| `DockGeometry.swift` | Handle 与面板的纯几何计算（安全区、比例、橡皮筋） |
| `DockDrawerState.swift` | 抽屉的纯数值状态与开/合阈值 |
| `DockMenuBuilder.swift` | Dock 图标长按菜单的结构与文案 |
| `DockScaleControl.swift` | 独立的竖向缩放滑条（液态玻璃、HUD 动画与数值调整） |
| `HostIntegration.swift` | 宿主 Add-on API 的类型化动态调用入口 |
| `L10n.swift` | String Catalog key 与 framework bundle 查询封装 |
| `Resources/Localizable.xcstrings` | English / 简体中文界面资源（String Catalog） |
| `DockHandle.swift` | 边缘 Handle 的视图、点击和拖拽手势 |
| `DockPanel.swift` | Dock 面板、Home 项、App 项、运行中 badge，以及全屏宿主控制器 |
| `DockOverlayHost.swift` | 单窗口的根控制器：把 Handle 和面板放进同一视图层级 |
| `DockOverlayWindow.swift` | 不抢 key window 的 overlay `UIWindow` 和触摸穿透 |
| `WindowChrome.swift` | LiveContainer 多任务窗口的 runtime hook 和 chrome 调整 |
| `WindowChromeAppearance.swift` | 窗口描边随 trait 刷新与聚焦感知的窗口阴影 |
| `WindowTitleBar.swift` | 紧凑窗口标题栏、可展开的红绿灯按钮和长按移动手势 |
| `RunningRegistry.swift` | 内存中的运行窗口表和状态查询 |
| `AppCatalog.swift` | 从宿主 App 模型建目录、索引和快照字段 |
| `Preferences.swift` | 偏好设置与只保存身份的最小 `PinnedApp` |
| `SettingsView.swift` | 主设置页、App 设置入口、关于页和宿主导航控制器访问器 |
| `DockAppListView.swift` | 固定 App / 更多 App 管理页 |
| `DockAppearance.swift` | 随浅色/深色主题变化的颜色 |
| `DockInfo.swift` | 关于页使用的版本号和链接 |
| `DockModels.swift` | `DockEntry` 视图模型 |
| `Runtime.swift` | ObjC runtime / KVC 小工具 |

## 2. 启动与注入检查

`Bootstrap.m` 的 constructor 调用 `LCDockStart()`；后者在主队列上调用
`DockCoordinator.shared.start()`。

LCDock 交付为动态 `LCDock.framework`，放入 `Tweaks/UIAddOns/`。LiveContainer
的 TweakLoader 读取 framework 的 `CFBundleExecutable`（`LCDock`）并 `dlopen`；
framework bundle 同时携带二进制、`Info.plist` 与本地化资源。旧版裸
`LCDock.dylib` 不再发布，也不再提供安装兼容。

`start()` 先判断是否运行在 host 进程：

- 环境变量 `LP_HOME_PATH` 存在时，说明当前是 guest 进程，直接退出；
- `Bundle.main.bundleIdentifier` 必须包含 `livecontainer`；
- `HOME` 与 `LC_HOME_PATH` 都存在时，两者必须相等。

接着检查 `MultitaskDockManager`、`DecoratedAppSceneViewController`、
`LCUITweakHelper` 三个类，并要求：

- `LCUITweakHelper.apps` / `hiddenApps`（LiveContainer 的 Add-on App 列表桥）
  存在（宿主 `LCAppManagement.swift`）；
- `LCAppModel.runFromObjectiveC...` 启动桥存在；
- `LCMultitaskMode` 对应虚拟多任务窗口模式（0）。native window 模式下
  `DecoratedAppSceneViewController` 窗口不会创建，所以插件和宿主自己的
  desktop dock 一样直接保持 inert，不注册设置页和定时器。

都通过后才标记 `started`、注册设置页、启动 0.4 秒 `tick()`，并监听 App
激活/失活和 App 列表变更通知。

`tick()` 在 host UI 可用前不会继续；第一次拿到可用的 `UIWindowScene` 后
调用 `bootstrap()`。`bootstrap()` 会检查下列 selector 是否存在，缺一即把
缺少的名字写入日志并保持 inert：

- manager：`shared`、`addRunningApp:appUUID:view:`、`removeRunningApp:`、
  `isCollapsed`、`notifyDockCollapseChanged`、`minimizeAllWindowsWithExcept:`
- decorated controller：`updateVerticalConstraints`、`isMaximized`、
  `navigationBar`、`appSceneVC`、`maximizeWindow`、`minimizeWindow`、
  `closeWindow`

检查通过后，用 `Runtime.swizzle` 把 hook selector 与原实现交换，并保存
`MultitaskDockManager.shared` 的引用。bootstrap 同时从宿主的
`HostIntegration.apps()` / `hiddenApps()` 载入 App 目录。若插件在已有窗口
出现后才加载，`adoptExistingWindows()` 会从 manager 的 `windowHostingView`
中补录它们。

窗口/场景相关的 view 查找留在 `DockCoordinator` 的 `activeScene()` /
`hostWindow(in:)`；它们负责取得 `bounds` 和 `safeAreaInsets`，再构造纯值
`DockGeometry`。`DockDrawerState` 只保存 `progress`、`elastic`、pan/animation
标志和释放时目标；`DockMenuBuilder` 的 action closures 由 coordinator 注入。

## 3. Window hooks

### `MultitaskDockManager addRunningApp:appUUID:view:` / `removeRunningApp:`

这两个 hook 先更新 `RunningRegistry`，再调用原实现。原实现仍然负责运行
窗口的列表、生命周期和最小化动画；`RunningRegistry` 只是 LCDock 侧的查询
和展示来源。

`RunningWindow` 保存：

- `appUUID`、窗口名称、弱引用 `view`；
- 通过 `_viewDelegate` 拿到的 `DecoratedAppSceneViewController`；
- 从 `appSceneVC.bundleId` 与 `AppCatalog` 补全的 bundle ID、相对路径和
  共享标记（`isShared`）；菜单动作直接查询 controller 的 `isMaximized`。

`isHidden` 为 `view.isHidden || view.alpha < 0.05`。宿主自己的
`MultitaskDockManager.apps` 是运行窗口的权威列表，但它是没有 `@objc`
的 Swift 属性；0.4 秒 update 里的 hook 是当前唯一能稳定拿到它的办法，因此
`RunningRegistry` 保留为宿主窗口数据的镜像。

### `DecoratedAppSceneViewController updateVerticalConstraints`

hook 先调用原实现，再执行 `WindowChrome.enforce`：

- 普通窗口状态：把原生 `navigationBar` 的透明占位高度从 44pt 改为 30pt，
  并停用原来的 `activatedVerticalConstraints`，重设
  `appSceneVC.view.topAnchor` 贴 `navigationBar.bottomAnchor`、底部贴根
  视图。`navigationBar` 仍然留在 `UIStackView.arrangedSubviews` 里（首项）、
  只是 `alpha = 0` 且不接受交互：`didUpdateFromSettings` 用
  `navigationBar.frame.height` 扣减宿主 App 的画面高度，隐藏的 arranged
  subview 会被 stack 折叠成 0，导致 app 画面高度算错；
- 真正的交互 view 是覆盖在顶部的 `WindowTitleBar`（30pt，中心标题）。三颗
  红绿灯默认位于左上角、显示为 8pt 圆点；点小点区域后，容器从 32×26pt
  弹簧展开到 120×44pt 的液态玻璃按钮组（展开后 x=10、y=10，上方与左侧
  的边框边距一致；收起时圆点回到 y=2；可越过标题栏进入内容区域）。展开组
  带柔和黑色投影；展开/收起不触发触觉反馈。展开组高于标题栏，
  `WindowTitleBar.point(inside:)` 也把该区域纳入
  命中；展开时把透明 `dismissOverlay` 插到根视图（位于标题栏下方）：触摸
  内容区域、点标题栏非红绿灯区域或 3 秒无操作会收回圆点（收起也不触发
  窗口的聚焦弹跳）。展开态的三个
  按钮不参与父级手势，分别执行宿主 `closeWindow`、`minimizeWindow`、
  `maximizeWindow`；
- 标题栏 tap 中非红绿灯区域走
  `DockCoordinator.focusWindow(forController:)` 的 Dock 焦点通路（与点 Dock
  图标一样有聚焦弹跳）；红绿灯相关 tap 和 0.3s 长按拖动改用
  `raiseWindowWithoutBounce(forController:)`，只在窗口不在最前时直接
  `bringSubviewToFront`，避免宿主焦点通路的缩放弹跳。拖动由
  `UILongPressGestureRecognizer` 处理：开始后取消自动收回计时，拖动全程
  保持按钮组展开并用 location 增量更新窗口中心、调用宿主
  `updateOriginalFrame`，松手/取消时才收回圆点；
- 最大化状态：隐藏 `navigationBar` 与 `WindowTitleBar`，不替换约束，沿用
  LC 自己的折叠布局。刚才点绿色按钮或通过 Dock 菜单进入全屏都调用宿主的
  `maximizeWindow`；Dock 菜单每次展示都会读取 `controller.isMaximized`，
  所以全屏时显示 Exit Fullscreen、退出后显示 Fullscreen；
- 因为 `maximizeWindow` 退出最大化时会在动画完成回调里才把
  `isMaximized` 置回 `false`，`schedulePostTransitionRefresh` 会在 0.36s
  后重新调用 `updateVerticalConstraints` 并再执行一次 `enforce`，恢复
  标题栏和 30pt 的占位高度。

### 窗口描边与阴影

`WindowChrome.enforce` 同时把窗口根视图的 `superview`（宿主
`windowHostingView`）交给 `WindowChromeAppearance`：

- LC 只在创建窗口时给 `layer.borderColor` 赋一次
  `secondarySystemBackground.CGColor`，CGColor 是当时的快照。LCDock 为每个
  窗口注册界面风格 trait 变化（iOS 17+ `registerForTraitChanges`；旧系统
  依靠同步时比较 `userInterfaceStyle`），并用该窗口当前 trait 重新解析
  `UIColor.secondarySystemBackground`，只更新颜色、不改变宿主设置的
  `borderWidth`。
- 窗口根 layer 有圆角和 `masksToBounds`，不能直接放阴影。LCDock 为每个
  窗口在宿主 layer 中紧贴其窗口 layer 下方插入一个非交互的 `CALayer`
  容器；不往 `windowHostingView.subviews` 增加视图，避免破坏宿主用
  `subviews.lastObject` 判断最前窗口的逻辑。
- 阴影 `shadowPath` 使用窗口的圆角矩形，容器每帧从窗口 layer 的
  presentation 状态同步 bounds、position、transform 与 opacity，因此拖动、
  缩放、最大化/最小化和聚焦回弹动画中阴影都跟手。没有窗口时停止共享
  `CADisplayLink`，App 进入后台时暂停。
- **聚焦窗口**取 `windowHostingView` 中最后（最顶层）的可见窗口：
  `!isHidden && alpha >= 0.05`。宿主也通过 `subviews` 顺序判断最前窗口
  （状态栏转发直接取 `lastObject`）。最大化的可见窗口仍参与聚焦排序，但
  最大化、隐藏和 PiP 窗口不显示阴影。
- 聚焦窗口用较大阴影（半径 24pt、偏移 y=10pt、黑色不透明度 0.30），其他
  可见的非最大化窗口用较小阴影（半径 10pt、偏移 y=4pt、不透明度 0.15）。
  tier 变化用 0.22s ease-in-out 对透明度、半径和偏移做动画。
- 窗口列表/顺序变化靠每帧扫描 `host.subviews` 与 layer 顺序发现，阴影层
  始终重新插到自己的窗口 layer 下方，保证聚焦窗口的大阴影能投到后面窗口
  之上；窗口移除后对应容器 layer 也会被回收。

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
`DockDrawerState.progress`，`e` 为 `DockDrawerState.elastic`（向内的 Extra 位移）：

- 面板 x（左侧，普通状态）：`safeLeft - W + p*(W+g) + e`；
- 面板 x（右侧，普通状态）：`maxX - safeRight - p*(W+g) - e`；
- Handle x：从安全区边缘起，向左/右移动 `p*(W+g) + e`。

因此 `p = 0` 时 Dock 面板完全在屏幕外；`p = 1` 时面板与安全区之间保持
10pt，Handle 的可拖动窗口紧贴面板内侧，可见胶囊再与面板间隔 10pt。

抽屉的纯数值状态由 `DockDrawerState` 持有：

- `progress`（0...1），
- `elastic`（超过完全打开后的额外位移），
- `isPanning`（手势进行中），
- `isAnimating`（动画中），
- 以及进行中手势的起点 `panStartProgress`。

`DockGeometry` 接收 `bounds`、`safe` 和这些值，计算 `handleFrame` /
`panelFrame` / `handleRatio` / `clampedHandleOrigin` 以及
`rubberBandOffset`。这些计算不访问 UIKit 视图对象。`tick()` 在
`isPanning || isAnimating` 时不重算几何，避免 0.4s 定时器打断手势或动画；
还会在旋转后把 overlay window 的 frame 对齐到 scene 的 bounds。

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

`DockItemView` 的菜单由 `DockMenuBuilder.menu(for:)` 生成（动作闭包由
`DockCoordinator` 注入）。菜单按四组
`UIMenu(options: .displayInline)` 排列，组间由系统绘制分隔线：

1. 窗口状态：`全屏` 或 `退出全屏`，`显示窗口`（隐藏时）或 `隐藏窗口`
   （可见时），`启用画中画模式`，`缩放比例`；
2. App 配置：`固定` 或 `取消固定`、`打开数据文件夹`；
3. 辅助：`复制 PID`；
4. `退出`，仅运行中的窗口有，放在最后并标为 destructive。

窗口动作直接调用 LC 的 `maximizeWindow` / `minimizeWindow` /
`closeWindow`。`fullscreen` 在切换前确保隐藏窗口可见。复制 PID 读取
`appSceneVC.pid` 写入 `UIPasteboard`；画中画通过 `PiPManager.shared` 的
`isPiPWithVC:` / `startPiPWithVC:` / `stopPiP` 切换；缩放通过宿主
`scaleSliderChanged:` 应用，确保窗口 safe area 和 scene settings 同步。

### 窗口缩放滑条

选择 `缩放比例` 后 `DockCoordinator` 记录目标 `RunningWindow`、让 Handle
完全透明并收起 Dock；抽屉关闭动画结束后从屏幕同侧滑入
`DockScaleControlController`：

- 透明的全屏命中面不填充任何颜色，因此不会压暗屏幕；点击空白处立即退出；
- 胶囊尺寸与系统音量条一致并随屏幕短边等比缩放：402pt 参考屏上静止为
  48.2×147.2pt，拖动展开后为 59.1×170.1pt；浅色/深色模式都使用固定暗色
  渐变玻璃底、近白填充和亮色描边（iOS 26 为带暗色 tint 的
  `UIGlassEffect(.regular)`，低版本为 `systemUltraThinMaterialDark` blur），
  底部进度从下向上对应 50%–200%；
- 没有 thumb 或 `UISlider`：整条胶囊安装一个 `UIPanGestureRecognizer`，
  用纵向拖动距离计算比例增量，手指落在哪里都不会造成数值跳变；
- `touchesBegan` 立即进入放大状态并取消自动收起计时，无须先移动手指；
  `touchesEnded`/`touchesCancelled` 立即用弹簧缩回并重新预约退出，pan 的
  生命周期会兜底处理取消；
- 放大和缩回使用明显低于临界阻尼的弹簧（展开约 0.42 秒、阻尼 0.58，
  允许轻微过冲），并从当前展示状态开始，以便触摸打断时平滑反向；
- 比例数字放在胶囊内顶部，填充升到文字区域时自动切为深色字；
- 放大时固定靠屏幕这一侧的边缘（左侧 Dock 固定左边缘，右侧 Dock 对称），
  弹簧放大到音量条的展开尺寸；初始按 Handle 当前纵向中心定位并避开
  safe area；
- 松手后缩回并预约 0.9 秒自动收起；期间再次触摸会立刻取消旧计时，松手后
  重新从 0.9 秒计时；打开后 2.5 秒未操作也会收起；
- 滑出动画完成后才把 Handle 从 alpha 0 渐变回可见（并恢复默认 0.32 背景
  透明度）；窗口列表变化或 App 进入后台会立即结束滑条会话。

运行中窗口的聚焦与「显示窗口」不直接调用 Swift 方法。宿主的
`MultitaskDockManager.bringMultitaskViewToFront(uuid:from:)` 是 Swift-only
（没有 `@objc` selector，release 构建也不会导出可调用的符号），所以
LCDock 改为调用已经在 `LCAppManagement.swift` 中提供的
`LCAppModel.runFromObjectiveC(multitask:containerFolderName:…)`。`runApp`
在窗口已经存在时会调用宿主的 `bringMultitaskViewToFront`（因此 PiP 处理、
`LCMaxOneAppOnStage`、缩放动画等宿主行为都会保留），传入
`running.appUUID` 可确保按实际容器找到窗口。找不到对应模型时回退到
LCDock 的简化聚焦逻辑。固定 App 的启动也走同一个 `runFromObjectiveC`，
容器使用宿主当前的 `uiSelectedContainer`。

`runFromObjectiveC`、`apps()`、`hiddenApps()` 都没有写进
`LCUITweakHelper.h`，所以 LCDock 通过 Objective-C runtime 按 selector 调用；
它们是 LiveContainer main 的 Add-on extension 提供的运行时 API，而不是
永久 ABI。`HostIntegration.isSupported` 会在启动时检查这些 selector 是否存在。

## 8. App 列表与图标

`AppCatalog` 不扫描目录，也不解析 `Info.plist` / `LCAppInfo.plist`。
LiveContainer main 在 `LCAppManagement.swift` 的
`LCUITweakHelper` 扩展中已提供 `@MainActor @objc` 的
`apps()`、`hiddenApps()` 和 `arm32EmuApps()`，以及
`LCUIAppListDidChangeNotification`。LCDock 使用前两个：

- `apps()` 是用户可见 App 的权威列表，`hiddenApps()` 是隐藏列表；
- 两者都由 `LCAppModel` 组成。`LCAppModel` 标了 `@objcMembers`，
  `appInfo` 可直接 KVC；`LCAppInfo` 提供 `relativeBundlePath`、
  `displayName()`、`bundleIdentifier()`、`bundlePath()`、`isShared`、
  `dataUUID` 等；
- 当前选中的容器来自 `LCAppModel.uiSelectedContainer`，所有容器来自
  `uiContainers`。因此运行窗口的 appUUID（容器 folderName）可以匹配任意
  属于该 App 的容器，而不只依赖默认 `dataUUID`；
- `AppCatalog.reload()` 接收列表变更通知后重建 `apps` / `hiddenApps`，
  再发 LCDock 自己的 `appCatalogDidChange` 通知。`DockCoordinator` 收到后
  刷新运行窗口元数据和 Dock 条目。App 设置页 `onAppear` 仍会主动 reload
  一次。

`InstalledApp` 是即时构建的轻量视图：它保留真实的 `LCAppModel` 引用以及
从宿主模型读出的字段。它不是持久化快照。`AppCatalog` 用 id、相对路径、
容器 UUID、bundle ID 和显示名建立字典索引，`makeEntries()` 不再扫描数组。

`PinnedApp` 现在只保存共享/私有标记与 `relativeBundlePath` 两项身份信息，
显示名、bundle ID、容器和图标每次从宿主模型读取。0.2.0 起不再提供旧版本
pinned JSON 的兼容解码或迁移。`PinnedApp.id` 为
`private:<relativeBundlePath>` 或 `shared:<relativeBundlePath>`，用于区分
同一相对路径的私有/共享副本，也用于 `moreApps` 的已固定过滤。

图标直接调用 LiveContainer 的底层生成器：
`+[UIImage generateIconForBundleURL:style:hasBorder:]`（`LCUtils.h`），
`style` 分别为 Light=0 / Dark=1，并固定传 `hasBorder:NO`。
`LCAppInfo.iconIsDarkIcon:` 也会生成并缓存 `LCAppIconLight.png` /
`LCAppIconDark.png`，但它固定传 `hasBorder:YES`；LCDock 不再读取这种带
描边的缓存文件，避免此前已去掉的图标白边重新出现。每个
`InstalledApp` 同时构建浅色和深色图标，`DockItemView` /
`DockHomeButtonView` 根据 trait collection 选择，并在主题切换时更新。
Home 图标由同一个生成器对 `Bundle.main.bundleURL` 生成。

`HostIntegration` 集中了宿主 App 列表、图标生成、`runFromObjectiveC` 启动、
`minimizeAllWindowsWithExcept:`、画中画管理、PID/缩放字段以及设置页注册的
selector 调用。它们在宿主中虽由 `@objc` 暴露，但部分没有写进 `LCUITweakHelper.h`（属于
LiveContainer main 的 Add-on extension，见 `LCAppManagement.swift`），所以
LCDock 把这些调用视为可检查的运行时约定，并在启动前由
`HostIntegration.isSupported` 检查 `apps`、`hiddenApps` 与
`runFromObjectiveC...` 是否存在。窗口 Chrome 的 hook selector 仍留在
`WindowChrome` 里，因为它们只在 swizzle 流程中使用。

## 9. 设置与 App 管理页

设置入口通过 `HostIntegration.registerSettingsPage`（回调宿主
`LCUITweakHelper.registerSettingsPage:`）注册，返回一个
`UIHostingController(rootView: DockSettingsView())`。主设置页是 SwiftUI
`Form`，包含：

- Dock：启用开关、左右侧选择；
- 外观：图标大小（30–76）、最大高度（25%–88%）、自动收起（0.8–10s）；
- App 入口；
- 关于：版本、GitHub 仓库链接、AGPL-3.0 协议链接（链接行不带前置图标）。

外观的三个滑块采用两行布局：第一行是本地化标签和右侧数值（数值使用
Foundation 的数字/百分比/时长格式），第二行是占满整行的 `Slider`。
因此滑条轨道长度与语言、Dynamic Type 无关。滑块的 accessibility label
和 value 由 `DockSliderRow` 统一设置。Dock 的 footer 只保留精简后的长按
提示；Appearance、App、About 原先的说明 footer 已删除。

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

右上角「清空」会先弹确认，确认后 `pinned = []`。页面 `onAppear` 时会让
`AppCatalog` 重新读取宿主 App 列表。固定行、更多 App 的名称和图标都来自
当前 `LCAppModel`；已卸载的固定项回退显示路径名，不会丢失固定记录。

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

`PinnedApp.id` 为 `private:<relativeBundlePath>` 或
`shared:<relativeBundlePath>`。持久化内容只有 `relativeBundlePath` 和
`isShared`；显示名、bundle ID、容器 UUID、图标均来自当前宿主模型，不在
偏好设置中保存快照。0.2.0 使用合成的 `Codable` 表示，不再提供旧版本
pinned JSON 的兼容解码或迁移逻辑。

## 11. 自动收起和失焦

- 打开/松手落到完全展开后，`scheduleAutoHide` 在
  `clampedAutoHideDelay`（默认 2.8s）后收起；
- Dock 内滚动会调用 `noteInteraction` 重置计时；
- 长按菜单打开时 `menuHoldCount` 阻止自动收起；菜单关闭后立即收起；
- 点击面板外的 `outsideButton` 立即收起；
- `UIApplication.willResignActiveNotification` 时收起，且不播放动画；
- 收起是 `DockDrawerState.progress → 0` 的几何动画；完成后隐藏面板宿主并刷新
  Handle。

## 12. 已知边界

- LiveContainer 一次只为一个 App 保留一个多任务窗口；目前没有 window
  group / 分屏抽象；
- 共享 App 没有私有数据目录，因此 `打开数据文件夹` 对它们禁用；
- `WindowChrome` 依赖 LC 的私有属性与约束实现，LiveContainer main 更新
  这些内部实现后必须重新验证；
- 所有 hook 都只在 host 进程、且所有要求 selector 都存在时才会安装；
- 运行时没有自动化 UI 测试，`CI` 只负责编译与产物验证。

## 13. 本地化与资源 bundle

所有界面文案集中放在 `LCDock/Resources/Localizable.xcstrings`（source
language 为 `en`，当前提供 `en` 与 `zh-Hans`）。Xcode 把它编译为 framework
内的 `en.lproj/Localizable.strings` 和 `zh-Hans.lproj/Localizable.strings`，
随 `LCDock.framework` 一起交付。

- 代码使用 `L10n.Key` 枚举里的语义 key（如 `lcdock.settings.enable`），
  通过 `L10n.string(_:)` 取值；key 的译文只存在于 catalog，调用点不再
  同时写中英文两个字符串。
- `L10n` 用 `Bundle(for: BundleToken.self)` 取得 LCDock 自己的 framework
  bundle，再以 `Bundle.main.preferredLocalizations`（宿主实际采用的
  localization）作为偏好，调用 `Bundle.preferredLocalizations(from:forPreferences:)`
  从 framework 的 `en` / `zh-Hans` 资源中选择，并加载对应的 `.lproj`
  bundle 后查表。不能用 `Bundle.main` 直接查字符串：那是 LiveContainer 宿主
  进程的 bundle，里面没有这些 key。
- 语言选择不再使用 `Locale.preferredLanguages` 手写 `isChinese` 判断。
  以后增加语言只需在 string catalog 里补充对应语言，不需要改 Swift 代码。
- `LCDock/Resources` 由 Xcode 的 Resources build phase 处理；`project.yml`
  的 `LCDock` target 是 `framework`，所以这些资源与二进制在同一个 bundle
  中。`scripts/build.sh` 和 CI 会检查 `en` / `zh-Hans` 的
  `Localizable.strings` 是否真的进入了 framework。
