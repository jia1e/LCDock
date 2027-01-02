# 构建与发布

## 环境

- macOS 与支持 iOS 26+ SDK 的 Xcode；
- XcodeGen（`project.yml` 是项目配置的唯一来源，`LCDock.xcodeproj` 是生成物）；
- Bash。

项目部署目标为 iOS 16，但源码使用了 iOS 26 才提供的
`UIScrollView.topEdgeEffect` API（带 `#available` 保护），所以编译需要
iOS 26 或更新 SDK。

## 本地构建

```sh
cd LCDock
xcodegen generate      # 修改 project.yml 后需要重新执行
scripts/build.sh
```

`LCDock` target 是动态 framework。脚本使用：

```sh
xcodebuild \
  -project LCDock.xcodeproj \
  -scheme LCDock \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$DERIVED_DATA" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
  build
```

然后把 `LCDock.framework` 复制到（已被 git 忽略的）`dist/`，检查
`en.lproj/Localizable.strings` 与 `zh-Hans.lproj/Localizable.strings` 是否存在，
用 `codesign --force --sign - --pagesize 16384` 对 framework bundle 做
ad-hoc 签名，`build.sh` 还会检查 `codesign -dv` 输出里的 `Page size=16384`。
最后：

- `dist/LCDock.framework/`：`arm64` 动态 framework，`Info.plist`、二进制和
  `Localizable.strings` 资源都在 bundle 内；
- `dist/LCDock.framework.zip`：framework 的 zip 包，是实际发布附件；
- `dist/SHA256SUMS`：`LCDock.framework.zip` 的 `sha256` 校验文件。

`DERIVED_DATA` 默认是仓库里的 `build/`，可以通过环境变量覆盖。

> **签名 page size 必须是 16384。** arm64 iOS 的代码签名使用 16 KiB 页。
> 较老的 macOS 的 `codesign` 默认按 4 KiB 页签名，生成的
> framework 在构建机上仍能通过 `codesign --verify`，但在设备上会因 code
> signature 的 invalid page 被拒绝。`scripts/build.sh` 会把 `--pagesize
> 16384` 显式传给 `codesign` 并检查结果；CI 的 Verify artifact 步骤也会断言
> `Page size=16384`。

如需在没有完整 Xcode 的 Linux 容器里交叉编译，可使用 xtool：

```sh
xtool dev build --configuration release --scheme LCDockBuildHost
scripts/package-xtool.sh
```

`package-xtool.sh` 从
`xtool/.xtool-tmp/DerivedData/Products/Release-iphoneos/LCDock.framework`
取**完整的 framework 产品**（包含 `Headers/`、`Modules/`），把 xtool 没有
放进 bundle 的
`Modules/LCDock.swiftmodule/Project/arm64-apple-ios.swiftsourceinfo`
从 build intermediates 补回去，然后以同样的 `--pagesize 16384` 做 ad-hoc
签名并生成 `dist/LCDock.framework.zip` 与 `dist/SHA256SUMS`。不要从
`xtool/LCDockBuildHost.app/Frameworks/LCDock.framework` 打包：那是被剥离了
头文件和 Swift module 的 app-embedded 副本。若 xtool 在容器中运行，请在能
访问该仓库的 macOS 宿主上执行打包脚本；可以用 `XTOOL_DERIVED_DATA` 覆盖
DerivedData 路径，或把 framework 目录作为脚本的第一个参数。

`LCDockBuildHost` 是只为给 xtool 提供 app 目标存在的空壳，不是交付物；
实际的 framework 目标是 `LCDock`。xtool 仍会把 stripped 副本嵌入
`LCDockBuildHost.app/Frameworks/`，但发布包应使用上述完整产品。

版本号的唯一来源是 `project.yml` 中的 `MARKETING_VERSION`。`LCDock` target
有一个 pre-build phase 运行 `scripts/generate-dock-info.sh`，每次构建时
把 `LCDock/DockInfo.swift` 的 `version` 同步为该 build setting；内容未变时
不会重写文件。改动版本后，把自动生成的 `DockInfo.swift` 一起提交即可，不再
手工改第二处数字。

## CI 和发布

`.github/workflows/ci.yml` 在 push 到 `main`、pull request 和手动触发时
运行：直接使用仓库中已生成的 `LCDock.xcodeproj` 调用 `scripts/build.sh`，
解压后检查 framework 签名和两份本地化资源，并上传
`LCDock.framework.zip` 与 `SHA256SUMS` artifact。修改 `project.yml` 后请在
本地先执行 `xcodegen generate` 并提交更新后的工程文件。

`.github/workflows/release.yml` 在推送 `v*` tag 时运行，用相同流程构建，
并通过 `gh release create` 创建 GitHub Release、上传上述两个文件。所需的
`GITHUB_TOKEN` 由 Actions 提供，workflow 仅给 release job 授予
`contents: write` 权限。

发布一个版本：

1. 更新 `project.yml` 的 `MARKETING_VERSION`；构建阶段会用
   `scripts/generate-dock-info.sh` 自动更新 `LCDock/DockInfo.swift` 的
   `version`，把生成结果一起提交；
2. 更新 `CHANGELOG.md` 和 README 中必要的版本描述；
3. 提交并推送 `main`；
4. 创建带注释的 tag 并推送：

   ```sh
   git tag -a v0.2.2 -m "LCDock v0.2.2"
   git push origin v0.2.2
   ```

5. 等待 Release workflow 完成，在 GitHub Releases 检查附件：
   `LCDock.framework.zip`、`SHA256SUMS`。

0.2.0 起只发布 framework 包，不再附带 `LCDock.dylib`。`dist/` 是构建输出，
不纳入版本控制；Release 附件才是发布版本。

## 代码检查

CI 现在执行的检查：

```sh
(cd dist && shasum -a 256 -c SHA256SUMS)
unzip -q dist/LCDock.framework.zip -d /tmp/lcdock-artifact
file /tmp/lcdock-artifact/LCDock.framework/LCDock
codesign --verify --strict /tmp/lcdock-artifact/LCDock.framework
SIGN_INFO="$(codesign -dv --verbose=4 /tmp/lcdock-artifact/LCDock.framework 2>&1)"
grep -q '^Page size=16384$' <<< "$SIGN_INFO"
test -f /tmp/lcdock-artifact/LCDock.framework/en.lproj/Localizable.strings
test -f /tmp/lcdock-artifact/LCDock.framework/zh-Hans.lproj/Localizable.strings
```

运行时交互必须在安装了 LiveContainer 的 iOS/iPadOS 设备上验证；普通
`xcodebuild` / CI 只能保证编译和链接通过。
