# SmartFan 详细使用手册

[English](USER_GUIDE.md) | [简体中文](USER_GUIDE.zh-CN.md)

本手册涵盖 **SmartFan v2.2.0** 的安装升级、菜单栏与控制面板详解、智能温控算法原理、`config.json` 参数调优、命令行速查以及常见问题排查。

---

## 1. 安装与升级

### 方式一：下载 DMG 安装包（推荐，免编译）
1. 前往 [GitHub Releases](https://github.com/0x01111/SmartFan/releases) 下载 **`SmartFan-v2.2.0-macOS-Intel.dmg`**。
2. 双击打开 `.dmg`，将 **`SmartFan.app`** 拖入 **Applications（应用程序）**。
3. 打开 **`SmartFan.app`**。
   - **首次打开系统安全提示**：由于 SmartFan 为开源自签名应用（未使用付费 Apple Developer 账号公证），首次打开可能提示「无法验证开发者」。
   - **解决方法**：在「应用程序」里**右键点击 `SmartFan.app` → 打开 → 再次点「打开」**；或在终端执行：
     ```bash
     xattr -cr /Applications/SmartFan.app
     ```
4. 在弹出的控制面板中点击 **「安装 / 启动后台服务」**，输入一次管理员密码即可完成授权。
   - 安装脚本会把运行文件部署到 `/usr/local/share/smartfan`，创建 `/Library/LaunchDaemons/com.local.smartfan.plist`，软链 `/usr/local/bin/smartfan` 并启动后台守护进程。
   - 如果 Macs Fan Control 正在运行，脚本会自动退出它以避免争抢 SMC 控制权；建议顺手在 Macs Fan Control 偏好设置中关闭「开机自启」。

### 方式二：从源码编译
```bash
git clone https://github.com/0x01111/SmartFan.git
cd SmartFan
./build_app.sh          # 编译自包含 SmartFan.app 与 bin/smc-tool
./package_dmg.sh        # 可选：生成 dist/*.dmg 与 dist/*.zip 安装包
cp -R SmartFan.app /Applications/
open /Applications/SmartFan.app
```

### 从旧版本升级
1. 用新版本覆盖 `/Applications/SmartFan.app` 并打开。
2. 在控制面板点击 **「重装 / 重启后台服务」**，后台守护进程会自动更新到最新版，且会自动保留你原有的 `config.json` 自定义曲线。

---

## 2. 菜单栏与控制面板使用说明

### 顶部菜单栏功能
点击屏幕右上角的风速图标，可以快速操作：
- **状态总览**：显示守护进程是否运行、当前供电方式（插电 / 电池）、当前主导升温传感器、平滑有效温度与目标占空比。
- **温控模式（6 种）**：一键热切换 `均衡` / `静音` / `性能强冷` / `手动定速` / `全速运转` / `苹果原厂自动`（免 `sudo`，2 秒内生效）。
- **实时遥测**：直接查看左/右风扇 RPM、CPU 均值/最高、PECI、SSD、核显、PCH、电池与掌托温度。
- **状态栏配色（6 种主题）**：
  - `温感自动变色（默认）`：随温度自动切换 冰青蓝（`<55°C`）→ 翡翠绿（`55–70°C`）→ 琥珀橙（`70–82°C`）→ 烈焰红（`≥82°C`）。
  - 固定主题色：`赛博青蓝`、`翡翠绿`、`活力橙`、`霓虹紫`、`极简原色（跟随系统黑白）`。
- **状态栏显示样式（4 种）**：
  - `双行紧凑（上温度 / 下转速）` *（默认）*：上行温度 + 下行转速（如 `46° / 2.2k`），宽度仅 ~48px，非常适合图标拥挤的状态栏。
  - `仅温度（紧凑）`：如 `46°`。
  - `温度 + 转速（单行）`：如 `46° 2160`。
  - `仅转速`：如 `2160`。
- **状态栏传感器（7 种可选）**：自由选择顶部状态栏显示哪个传感器温度（`CPU 核心均值`、`CPU 最高核`、`CPU PECI`、`Intel 核显`、`内置 SSD 硬盘`、`电池温度`、`掌托温度`）。
- **温度单位（`°C / °F`）**：支持全局一键切换摄氏度与华氏度（同步作用于状态栏、下拉菜单、曲线图与 8 块传感器卡片）。
- **语言 / Language**：默认自动跟随 macOS 系统语言（`跟随系统`），也可随时手动切换 `English` / `简体中文`。
- **开机自启菜单栏**：一键勾选即写入用户级 `~/Library/LaunchAgents/com.local.smartfan.app.plist`（免 `sudo`）。
- **检查更新...**：自动对比 GitHub Releases 最新版本，发现新版可一键跳转下载。

> **小技巧**：按住 `⌘ Command` 键拖动状态栏图标，可以自由调整 SmartFan 在右上角的位置，macOS 会自动记住。

### 控制面板窗口
通过菜单栏 **「打开详细控制面板...」**（`⌘O`）或双击 `SmartFan.app` 打开：
- **实时温控曲线图与面板内微调**：直观绘制当前模式的「温度 → 转速百分比」曲线（`35°C–100°C`），并用发光圆点实时标出当前工作点；曲线下方可直接用 **「起转 / 满速」微调按钮** 与 **「恢复默认曲线」** 实时修改曲线，无需手改 JSON。
- **手动定速滑块与单/双风扇自适应**：在风扇卡片下方拖动滑块设定任意 RPM，松手后自动切至 `手动定速` 模式并平滑过渡；在单风扇 Intel Mac（13 寸 MBP / Air / Mac mini）上会自动隐藏第二风扇槽位。即使在手动模式下，`≥92°C` 高温强制满转保护依然有效。
- **8 块彩色传感器卡片**：实时监控 CPU（均/高）、CPU PECI、Intel 核显、SSD 固态硬盘、PCH 主板芯片、散热片、电池温度与掌托温度。
- **极低功耗（全链路零 fork）**：后台守护进程复用常驻原生 `ctypes` IOKit 连接（约 `0.1%` CPU、`~5 MB` 内存），前端 App 在服务运行时直接读取 `/var/run/smartfan_state.json`，全程无多余子进程创建。

---

## 3. 智能温控算法原理

1. **多传感器融合决策**：
   守护进程每 2 秒读取全量 SMC 传感器，计算等效控制温度 `T_eff = max(...)`：
   - **CPU**：`max(0.6 * cpu_avg + 0.4 * cpu_max, cpu_peci - 1.5)`
   - **Intel 核显（`TCGC`）**：直接参与比较
   - **PCH 主板芯片（`TPCD`）**：`pch - 5.0`
   - **内置 SSD（`TH0a`/`TH0b`/`TH0c`）**：超过 `55°C` 时按 `55 + (ssd - 55) * 2.5` 映射介入散热
   - **电池（`TB0T`–`TB2T`）**：超过 `34°C` 时按 `55 + (battery - 34) * 3.0` 映射保护电池寿命
   - **掌托（`Ts0P`/`Ts1P`）**：超过 `33°C` 时按 `55 + (palm - 33) * 3.5` 映射保持手感舒适
2. **非对称 EMA 平滑**：
   - 升温时使用较快系数 `ema_alpha_up = 0.45`，迅速响应编译/视频等突发高负载。
   - 降温时使用较缓系数 `ema_alpha_down = 0.18`，避免温度刚回落就急降转速导致反复拉锯。
3. **插电 / 电池自动区分**：
   - 拔电使用电池时，`balanced` 和 `silent` 模式自动减 `3°C`（`battery_temp_offset_c`）查曲线，更安静省电。
4. **滞回防抖与非对称速率限制**：
   - 忽略小于 `hysteresis_rpm`（`80 RPM`）的微小波动。
   - 每次调速上限为升温 `+450 RPM / 2s`、降温 `-250 RPM / 2s`，听感顺滑不突兀。
   - 轻中载时右风扇略低于左风扇 `-3%`（`right_fan_offset_pct`）减少共振噪声，满载时双风扇同步 100%。
5. **休眠 / 唤醒平滑保护**：
   - 自动检测系统休眠唤醒导致的时钟跳变，清空休眠前过期的温度缓存并从唤醒后当前实际转速平滑接管，杜绝唤醒瞬间风扇狂转。
6. **多重硬件安全兜底**：
   - 任意模式下只要 CPU 单核 ≥ `92°C` 或 PECI ≥ `94°C`，立刻无视限速 100% 满转。
   - 核心和 PECI 均降至较低触发阈值以下至少 7°C（默认 85°C），连续 6 秒后退出保护。温升超过每秒 1°C 时，曲线查询温度最多增加 5°C。
   - CPU 关键读数全部缺失、控制异常或正常停止时，程序尝试恢复系统自动控制并回读确认。失败时显示 `AUTO UNCONFIRMED`。连续 3 次采样正常后重新接管，高温保护可立即介入。强制杀死进程可能跳过清理。
   - 风扇反馈缺失、控制标志或目标不符、实际转速低于上次目标的 70% 持续 10 秒时，菜单和 CLI 显示警告。

---

## 4. `config.json` 配置参数说明

生效配置文件位于 `/usr/local/share/smartfan/settings/config.json`（可在控制面板点击 **「编辑曲线配置」** 直接打开），保存后在下次轮询时加载（默认 2 秒）。

发布使用 `config.default.json`。升级时请重装后台服务，旧配置会迁移到独立目录，由首次安装或迁移时的用户管理。曲线至少两点，温度严格递增，占空比在 0–100% 之间且不下降。配置无效时保留上次有效配置，启动时无有效配置则使用系统自动模式并保留高温保护。

| 参数名 | 类型 | 默认值 | 说明 |
| :--- | :---: | :---: | :--- |
| `mode` | string | `"balanced"` | 当前模式：`balanced` / `silent` / `performance` / `manual` / `full_blast` / `auto` |
| `manual_rpm` | number | `3500` | `manual` 模式下的目标转速（RPM） |
| `manual_rpm_fans` | object | *（可选）* | `manual` 模式下单独指定每个风扇转速，如 `{"0": 3200, "1": 2800}` |
| `poll_interval_sec` | number | `2.0` | 轮询控制周期（秒，`0.5`–`10`） |
| `battery_temp_offset_c` | number | `3.0` | 电池供电时 `balanced`/`silent` 模式的静音温度偏移（°C） |
| `ema_alpha_up` | number | `0.45` | 升温平滑系数（`0.001`–`1.0`，越大响应越快） |
| `ema_alpha_down` | number | `0.18` | 降温平滑系数（`0.001`–`1.0`，越小过渡越平滑） |
| `hysteresis_rpm` | number | `80` | 转速防抖死区（小于该差值不频繁调整） |
| `max_ramp_up_rpm` | number | `450` | 单周期最大升速幅度（RPM） |
| `max_ramp_down_rpm` | number | `250` | 单周期最大降速幅度（RPM） |
| `right_fan_offset_pct` | number | `-3.0` | 右风扇（Fan 1）在轻中载时的占空比偏移（%） |
| `emergency_cpu_max_c` | number | `92.0` | CPU 最高核强制满转保护阈值（°C） |
| `emergency_peci_c` | number | `94.0` | CPU PECI 强制满转保护阈值（°C） |
| `profiles.<name>.curve` | array | — | 分段曲线控制点列表 `[温度°C, 转速百分比%]`，按温度升序排列 |

---

## 5. 命令行速查（安装后免 `sudo`）

```bash
smartfan status                  # 查看守护进程状态、全量传感器与风扇转速
smartfan watch                   # 终端实时刷新监控面板（Ctrl+C 退出）
smartfan watch -i 1              # 每 1 秒刷新一次
smartfan mode                    # 查看所有模式及当前激活项
smartfan mode balanced           # 切换均衡模式
smartfan mode silent             # 切换静音模式
smartfan mode performance        # 切换性能强冷模式
smartfan mode manual --rpm 3600  # 切换手动定速（固定 3600 RPM）
smartfan mode full_blast         # 立即 100% 全速运转
smartfan mode auto               # 交回苹果原厂 SMC 控制
smartfan test                    # 预览各模式在不同温度下的目标转速表
smartfan log -n 50               # 查看最近 50 行守护进程日志
```

底层硬件只读诊断（免 `sudo`）：
```bash
/usr/local/share/smartfan/bin/smc-tool status
/usr/local/share/smartfan/bin/smc-tool read TC0E
```

---

## 6. 常见问题排查与彻底卸载

### 顶部状态栏看不到 SmartFan 图标
如果顶部常驻图标较多（微信、Clash、Snipaste、AlDente 等），macOS 会把排在最左侧的新图标藏到当前应用菜单栏后面：
- 在菜单栏「状态栏显示」里选择 **双行紧凑** 或 **仅温度**；
- 按住 `⌘ Command` 把 SmartFan 图标往右拖到靠近控制中心/时钟的位置。

### 点击切换模式后风扇转速没变化
1. 检查后台守护进程是否在运行：
   ```bash
   smartfan status
   sudo launchctl list | grep smartfan
   ```
2. 查看日志确认是否收到热加载事件：`smartfan log`。
3. 确认 Macs Fan Control 或其他风扇工具没有同时运行争抢 SMC。
4. 在控制面板点击 **「重装 / 重启后台服务」**，确保后台服务升级到最新版并与 App 共享同一配置文件。

### 彻底卸载
在控制面板点击 **「卸载服务」**，或终端执行：
```bash
sudo /usr/local/share/smartfan/uninstall.sh
rm -rf /Applications/SmartFan.app
rm -f ~/Library/LaunchAgents/com.local.smartfan.app.plist
```
卸载脚本会停止并移除 LaunchDaemon、清理 `/usr/local/bin/smartfan`，并自动执行 `smc-tool auto` 把风扇控制权安全交回 macOS 原厂 SMC。
