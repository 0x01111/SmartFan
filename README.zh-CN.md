# SmartFan

[English](README.md) | [简体中文](README.zh-CN.md) | [详细使用手册](docs/USER_GUIDE.zh-CN.md)

[![CI](https://github.com/0x01111/SmartFan/actions/workflows/ci.yml/badge.svg)](https://github.com/0x01111/SmartFan/actions/workflows/ci.yml)
[![Platform](https://img.shields.io/badge/platform-macOS%2012%2B%20(Intel)-blue.svg)](#兼容性与免责声明)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)
[![Release](https://img.shields.io/badge/release-v2.2.0-orange.svg)](https://github.com/0x01111/SmartFan/releases)

轻量、开源、原生多传感器融合的 **Intel Mac 智能风扇温控套件**，包含：
- **原生 AppleSMC 控制工具（`smc-tool`）**：纯 C + IOKit，零第三方依赖
- **零 fork 智能温控后台守护进程（`smartfan_daemon.py`）**：常驻原生 `ctypes` IOKit `AppleSMC` 连接（约 0.1% CPU、~5 MB 内存，异常自动回退 `smc-tool`）+ `launchd` 常驻服务
- **彩色原生菜单栏 App（`SmartFan.app`）**：Swift + AppKit，零子进程遥测、自动跟随系统切换中/英文、支持 `°C / °F` 切换、双行紧凑状态栏、实时温控曲线图与面板内起转/满速微调、手动定速滑块、单/双风扇自适应、开机自启、检查更新、6 种主题配色与 8 块彩色传感器卡片（含内置 SSD 与散热片）
- **命令行工具（`smartfan`）**：终端实时监控、曲线预览、免 `sudo` 热切换模式

> **兼容性与免责声明**
> - 当前版本面向 **Intel 芯片 Mac（AppleSMC `fpe2` / `sp78` 键值）**，已在 `MacBookPro11,4`（macOS 12 Monterey）实测通过。
> - **暂不支持 Apple Silicon（M1 / M2 / M3 / M4）**。
> - 本工具涉及底层 SMC 风扇转速写入，尽管内置高温强制满转与退出自动恢复原厂控制机制，仍请自行评估使用风险。

---

[A1398 实测与优化指南](docs/A1398.md) · 生成只读温控报告，对比单屏和双屏。

## 界面预览

### 顶部彩色状态栏（6 种配色 / 温感自动变色）
![SmartFan 彩色状态栏](./docs/screenshots/menubar-themes.png)

### 智能温控面板（自动适配中/英文系统语言）
![SmartFan 智能温控面板](./docs/screenshots/control-panel-zh.png)

---

## 方案对比

| 特性 | **SmartFan（本项目）** | **Macs Fan Control（免费版）** | **macOS 原厂 SMC** |
| :--- | :---: | :---: | :---: |
| **价格与开源** | 免费开源（MIT） | 免费（多预设需付费 Pro） | 系统内置 |
| **多传感器融合**（CPU + PECI + 核显 + SSD + PCH + 电池 + 掌托） | 支持 | 不支持（每风扇仅绑 1 个传感器） | 内部黑盒 |
| **多点非线性曲线 & 实时曲线图** | 支持（5 点分段 + 实时亮点图） | 不支持（单段直线） | 苹果固定策略 |
| **非对称 EMA 平滑 + 滞回防抖 + 速率限制** | 支持（快升缓降） | 基础趋势滤波 | 支持 |
| **插电 / 电池自动感知** | 支持（电池自动偏安静 +3°C） | 不支持 | 部分支持 |
| **多模式预设 & 手动定速滑块** | 支持（6 种模式，2 秒热生效） | 仅 Pro 版支持 | 不支持 |
| **休眠 / 唤醒平滑保护** | 支持 | 支持 | 系统内置 |
| **高温强制兜底 + 退出自动交回原厂** | 支持（≥92°C 满转 + 退出恢复） | 支持 | 系统内置 |
| **双行紧凑彩色状态栏 + 一键开机自启** | 支持（6 种配色 + 可选传感器） | 单色图标 | 无 |
| **命令行工具 & JSON 配置文件** | 支持（`smartfan` + `config.json`） | 不支持 | 无 |
| **Apple Silicon（M 芯片）支持** | 暂不支持 | 支持 | 系统内置 |

---

## 温控模式说明

可在菜单栏、控制面板或命令行随时切换（免 `sudo`，2 秒内热生效）：

| 模式 | 起转温度 | 满速温度 | 适用场景 |
| :--- | :---: | :---: | :--- |
| **均衡（`balanced`）**（默认） | 55°C | 88°C | 日常推荐，轻载静音、中高负载平滑积极散热 |
| **静音（`silent`）** | 62°C | 93°C | 夜间、开会或纯文档/网页浏览 |
| **性能强冷（`performance`）** | 48°C | 83°C | 编译、渲染、高负载任务，优先压温防降频 |
| **手动定速（`manual`）** | 固定转速 | 固定转速 | 拖动滑块或命令行固定任意 RPM（≥92°C 高温保护仍生效） |
| **全速（`full_blast`）** | 立即满转 | 立即满转 | 所有风扇立刻 100% 满速运转，极限快速降温 |
| **原厂自动（`auto`）** | 系统决定 | 系统决定 | 完全交回 macOS SMC 自动控制 |

- **插电 / 电池自适应**：使用电池时，`balanced` 与 `silent` 模式会自动往安静方向偏移 `+3°C`。
- **全模式安全兜底**：任意模式下，只要 CPU 单核 ≥ `92°C` 或 PECI ≥ `94°C`，都会立刻绕过限速全速散热。

---

## 快速开始

### 方式一：直接下载安装包（推荐，免编译）
1. 前往 [GitHub Releases](https://github.com/0x01111/SmartFan/releases) 下载 **`SmartFan-v2.2.0-macOS-Intel.dmg`**。
2. 双击打开 `.dmg`，将 **`SmartFan.app`** 拖入 **Applications（应用程序）**。
3. 打开 **`SmartFan.app`**（首次打开若系统提示未公证签名，右键 App 选择「打开」即可）。
4. 在控制面板中点击 **「安装 / 启动后台服务」**，输入一次管理员密码即可完成安装。

### 方式二：从源码编译
环境要求：Intel Mac（macOS 12+）及 Xcode Command Line Tools（`xcode-select --install`）。

```bash
git clone https://github.com/0x01111/SmartFan.git
cd SmartFan
./build_app.sh
# 可选：生成 .dmg 和 .zip 安装包到 dist/
./package_dmg.sh
```

```bash
# 复制到应用程序目录并启动
cp -R SmartFan.app /Applications/
open /Applications/SmartFan.app
```
在弹出的控制面板中点击 **「安装 / 启动后台服务」**（或直接在终端运行 `sudo ./install.sh`），输入一次管理员密码即可完成安装并接管智能温控。

> 提示：如果之前安装过 Macs Fan Control 等风扇软件，建议关闭其开机自启，避免两个程序同时写 SMC 冲突。

---

## 命令行用法（安装后免 `sudo`）

```bash
smartfan status            # 查看温度、主导传感器与风扇转速
smartfan watch             # 终端实时刷新监控面板
smartfan mode              # 查看所有模式
smartfan mode silent       # 切换静音模式（热生效）
smartfan mode balanced     # 切换均衡模式
smartfan mode performance        # 切换强冷模式
smartfan mode manual --rpm 3500  # 切换手动定速模式（固定 3500 RPM）
smartfan mode full_blast         # 切换全速模式（所有风扇 100% 满转）
smartfan mode auto               # 交回苹果原厂控制
smartfan test              # 预览各模式在不同温度下的目标转速
smartfan log               # 查看守护进程日志
```

## 系统架构

```mermaid
flowchart LR
    App["SmartFan.app (Swift / AppKit)"] -->|原子写入模式与曲线| Cfg["config.json"]
    CLI["smartfan 命令行"] -->|原子写入模式| Cfg
    Cfg -->|每 2 秒热加载| Daemon["smartfan_daemon.py (launchd root)"]
    Daemon -->|输出全量遥测与传感器| State["/var/run/smartfan_state.json"]
    State -->|零 fork 读取| App
    State --> CLI
    Daemon <-->|常驻 ctypes IOKit，0 次 fork| HW["AppleSMC 硬件"]
    Daemon -.->|异常回退| SMC["smc-tool (C / IOKit)"]
```

## 自定义曲线与进阶调优

直接编辑 `config.json` 中的 `profiles.*.curve`（格式 `[温度°C, 转速百分比%]`），保存后守护进程会在下次轮询时自动加载（默认 2 秒）。完整的参数对照表、多传感器融合公式和排错指南请查阅 [详细使用手册](docs/USER_GUIDE.zh-CN.md)。

## 常见问题（FAQ）

- **首次打开提示「无法验证开发者」？**
  本项目为开源自签名应用，右键 `SmartFan.app` → 选择「打开」即可，或在终端运行 `xattr -cr /Applications/SmartFan.app`。
- **状态栏图标太多被挤掉看不到？**
  在「状态栏显示」里使用 **双行紧凑**（`46° / 2.2k`），并按住 `⌘ Command` 键将图标往右上角时钟附近拖动。
- **想恢复苹果原厂风扇策略？**
  随时切到 **原厂自动（Auto）** 模式，或在控制面板点击 **「卸载服务」** / 执行 `sudo /usr/local/share/smartfan/uninstall.sh`。

## 运行单元测试

```bash
/usr/bin/python3 -m unittest discover -s tests -v
```

## 卸载

在 App 控制面板点击 **「卸载服务」**，或终端运行：
```bash
sudo ./uninstall.sh
```
卸载脚本会自动停止后台守护进程，并将风扇控制权安全交回 macOS 系统 SMC。

## 版本发布与更新日志

详见 [CHANGELOG.md](CHANGELOG.md) 与 [GitHub Releases](https://github.com/0x01111/SmartFan/releases)。

## License

[MIT](LICENSE)
