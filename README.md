# SmartFan

轻量、开源、原生多传感器融合的 **Intel Mac 智能风扇温控套件**，包含：
- **原生 AppleSMC 控制工具**（C + IOKit，零第三方依赖）
- **智能温控后台守护进程**（Python 3 标准库 + `launchd`）
- **彩色原生菜单栏 App**（Swift + AppKit，实时监控 + 一键切换模式 + 6 种状态栏主题配色）
- **命令行工具 `smartfan`**（终端状态查看、实时刷新、曲线预览、免 `sudo` 热切换）

> **兼容性与免责声明**
> - 当前版本面向 **Intel 芯片 Mac（AppleSMC `fpe2` / `sp78` 键值）**，已在 `MacBookPro11,4`（macOS 12 Monterey）实测通过。
> - **暂不支持 Apple Silicon（M1 / M2 / M3 / M4）**。
> - 本工具涉及底层 SMC 风扇转速写入，尽管内置高温强制满转与退出自动恢复原厂控制机制，仍请自行评估使用风险。

---

## 核心特性

1. **多传感器融合**：同时监控 CPU 核心（均值 + 最高核）、CPU PECI、核显（`TCGC`）、PCH 主板芯片（`TPCD`）、电池（`TB0T`~`TB2T`）与掌托温度（`Ts0P`/`Ts1P`），自动识别主导热源。
2. **非对称 EMA 平滑 + 滞回防抖 + 速率限制**：升温响应快、降温过渡平滑，杜绝风扇频繁忽快忽慢。
3. **插电 / 电池自动感知**：拔电使用电池时，在 `balanced` / `silent` 模式下自动偏安静省电。
4. **4 种温控模式免 `sudo` 热切换（2 秒内生效）**：

| 模式 | 起转温度 | 满速温度 | 适用场景 |
| :--- | :---: | :---: | :--- |
| **均衡（`balanced`）** | 55°C | 88°C | 日常推荐，轻载静音、中高负载平滑散热 |
| **静音（`silent`）** | 62°C | 93°C | 夜间、开会或纯文档/网页浏览 |
| **性能强冷（`performance`）** | 48°C | 83°C | 编译、渲染、高负载任务，优先压温防降频 |
| **原厂自动（`auto`）** | 系统决定 | 系统决定 | 完全交回 macOS SMC 自动控制 |

5. **多重安全兜底**：单核 ≥ 92°C 或 PECI ≥ 94°C 立即绕过限速满转；守护进程异常退出或关机时强制恢复苹果系统 SMC 接管。
6. **原生彩色菜单栏 App**：
   - 状态栏支持 6 种配色（温感自动变色 / 赛博青蓝 / 翡翠绿 / 活力橙 / 霓虹紫 / 极简原色）
   - 控制面板内置双风扇渐变进度条与 6 块温感彩色传感器卡片
   - 内置一键安装/卸载后台服务按钮（调用 macOS 原生管理员授权窗口）

---

## 快速开始

### 环境要求
- Intel Mac + macOS 12+
- Xcode Command Line Tools（提供 `clang` 和 `swiftc`，如未安装可运行 `xcode-select --install`）

### 1. 编译原生工具与菜单栏 App
```bash
git clone https://github.com/0x01111/SmartFan.git
cd SmartFan
./build_app.sh
```

### 2. 启动菜单栏 App 并安装后台服务
```bash
# 可选：复制到应用程序目录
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
smartfan mode performance  # 切换强冷模式
smartfan mode auto         # 交回苹果原厂控制
smartfan test              # 预览各模式在不同温度下的目标转速
smartfan log               # 查看守护进程日志
```

## 自定义温控曲线

直接编辑根目录下的 `config.json` 中的 `profiles.*.curve`（格式为 `[温度°C, 风扇百分比%]`），保存后守护进程会在 2 秒内自动热加载，无需重启。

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

## License

[MIT](LICENSE)
