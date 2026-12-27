# 书页 Bookleaf

像翻书一样阅读 PDF 的跨平台阅读器，用 Flutter 写成，支持 Android、iOS、Web、Windows、macOS 和 Linux。

## 功能

- **书架**：导入本地 PDF，按最近打开排序；重复文件只保留一份。导入时可自定义书名和封面（自动取第一页、自选图片或不设置），之后也能在「编辑书名与封面」里修改。
- **书本管理**：显示封面、书名、文件大小和阅读进度；可编辑书名与封面、设置页码起点、删除。编辑面板会显示文件名、大小、页数和导入时间。
- **大文件导入**：分块读取并写入，不会先把整份文件读进内存；导入时显示进度，读取页数用渐进加载，先测量第一页即可得到总页数。
- **渐进打开**：打开大文件时先显示文档进度，页面加载中显示百分比，先测好第一页就能开始阅读。
- **自由的页码**：设置页码起点，物理页和显示页码分离；跳页时输入的是你在书上看到的页码。
- **书签**：为当前页添加、改名、删除书签，标题默认是当前显示页码。
- **章与节**：在当前页手动添加章或小节；也可以把 PDF 自带目录导入为章节，之后自由改名或调整页码。
- **PDF 目录**：直接读取并跳转文档自带的书签目录。
- **全文搜索**：在当前文档内搜索文本，支持区分/忽略大小写，逐处跳转并高亮。
- **夜间模式**：日间、夜间、跟随系统三档；可选择把夜间模式下的图片一并反色（适合扫描版）。
- **三种阅读方式**：上下连续滚动、左右单页翻页、左右双页对开。
- **阅读体验**：点击空白显示/隐藏工具栏，双击缩放，单指拖动和双指缩放，支持键盘方向键翻页；可保持屏幕常亮。
- **本地优先**：PDF 和所有阅读记录只保存在本机。

## 平台与产物

GitHub Actions 在每次推送到 `main` 时自动编译并运行静态检查和测试，产物可在对应工作流的 Artifacts 中下载：

| 平台 | 产物 |
| --- | --- |
| Android | `bookleaf-android`（APK，release） |
| Web | `bookleaf-web.zip` |
| Windows | `bookleaf-windows.zip` |
| macOS | `bookleaf-macos.zip` |
| Linux | `bookleaf-linux.tar.gz` |
| iOS | `bookleaf-ios-unsigned.zip` |

### 安装说明

- **Android**：安装 APK 时需要在系统设置中允许“安装未知来源应用”。
- **Web**：解压后放在任意静态文件服务器上通过 HTTP(S) 访问，不能直接双击 `index.html` 打开。
- **Windows**：解压后运行 `bookleaf.exe`；首次运行可能需要允许防火墙或 SmartScreen 提示。
- **macOS**：解压得到 `bookleaf.app`，因为未签名和公证，首次打开需要在 Finder 中右键“打开”，或到“系统设置 → 隐私与安全性”中放行。
- **Linux**：解压后运行 `bundle/bookleaf`，需要系统提供 GTK 3 运行库。
- **iOS**：产物未签名，需要自行用 Xcode / 开发者证书签名并安装到设备。

## 本地开发

需要 Flutter 3.50+（Dart 3.14+）。首次运行会拉取依赖并下载 PDFium 原生库。

```bash
flutter pub get
flutter analyze
flutter test
flutter run
```

按平台构建：

```bash
flutter build apk --release
flutter build web --release
flutter build windows --release
flutter build macos --release
flutter build linux --release
flutter build ios --release --no-codesign
```

PDFium 通过 Dart native assets 在构建时下载。CI 的 Linux 构建需要 `clang`、`cmake`、`ninja`、GTK 3 开发包等常规 Flutter Linux 依赖。

## 数据存储

- 书架信息、页码起点、书签、章节、阅读进度和阅读偏好在各平台的应用数据目录的 `SharedPreferences` 中。
- PDF 原文件在桌面/移动端存放在应用支持目录的 `pdfs/` 下，封面存在 `covers/` 下；Web 则分别存放在浏览器 IndexedDB 的 `pdfs` 和 `covers` 里。
- 封面图片会缩小到 480 像素宽后保存（PNG）；没有自定义封面时，用书名首字生成纯色封面。
- 卸载应用或清除浏览器站点数据会删除这些内容。应用不会上传 PDF 或阅读记录。

## 已知限制

- iOS 构建未签名，不能直接安装。
- macOS 构建未签名、未公证；仍未启用沙盒外的完全磁盘访问，只能通过文件选择器选择 PDF（已申请 `user-selected.read-only` 权限）。
- Web 端的 PDFium 体积较大，首次加载需要下载。
- Web 没有文件系统，导入时浏览器仍会把文件读进内存后写入 IndexedDB；移动端和桌面端则是流式写入。
- 目前一次导入一个 PDF；书架上可随时导入多本。
- 加密 PDF 目前对“读取后仍要求密码”的文档只做有限重试。
- 双页对开按封面单独一页、之后两页一组排列，不提供从右到左（RTL）装订设置。
