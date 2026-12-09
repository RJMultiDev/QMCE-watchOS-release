# QMCE-watchOS — build front

公开仓库，**只负责构建与分发**。源码在私有仓 [`RJMultiDev/QMCE-watchOS`](https://github.com/RJMultiDev/QMCE-watchOS)，
本仓不含任何源码副本。

## 它做什么

`build-and-package` 作业用一把**只读 deploy key** 拉私有仓，跑完源码仓自己的验证链，
再把发布产物压成 **AES-256 加密 zip**：

1. `check-contract.py` — op 声明 ↔ OpRouter 实现 ↔ Swift 调用三方对齐，外加扫描 watchOS 上不存在的 API
2. `QMCE.Sign.Tests` — 22 条真机抓取向量，逐字节校验 C# 签名移植
3. `QMCE.Kernel.Tests` — 服务端 API 契约与签名注入
4. `dotnet publish QMCE.Host -r linux-x64 --self-contained`
5. `xcodegen` + `xcodebuild` 编 watchOS 真机 slice + `build-for-testing` 编契约测试（`watchos` 作业）
6. **启动冒烟**：直接跑 publish 出来的二进制，`/health` + `ws-probe.py` 走完线格式契约
7. **访问密钥门控**：无密钥 / 错密钥必须 401，对密钥必须通——鉴权静默放行比漏注册更难发现
8. `7z -tzip -mem=AES256` 加密打包（含 host + `.app` + 探针）
9. **解密回归**：用正确口令解一次并断言错误口令失败；再把解出来的二进制**重新跑一遍探针**，
   证明打包没有破坏可执行位和内容

第 5～6 步不是走形式：正是它抓到了 `QMCE.Host` 漏注册 `OpRouter`，导致 `/ws` 对每个连接抛
`Unable to resolve service for type 'QMCE.Kernel.OpRouter'` 并返回 500——也就是手表端整条 API
面在运行时从未通过。服务端 28 个契约测试当时全绿，因为它们各自 `new OpRouter(...)`，
从不经过组合根。

## 产物

- `QMCE-watchOS-host-<sha>.zip` — 加密，口令线下分发；**自包含**，目标机不需要预装 .NET 或
  ASP.NET Core 运行时（解包约 99 MB，含运行时）
- `tools/ws-probe.py` — 也打在包里，对着跑起来的宿主直接验协议
- `QMCE-watchOS-host-<sha>.zip.sha256` — **不加密**，校验包体完整性
- `SHA256SUMS.txt` — **不加密**，校验包内每个文件，无需口令

```bash
sha256sum -c QMCE-watchOS-host-<sha>.zip.sha256
7z x QMCE-watchOS-host-<sha>.zip          # 提示输入口令
sha256sum -c SHA256SUMS.txt
./QMCE.Host/QMCE.Host --port=8765 &
python3 tools/ws-probe.py 8765            # 顺手验一遍契约
```

zip 是 WinZip AES-256（AE-1/AE-2）加密：**文件内容**没有口令读不出来。条目**名字**不加密——
7-Zip 的 zip 处理器根本不支持头部加密（`-mhe` 只对 `.7z` 容器有效），而这里的名字只有
`QMCE.Host/...` 和 `BUILD-INFO.txt`，本身不含敏感信息。要连文件名一起藏，就得换成 `.7z`，
那就不再是 zip 了。

## 边界

- **watchOS 应用已产出**（此前此处写的"本账号拿不到 macOS runner"是错的）：公开仓的 standard
  GitHub-hosted runner 含 macOS 是免费的，不可分配的只是 `macos-14` 这个 image，`macos-15` 可用。
  `watchos` 作业编出 `QMCEWatch.app`（`Release-watchOS`），Mach-O 层核验含 `arm64_32` 切片、
  `LC_BUILD_VERSION platform 4`（watchOS）、Bundle ID `rj.qmce.watch`，并作为 `QMCEWatch.app/`
  一并打进加密 zip。代价是 `build` 现在 `needs: watchos`：macOS 队列有容量抖动，排队失败会连宿主
  发布一起挡住（宁可产物一致，也不要"有时含 app 有时不含"）。
- 产物是可执行的 QQ 协议客户端内核宿主，含 Lagrange.Core 依赖。自用可以，**别拿去公开分发**。

## 权限设计

| 项 | 取值 | 原因 |
|---|---|---|
| deploy key | 私有仓 `read_only: true` | 明文私钥存在公开仓的 secret 里，绝不能对源码仓有写权限 |
| 触发方式 | 仅 `workflow_dispatch` 与 `push: main` | 不用 `pull_request_target`，避免 fork 侧把 secret 当出口 |
| `permissions` | `contents: write`（仅本公开仓） | 只够发 Release，碰不到私有仓 |

⚠️ 私有仓的测试夹具含历史抓取的真实 QQ 号与会话 token。它们不会进产物（产物只有 publish
输出），但源码仓转公开前需要先脱敏。
