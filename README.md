# MiPods

MiPods 是 macOS 菜单栏工具，可以显示耳机电量、充电状态和连接弹窗。支持的机型还可以从面板切换使用模式。

[![License: AGPL-3.0](https://img.shields.io/badge/License-AGPL--3.0-blue.svg)](LICENSE)
[![Platform](https://img.shields.io/badge/platform-macOS%2014%2B-lightgrey.svg)]()

## 已验证机型

| 机型 | 左耳、右耳和充电盒电量 | 使用模式 |
|---|---|---|
| Redmi Buds 4 Pro（M2132E1） | 实机验证，支持充电指示 | 普通、降噪、通透，均已实机验证 |
| Xiaomi 耳夹式耳机（M2529E1） | 上游实机验证，支持充电指示 | 该机型采用开放式耳夹设计，提供通话降噪 |

Redmi Buds 4 Pro 的模式选择以耳机读回的状态为准。菜单栏电量支持后台刷新，无需打开面板。电量和充电状态会在现有弹窗内更新，连接弹窗的入场动画只在弹出时播放。

## 安装与使用

需要 **macOS 14 或更新版本**和 **Xcode**。从这个 fork 构建，即可获取 Redmi Buds 4 Pro 的支持。

```bash
git clone https://github.com/wangweihu/MiPods.git
cd MiPods/app/MiPods
make run
```

1. 首次启动时允许 MiPods 使用蓝牙。应用入口位于 macOS 菜单栏。
2. 在「系统设置 → 蓝牙」中配对并连接 Redmi Buds 4 Pro。
3. 点击菜单栏的耳机图标查看电量，待面板读出当前模式后，即可选择「普通」「降噪」或「通透」。关闭面板会释放模式控制连接。
4. 如果面板暂时读不到模式，确认耳机仍在蓝牙设置中显示「已连接」，再点击「刷新」。

上游的旧安装包早于这次 Redmi Buds 4 Pro 适配。[上游 v0.1.0](https://github.com/JackWPP/MiPods/releases/tag/v0.1.0)

### 构建与测试

```bash
make app    # 构建 MiPods.app
make test   # 运行协议和电量解析测试
```

`make run` 会先构建再打开应用。构建需要完整的 Xcode 工具链，可以用 `DEVELOPER_DIR` 指定 Xcode 安装位置。

## 界面截图

以下截图来自上游的 Xiaomi 耳夹式耳机版本。

| 菜单栏 | 面板 |
|---|---|
| ![菜单栏电量](docs/screenshot-menubar.png) | ![耳机电量面板](docs/screenshot-panel.png) |

![连接弹窗](docs/screenshot-hud.png)

## 电量与控制实现

### Redmi Buds 4 Pro（M2132E1）

- MiPods 将 BLE 广播与 Mac 上已配对的耳机匹配，从广播读取左右耳和充电盒电量。面板关闭时，每 30 秒主动查询一次电量，查询完成后释放控制连接。读数暂时不可用时，面板保留最近一次读数及其更新时间。
- 打开面板后，MiPods 通过已配对耳机的蓝牙控制通道读取和切换模式。切换完成后再读回一次，以确认耳机实际采用的模式。

### Xiaomi 耳夹式耳机（M2529E1）

上游的电量读取使用 BLE GATT 的 `AF00` 服务。

```
服务 0xAF00
  AF07  write            ← 发帧
  AF08  notify           ← 收帧
另外： 180A 设备信息 / 180F×2 标准电量 / FD2D / 01000100-...

帧： FE DC BA | type | opcode | len(2,BE) | [status] | seq | payload | EF
     type: 0xC4 手机请求 / 0x04 应答 / 0xC0 耳机请求 / 0xC7 耳机通知
```

关键 opcode：

| opcode | 含义 | 需要认证 |
|---|---|---|
| `0x02` | GET_DEVICE_INFO → 电量 TLV `0x07` = [左,右,盒] | ❌ 不需要 |
| `0x09` | GET_RUN_INFO → 降噪状态等 | ❌ 不需要 |
| `0x08` | SET_ANC `[0x02, 0x04, mode]` | ✅ 需要 |
| `0x0E` | 主动上报（本机型电量在 TLV `0x04`） | — |
| `0xF4` | 配置通知（`0x0C` = 佩戴状态） | — |
| `0x50/0x51` | SAFER+ 挑战应答 | — |

电量字节：`bit7` = 充电中，低 7 位 = 百分比，`0xFF` = 未知。

认证是**蓝牙风味 SAFER+**（128-bit key，8 轮），**没有固定密钥**——challenge 本身就是
密钥，所以完全可以自研。实现见 [`Protocol.swift`](app/MiPods/Sources/MiPodsCore/Protocol.swift)。

## Xiaomi 耳夹式耳机的本地录音研究

Xiaomi 耳夹式耳机（M2529E1）**自带录音与存储**（充电盒有独立蓝牙 SoC + 麦克风 + 录音按键，可离线录音）。
上游通过分析手机端官方 App「小米耳机」（`com.mi.earphone` 9.0.278），记录了以下录音协议字段。

| config code | 作用 |
|---|---|
| `68` | 录音状态（是否在录） |
| `69` | **录音文件列表**（recordId / 文件名 / 时长 / 大小 / 格式） |
| `70` | 录音容量（左 / 右 / 总时长） |
| `75` | 开始 / 停止录音 |
| `52` | **大文件分片下载**（dataSN + CRC32 + 断点续传） |

而且它跑的通道就是本项目已经在用的 `AF00 / AF07(写) / AF08(收)`。

### 已经攻克的两件事

1. **SAFER+ 认证算法完全正确** —— 纯 Swift 实现，与设备返回**多次逐字节 MATCH**
   （四组真机 challenge/response 已进单元测试）。
2. **关键时序坑**：`0x50` 认证挑战**必须作为连上后的第一帧**发送，否则耳机静默忽略。
   但把它放第一帧会有**副作用**：一旦发过 `0x50`，设备就转入不再应答任何主机命令的状态
   （实测 `0x02` 控制组也静默，3/3 会话复现）。
   所以本项目的取舍是：**电量优先**，`GET_DEVICE_INFO` 先发，认证做成显式 opt-in
   （`requestAuthentication()`），不在连接时自动触发。这条已加回归测试防止改回去。

### 还差什么

设备本身完全正常（纯 `0x02` 6/6 应答），但**只要发起 `0x50`，此后就不再应答任何
主机命令**（连 `0x02` 控制组也静默）。说明握手没走完 —— App 的完整状态机还有
「设备反过来挑战主机 → `AUTH_STAGE_OK`」等后续步骤，我们尚未补齐。

> **决定性验证 = 在 Android 手机上抓一次官方 App 导出录音的 btsnoop**
> （约 15 分钟，步骤见 [`research/record/findings.md`](research/record/findings.md) §12）。
> 这是 macOS 侧无法自行突破的硬边界。

失败过的判断（已撤回）：~~「官方协议里没有文件传输」~~（在私有 config 层有）、
~~「认证需要闭源 native 库」~~（纯 Swift 已 MATCH）、
~~「充电盒不暴露 GATT 所以够不着」~~（走耳机自己通道即可）。

## 目录

```
app/MiPods/
  Sources/MiPodsCore/         协议层（与 UI 无关，可复用）
    Protocol.swift            帧编解码 + SAFER+
    Models.swift              电量/降噪/设备信息数据模型
    BLETransport.swift        CoreBluetooth 扫描与 GATT 传输
    RedmiBuds4ProAdvertisement.swift  Redmi 电量广播解析
    RedmiBuds4ProModeControl.swift    Redmi 使用模式控制
    MiPodsController.swift    状态机 + 对外 ObservableObject
  Tests/MiPodsCoreTests/      协议回归测试（真机抓包字节 + SAFER 向量）
  Sources/MiPodsMenuBar/      UI 层
    MiPodsApp.swift           NSStatusItem 入口
    HUDController.swift       AirPods 式弹窗
    PanelView.swift           主面板
    BatteryRing.swift         三色电量环
    TouchBarController.swift  Touch Bar
  Makefile                    构建 / 打包 / 测试
docs/                         截图
research/                     逆向与验证记录（含真机截图）
tools/bleprobe/               协议探针（开发期工具）
```

## 验证记录

- [`research/web/findings.md`](research/web/findings.md) — 官方协议文档 + 开源实现交叉验证
- [`research/rea/findings.md`](research/rea/findings.md) — 官方 App 逆向 + macOS 窗口/触控栏实测
- [`research/record/findings.md`](research/record/findings.md) — 本地录音通道挖掘

## 已知限制

- Redmi Buds 4 Pro 的实机验证覆盖电量、充电状态和普通、降噪、通透三档。其他型号请参照上面的兼容表。
- Touch Bar 控件依附于打开的面板，构建已验证。实际显示取决于 Mac 是否配有 Touch Bar。
- Xiaomi 耳夹式耳机的本地录音导出仍处于研究阶段，详见上面的本地录音研究和项目研究记录。

---

## 致谢与许可

本项目以 **AGPL-3.0** 发布，见 [LICENSE](LICENSE)。

协议理解得益于以下开源工作（仅作参考，未复制其代码）：

- [Gadgetbridge](https://codeberg.org/Freeyourgadget/Gadgetbridge)（GPL-3.0）— 小米/Redmi 耳机协议字段的早期参考
- [ChristianVeneko/redmi-buds-bar](https://github.com/ChristianVeneko/redmi-buds-bar)（AGPL-3.0）— macOS 端的帧编解码与 SAFER+ 起步参考
- [ncr/omarchy-headphones](https://github.com/ncr/omarchy-headphones/blob/main/PROTOCOL.md) — Redmi 耳机模式控制与协议握手的参考
- [MasimbaTakudzwa/galaxy-buds-menubar](https://github.com/MasimbaTakudzwa/galaxy-buds-menubar)（GPL-3.0）— AirPods 式 HUD 的 NSPanel 思路

`SAFER.response(to:)` 已按 SAFER+ 标准参数重写，并用真机 challenge/response 对验证。

> **商标声明**：Xiaomi、Redmi、小米 是其各自所有者的商标。本项目与小米公司无任何关联，
> 为非官方第三方工具。
