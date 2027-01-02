# LCDock

[![CI](https://github.com/jia1e/LCDock/actions/workflows/ci.yml/badge.svg)](https://github.com/jia1e/LCDock/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/jia1e/LCDock?display_name=tag&sort=semver)](https://github.com/jia1e/LCDock/releases)
[![License: AGPL-3.0](https://img.shields.io/badge/license-AGPL--3.0-blue.svg)](LICENSE)

LCDock 是一个运行在 **LiveContainer 宿主进程**中的多任务 Dock 插件。它把
LiveContainer 的虚拟多任务窗口放进一个可以从屏幕左/右边缘呼出的竖向
Dock，让 iPhone 和 iPad 上的多任务切换更顺手。

> 当前版本：**0.2.2**。只支持 LiveContainer 的虚拟多任务窗口模式，不改变
> LiveContainer 本体，也不需要给 LiveContainer 打补丁。

## 功能

- **边缘 Handle**：贴边显示细胶囊；轻点显示/隐藏 Dock，向内、向外拖动
  时 Dock 与 Handle 一起跟手移动，完全打开后继续向内拖会有弹性回弹。
- **可调整位置**：Dock 收起时长按 Handle 约 0.38 秒后可上下拖动，松手会
  自动吸附到最近的左右边缘；水平安全区和 10pt 边距都会跟随屏幕方向变化。
- **固定 App**：在设置里固定常用 App；固定的 App 会按你排列的顺序显示。
- **运行中的 App**：Dock 会出现在 LiveContainer 中运行的 App，未固定的
  运行中 App 与固定项之间会用分割线分开；运行中的图标旁会显示小圆点。
- **窗口管理**：长按 Dock 图标可以全屏/退出全屏、显示/隐藏窗口、启用
  画中画、复制 PID、退出 App、固定/取消固定，以及打开该 App 的私有数据
  文件夹。
- **窗口缩放**：选择「缩放比例」会收起 Dock 并隐藏边缘 Handle，从同一
  屏幕侧边滑出液态玻璃风格的独立竖向滑条（不压暗屏幕）；上下拖动可在
  50%–200% 间调整窗口，松手后滑条自动滑出，Handle 再渐变回默认状态。
- **回到 LiveContainer**：Dock 第一个图标是 LiveContainer 主界面，点击会
  最小化所有多任务窗口并回到主界面。
- **外观**：支持浅色/深色模式，App 图标会随外观使用对应的浅色/深色
  版本；还可以调整图标大小、Dock 最大高度和自动收起延迟。Dock 上下内边距
  为 12pt。
- **窗口边缘**：已有窗口的描边会跟随系统明暗主题切换。可见且未最大化的
  虚拟窗口带阴影；最前可见窗口阴影较大，其余窗口较小，切换聚焦时平滑过渡。
  非最大化窗口显示 30pt 自定义标题栏和居中标题：三颗红绿灯默认是三个小点，
  点按后在左上角展开为更大的液态玻璃按钮组（红=退出、黄=隐藏窗口、绿=全屏），
  并可伸入内容区域。点内容区域、点标题栏非红绿灯区域或约 3 秒无操作会还原
  为小点。点按标题栏空白处会像点 Dock 图标一样把窗口置前；操作红绿灯时只
  提升窗口层级，不播放聚焦弹跳。长按标题栏拖动期间按钮组保持展开，松手后
  还原。最大化后标题栏隐藏，可从 Dock 图标菜单退出全屏。
- **App 管理页面**：与「外观」同级的 App 入口会进入独立页面；「固定的
  App」可拖动排序或用减号移除，「更多 App」可用加号添加。右上角「清空」
  可一键清空固定项，操作前会确认。
- **关于**：LCDock 设置页底部会显示版本号、GitHub 仓库入口和开源协议。
- **本地化**：界面文案集中在 String Catalog（`Localizable.xcstrings`），
  目前提供 English 和简体中文，语言由宿主实际使用的本地化决定。

## 环境要求

- iOS 16 或更高版本（构建需要 iOS 26 或更新的 SDK）。
- 安装了 **LiveContainer main** 的虚拟多任务功能。
- 插件只会在 LiveContainer 宿主进程中启用；在 guest App 进程中不会生效。

## 安装

1. 从 [Releases](https://github.com/jia1e/LCDock/releases) 下载最新版本的
   `LCDock.framework.zip` 和 `SHA256SUMS`。
2. 在下载目录校验文件（可选）：

   ```sh
   shasum -a 256 -c SHA256SUMS
   ```

3. 解压得到 `LCDock.framework` 目录：

   ```sh
   unzip LCDock.framework.zip
   ```

4. 把 **整个 `LCDock.framework` 目录**放进 LiveContainer 的
   `Tweaks/UIAddOns/` 目录。
5. 如果之前安装过 0.1.x，请先删除旧的
   `Tweaks/UIAddOns/LCDock.dylib`；不要同时保留旧的 `.dylib` 和新的
   `.framework`。
6. 确认 LiveContainer 的 UI Add-ons 功能已开启，然后完全退出并重新打开
   LiveContainer。
7. 进入 LiveContainer 的 `设置 → Add-ons → LCDock.framework`（部分版本显示为
   `LCDock`），启用插件，再进入同一行的 LCDock 设置页。

> 0.2.0 起发布格式改为 framework，旧版 `LCDock.dylib` 不再受支持。0.2.0
> 也不包含旧版固定项数据的迁移兼容；从旧版本升级时请重新检查固定项和设置。

## 使用

### Handle 手势

- **轻点 Handle**：显示或隐藏 Dock。
- **向内拖动**：Dock 和 Handle 会跟随手指一起从边缘拉出；完全展开后继续
  向内拖会有弹性位移，松手回到完全展开。
- **向外拖动**：Dock 会跟随手指收回，松手后关闭。
- **长按 Handle**：进入位置调整状态后上下拖动；拖过屏幕中线后松手可切换
  到另一侧边缘。

Handle 默认使用低透明度显示，触摸时会变清晰，延迟一段时间后恢复。Dock
和 Handle 始终与屏幕边缘保持 10pt 间距；Handle 的可拖动区域包含胶囊本身
和到边缘之间的 10pt 空隙。

### Dock 内容

- 第一个位置永远是 **LiveContainer**。点击它会最小化全部多任务窗口并回到
  LiveContainer 主界面。
- 后面是**固定的 App**。
- 如果存在未固定的运行中 App，固定项和运行中项之间会显示分割线。
- 运行中的 App 图标旁会显示一个小圆点：普通运行状态为浅色，隐藏或最小化
  的窗口为橙色；图标本身不会变淡。
- 点击运行中的 App 会把对应窗口带到前台；点击未运行的固定 App 会通过
  LiveContainer 正常启动它。
- 点击 Dock 外部、打开过长按菜单后菜单失去焦点、应用进入后台，或等待自动
  收起时间到达时，Dock 都会收起。

### 长按图标菜单

长按 Dock 中的 App 图标后会分组显示：

1. 窗口操作：全屏 / 退出全屏、显示 / 隐藏窗口、启用画中画、缩放比例
2. App 操作：固定 / 取消固定、打开数据文件夹（仅对拥有私有容器的非共享 App 可用）
3. 辅助：复制 PID
4. 退出（红色，仅运行中的 App 显示）

选择「缩放比例」后 Dock 会收起，边缘 Handle 完全隐藏。竖向滑条与原来的
Dock 在同一侧出现、位置跟随 Handle 的纵向位置：整个滑条都能上下拖动，
根据滑动距离调整窗口。向上拖动放大、向下拖动缩小；范围 50%–200%，比例
数字显示在胶囊顶部。浅色和深色模式下都使用暗色液态玻璃背景和近白填充。
按下即按音量条的展开尺寸弹性放大，并固定靠屏幕侧边缘为原点、暂停自动
收起计时（不需要先移动手指）；松手立即缩回，并重新开始自动收起的延迟计时，
期间再次触摸/拖动仍会重新计时。随后 Handle 渐变恢复；点击屏幕其他位置也
可以立即结束调整。

### 设置

在 `设置 → Add-ons → LCDock` 中打开设置页，可以：

- 启用/关闭 LCDock，选择停靠左边缘或右边缘；
- 调整图标大小、Dock 最大高度和自动收起时间；
- 从 **App** 入口进入「固定的 App / 更多 App」页面：
  - 点击红色减号把 App 从固定列表移除；
  - 点击绿色加号把它添加到固定列表；
  - 固定 App 右侧的拖拽手柄可直接拖动排序；
  - 右上角「清空」会清空全部固定 App（会先确认）；
- 在「关于」中查看版本号、GitHub 仓库和 AGPL-3.0 开源协议。

## 已知限制

- 仅支持 LiveContainer 的**虚拟多任务窗口**模式，不适用于其他模式或其他
  多任务实现。
- 当前 LiveContainer 的实现是一个 App 对应一个窗口；不支持把同一个 App
  的多个窗口分到不同 Dock 项里，也没有分屏布局。
- 共享 App 没有私有数据目录，因此「打开数据文件夹」不可用。
- 插件依赖 LiveContainer main 的内部运行期 selector；如果 LiveContainer
  更新了这些内部实现，需要等待 LCDock 适配。当前验证基线为 LiveContainer
  main `527ea7e`。
- 当宿主 App 中未找到 LiveContainer 的预期运行期类时，插件会保持不激活并
  只写入日志。

## 从源码构建

需要 macOS、Xcode（含 iOS 26+ SDK）和 XcodeGen：

```sh
git clone https://github.com/jia1e/LCDock.git
cd LCDock
xcodegen generate
scripts/build.sh
```

构建产物位于 `dist/LCDock.framework.zip` 和 `dist/SHA256SUMS`。完整的构建、交叉
编译和发布流程见 [docs/BUILDING.md](docs/BUILDING.md)；实现细节见
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)。每个版本的变更记录见
[CHANGELOG.md](CHANGELOG.md)。

## 反馈

请在 [GitHub Issues](https://github.com/jia1e/LCDock/issues) 中反馈问题；
提交时请注明 LiveContainer 版本、iOS 版本和设备型号。

## 许可证

本项目采用 **GNU Affero General Public License v3.0（AGPL-3.0）**，
详见 [LICENSE](LICENSE)。
