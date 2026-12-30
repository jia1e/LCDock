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

脚本使用：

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

并把产物复制到（已被 git 忽略的）`dist/`：

- `dist/LCDock.dylib`：`arm64` 动态库，由 `OTHER_LDFLAGS` 的
  `-Wl,-adhoc_codesign` 写入 ad-hoc 签名；
- `dist/SHA256SUMS`：`sha256` 校验文件。

`DERIVED_DATA` 默认是仓库里的 `build/`，可以通过环境变量覆盖。

如需在没有完整 Xcode 的 Linux 容器里交叉编译，可使用 xtool：

```sh
xtool dev build --configuration release --scheme LCDockBuildHost
cp xtool/LCDockBuildHost.app/LCDock.dylib dist/LCDock.dylib
shasum -a 256 dist/LCDock.dylib > dist/SHA256SUMS
```

`LCDockBuildHost` 是只为给 xtool 提供 app 目标存在的空壳，不是交付物；
实际的动态库目标是 `LCDock`。

版本号的唯一来源是 `project.yml` 中的 `MARKETING_VERSION`。`LCDock` target
有一个 pre-build phase 运行 `scripts/generate-dock-info.sh`，每次构建时
把 `LCDock/DockInfo.swift` 的 `version` 同步为该 build setting；内容未变时
不会重写文件。改动版本后，把自动生成的 `DockInfo.swift` 一起提交即可，不再
手工改第二处数字。

## CI 和发布

`.github/workflows/ci.yml` 在 push 到 `main`、pull request 和手动触发时
运行：直接使用仓库中已生成的 `LCDock.xcodeproj` 调用 `scripts/build.sh`，
检查签名并上传 `LCDock.dylib` 与 `SHA256SUMS` artifact。修改
`project.yml` 后请在本地先执行 `xcodegen generate` 并提交更新后的工程文件。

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
   git tag -a v0.1.1 -m "LCDock v0.1.1"
   git push origin v0.1.1
   ```

5. 等待 Release workflow 完成，在 GitHub Releases 检查附件：
   `LCDock.dylib`、`SHA256SUMS`。

`dist/` 是构建输出，不纳入版本控制。Release 附件才是发布版本。

## 代码检查

CI 现在执行的检查：

```sh
file dist/LCDock.dylib
codesign --verify --strict dist/LCDock.dylib
(cd dist && shasum -a 256 -c SHA256SUMS)
```

运行时交互必须在安装了 LiveContainer 的 iOS/iPadOS 设备上验证；普通
`xcodebuild` / CI 只能保证编译和链接通过。
