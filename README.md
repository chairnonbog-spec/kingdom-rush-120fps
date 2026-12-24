# Kingdom Rush 120 FPS Patch

为《Kingdom Rush》《Kingdom Rush Frontiers》《Kingdom Rush Origins》三代 PC（Steam）版解锁 120 帧上限的补丁：在启动器设置的“每秒帧数”中新增 **120** 选项，选择后进入游戏即以 120 FPS 运行。

![GUI 界面](docs/gui_patched.png)

## 功能特性

- 支持一、二、三代（游戏版本 6.4.46，`kr1` / `kr2` / `kr3-desktop`，核心脚本哈希一致）。
- 提供中文图形界面：选择游戏代数与路径后自动检测补丁状态，并按状态启用“打补丁”或“还原原版”按钮。
- 自动扫描 Steam 库并填入三代游戏的默认安装路径，也支持手动浏览选择任意 exe。
- 首次打补丁自动备份原版 exe 为 `<exe>.120fps.bak`，可随时一键还原。
- 同时保留纯命令行脚本，方便批量或脚本化使用。

## 原理

三代游戏均使用 **LÖVE 0.10.2 + LuaJIT 2.0.4**，脚本字节码打包在 exe 末尾的 `.love` zip 归档中。原本的 `fps` 设置只决定 `DRAW_FPS` / `TICK_LENGTH`，直接加一个选项无法达到 120 帧，原因与修复如下：

1. **启动器设置不即时生效**：原版在设置对话框确认后没有重新执行 `MU.apply_params`，新帧率必须重启游戏才生效。补丁在对话框回调中重新应用参数。
2. **限帧器精度不足**：原版 `director:limit_fps` 用 1ms 粒度 `sleep`，加上主循环额外 1ms `sleep`，设 120 时实测只有约 106 FPS 且抖动明显。补丁改为“粗睡眠 + 末尾自旋”的高精度限帧（实测帧间隔 8.30–8.38ms）。
3. **低帧率慢动作**：仿真 `simulation.update` 每帧最多推进 1 个 tick，实际帧率低于 tick 频率时游戏整体减速。补丁加入有上限（4 tick）的追帧逻辑，保证低帧率下游戏时间仍为 1.0x。
4. **动画模块缓存旧 tick 长度**：`animation_db` 在加载时缓存 `TICK_LENGTH`，补丁改为动态读取当前值。
5. **启动器 UI**：帧率下拉列表新增 120（120 / 60 / 30 三项可见），并相应调整设置窗口高度；同时按原始字节码恢复了被反编译工具丢失的分辨率列表过滤逻辑。

## 文件说明

- `kr120fps_gui.py`：图形界面（tkinter）：选择一/二/三代、选择游戏路径、自动检测补丁状态并切换“打补丁/还原原版”按钮
- `kr120fps_patch.py`：安装 / 状态检查 / 恢复脚本（仅依赖 Python 标准库，同时作为 GUI 的后端）
- `patch_files/main.lua`：高精度限帧、设置即时生效、启动器窗口高度
- `patch_files/screen_settings.lua`：新增 120 帧选项、修复分辨率列表
- `patch_files/simulation.lua`：有上限的固定步长追帧
- `patch_files/animation_db.lua`：动态读取 `TICK_LENGTH`
- `docs/gui_patched.png`：GUI 界面截图

## 使用方法

### 一键 exe（图形界面，推荐）

前往 [Releases](../../releases) 下载最新版本的 `kr120fps_patch.exe`，双击运行：

1. 选择游戏版本（一代 Kingdom Rush / 二代 Frontiers / 三代 Origins），工具会自动填入 Steam 库中检测到的游戏 exe 路径，也可点击“浏览...”手动选择。
2. 路径确定后自动检测补丁状态，按钮可用性如下：

| 补丁状态 | 打补丁 | 还原原版 |
| --- | --- | --- |
| 未打补丁（原始版本） | 可用 | 不可用 |
| 已打补丁 | 不可用 | 可用 |
| 路径无效 / 无法识别 | 不可用 | 不可用 |

3. 点击“打补丁”应用补丁，或点击“还原原版”从备份恢复原始 exe；操作完成后状态自动刷新。
4. 打补丁后进入游戏，在启动器设置的“每秒帧数”中选择 **120**，点击“开始”即立即以 120 FPS 上限运行。

> 打补丁或还原前请先完全退出游戏，否则 exe 被占用会导致替换失败。

### 命令行（Python 脚本）

```powershell
# 应用到默认 Steam 库路径下的三代游戏
py kr120fps_patch.py

# 查看补丁状态
py kr120fps_patch.py --action status

# 指定自定义 exe 路径（可重复）
py kr120fps_patch.py --action apply --exe "D:\Games\Kingdom Rush\Kingdom Rush.exe"

# 从 .120fps.bak 备份恢复原版
py kr120fps_patch.py --action restore
```

### 从源码运行 / 重新打包 GUI

```powershell
# 直接运行 GUI（可选传入 exe 路径）
py kr120fps_gui.py

# 打包为单文件无控制台 exe（输出到 dist/kr120fps_patch.exe）
py -m PyInstaller --noconfirm --clean --onefile --windowed --name kr120fps_patch --add-data "patch_files;patch_files" kr120fps_gui.py
```

## 验证结果

- 三代正式 exe 进关卡均稳定 120.0 FPS（平均帧间隔 8.334ms），仿真 120 tick/s。
- 60 / 30 帧模式回归正常；60 与 120 模式下敌人移动轨迹一致。
- 强制将帧率压到 ~83 FPS 时，游戏时间仍保持 1.00x。
- 启动器选择 120 → 开始：同一会话立即生效，并写入存档。
- GUI 及打包 exe 实测：未打补丁 / 已打补丁状态检测正确，打补丁与还原按钮按状态切换，点击“打补丁”“还原原版”均成功并即时刷新状态。

## 注意事项

- 补丁会修改游戏 exe（在原 exe 末尾重建 `.love` 归档），首次应用自动备份为 `<exe>.120fps.bak`。
- Steam 校验文件完整性或游戏更新会覆盖 exe，重新运行本工具或点击“打补丁”即可。
- 需要 120Hz 及以上刷新率的显示器才能看到完整 120 帧效果（关闭 VSYNC 时即使显示器刷新率不足也会按 120 FPS 运行）。
- 本项目仅包含补丁脚本与修改后的少量 Lua 逻辑脚本，不包含任何游戏资源或完整游戏文件，使用需自备正版游戏。
