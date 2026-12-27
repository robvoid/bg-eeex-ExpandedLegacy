# Expanded Legacy 设计 / 可行性论证

> 状态：**核心逻辑 + UI 选单补丁已实装**（v0.1.0：三处 EEex 钩子 + 套用/撤销/APR 逻辑；扩展难度选单 UI.MENU 补丁；四档基础数值与新增三档图标已设定；Lua 5.2/LuaJIT 单测与 WeiDU 沙箱通过；待实机验证 UI、待补换档立即重算）
> 日期：2026-12-28
> 前置阅读：`docs/vanilla-legacy-internals.md`

---

## 1. 目标

在 BG2EE 2.7.3.0 / 2.6.6.0 上做一个独立 mod（`gsExpandedLegacy`），复用原版「遗产模式（Legacy of Bhaal）」的加成链路，但：

1. 难度选单里有 4 个遗产档位：**巴尔遗产**（原版）与新增的 **班恩的遗产**、**米尔寇的遗产**、**耶格的遗产**；
2. 「这个存档用哪一档遗产」跟着存档走；
3. 每档的具体加成算法放在 `override` 下的 Lua 表里（四档基础值见 §2.3；普通玩家不用改，少数玩家可自行改）；
4. `Baldur.lua` 里放通用大规则（例如是否修复豁免溢出、将来的敌人特殊 buff 开关）；
5. 修掉原版遗产模式 **base 豁免减成负数按无符号 byte 回绕** 的问题：默认钳到 0；可用 `Baldur.lua` 开关关掉（保留原版溢出，供故意取巧的玩家用）；
6. 换档后立即重算场上已加载的精灵（若实现不复杂就做）；
7. 其余沿用原版：适用生物筛选、加成项（HP、AC、THAC0、豁免、等级、XP 值、金币）、`m_bNightmare` 标记随存档保存。

### 已定口径

| 项 | 决定 |
|---|---|
| 档位编号 | `1` 巴尔遗产（=原版，兼容旧存档 `m_bNightmare=1`）、`2` 班恩的遗产、`3` 米尔寇的遗产、`4` 耶格的遗产 |
| 每只生物已应用档位 | 存 `m_baseStats.m_bNightmare`（`m_baseStats+0x75`）：`0` = 未应用，`1..4` = 档位号（原版检查都只是 `==0/!=0`） |
| 存档级当前档位 | GAM 全局变量（`EEex_GameState_GetGlobalInt/SetGlobalInt`，键名如 `GSELEGACY_TIER`）；缺失且 LoB 开着时默认 `1` |
| 档位选择入口 | 选项菜单 `OPTIONS_GAMEPLAY` 难度滑条扩展为 9 档（0..4 原难度，5..8 = 4 个遗产档）+ 新角色 `CHARGEN_DIFFICULTY` 列表追加 3 行 |
| 引擎难度取值 | 始终停在 7（Legacy of Bhaal）；不往引擎难度枚举 1..7 里追加 8..10 |
| 每档数值 | `override` 下 Lua 表（M_ 自动加载）；四档基础值见 §2.3（2026-12-28 设定）；以后可改 |
| 通用规则 | `Baldur.lua`（`Infinity_GetINIValue/SetINIValue` 读写）；首项为豁免溢出修复开关（默认开） |
| 豁免溢出 | 默认写入时 `max(0, base - delta)` 钳到 0；不改 `CDerivedStats::Reload` |
| UI.MENU 兼容 | 补丁锚点同时兼容原版与 InfinityUI v1.4 修改后的 `UI.MENU` |
| 本地化 | 简体中文 + 英文（`L_zh_CN.LUA` / `L_en_US.LUA`） |
| 版本 | BG2EE 2.7.3.0 与 2.6.6.0 |
| 宿主 | 独立新 mod（本仓库 `gsExpandedLegacy/`） |
| 文案 | 待定（先留 key） |

---

## 2. 总体方案

### 2.1 档位状态与存储

- **每只生物**：`m_baseStats+0x75` 存档位 `1..4`。加成/撤销时按此号找对应配置的逆运算。
- **每个存档**：GAM 全局整数（`EEex_GameState_*GlobalInt`）记当前选中的遗产档位；GAM 变量随存档，大小写不敏感（引擎落盘会转大写）。键名待定，暂用 `GSELEGACY_TIER`。
  - 没有该变量（例如老存档）：引擎 nightmare 开关开着 → 按 `1`（巴尔遗产）处理并写回；否则不启用。
  - 新角色创建（`CHARGEN_DIFFICULTY`）阶段还没有游戏会话：先把选择暂存在 Lua 变量里，进入游戏后第一次需要/能写 GAM 时落到全局变量。
  - 非遗产难度：引擎 nightmare 关掉；全局变量可保留（不生效），下次选遗产档时再写。
- 当前档位的持久化不写 `Baldur.lua`（那是跨存档的通用规则所在）。

### 2.2 属性加成的接管（EEex 钩子）

| 钩点 | 2.7.3.0 地址 | 2.6.6.0 地址 | 处理 |
|---|---|---|---|
| `CGameSprite::Unmarshal` 噩梦块入口 | `0x14037ad4a` | `0x14037a70a` | 钩子 → `EEex_GenLuaCall` 传 `rbx`(sprite) → Lua 做「按 `m_bNightmare` 撤销旧档 / 套新档 / 跳过」→ 跳回出口（2.7.3.0 `0x14037b030` / 2.6.6.0 `0x14037a9f0`） |
| `CGameSprite::NightmareDowngrade` 入口 | `0x140363170` | `0x140362b30` | 替换为按 `m_bNightmare` 的档位做逆运算（`CInfGame::AddCharacterToParty` 调用） |
| `CDerivedStats::Reload` 的 APR+1 段 | `0x1401539c1`（出口 `0x1401539e0`） | `0x1401537b1`（出口 `0x1401537d0`） | 按档位配置的 APR 加成算派生 `m_nNumberOfAttacks`（默认 +1，保留原版 base APR 允许区间 {1..4,6..9}） |

- 钩子前一律 `EEex_DisableCodeProtection()`，装完 `EEex_EnableCodeProtection()`。
- 版本区分：先试 EEex 标签（如 `Hook-CGameSprite::Unmarshal()-CDerivedStats::Reload()-1`）/ 读内存校验字节签名；2.6.6.0 的噩梦块位置待有 exe 时核对，或用 2.7.3.0 的字节模式在 `Unmarshal` 函数体内扫描（两边代码若一致即可命中）。
- 立即重算（换档后）：需要遍历当前区域/已加载精灵重跑一遍变换（`EEex_Area_*` / 内存列表），实现复杂度待估；若可行就加。

**实装备注（v0.1.0）**：
- 钩子回调：`gselegacy_OnUnmarshal(sprite, creBuf)`、`gselegacy_OnDowngrade(sprite)`、`gselegacy_OnReloadApr(baseStats, derivedStats)`；参数用整数指针（不用 tolua usertype），内存读写走 `EEex_ReadU8/16/32/U64`、`EEex_WriteU8/16/32`。
- 适用性在 Lua 里按原版条件重写（nightmare 开关读 `CInfGame+0x7ec8`；EA 读 `creBuf+0x270`；flags bit22；HP>0）。
- `Unmarshal` 入口钩覆盖 0x14 字节（三条完整指令），钩内显式 `jmp #L(...)` 到出口；`NightmareDowngrade` 入口钩覆盖 5 字节、`manual_return` + `ret` 整函数替换；APR 段钩覆盖 6 字节（cmp+je）。
- 单测：`scripts/test_core.lua`（纯 Lua 模拟 EEex 内存，Lua 5.2.4 与 LuaJIT 都通过）。

### 2.3 各档数值模型（Lua 侧）

沿用原版字段与项，数值按当前档位配置取。四档基础值（2026-12-28 设定）：

| 项 | 1 巴尔遗产（原版） | 2 班恩的遗产 | 3 米尔寇的遗产 | 4 耶格的遗产 |
|---|---|---|---|---|
| 当前 HP / 最大 HP（`EA>6`） | `3x+80` | `2x+20` | `3x+80` | `4x+100` |
| 当前 HP / 最大 HP（`EA≤6`） | `2x+20` | `1.5x+10` | `2x+20` | `3x+40` |
| 天生 AC / 基础 AC | `-11` | `0` | `-11` | `-12` |
| 基础 THAC0（ab） | `-5` | `0` | `-5` | `-10` |
| 五个 base 豁免 | `-5`（默认钳 0，见 §2.4） | `0` | `0` | `-5` |
| 职业等级 1~3 | 非 0 则 `+12` | `0` | `0` | `+12` |
| **每轮攻击次数（APR）** | `+1` | `0` | `+1` | `+1.5`（编辑器编号 7） |
| XP 值（bonus XP 开时） | `2x+1000` | 不变 | 不变 | 不变 |
| 金币（bonus Gold 开时） | `+75` | `0` | `0` | `0` |

- 米尔寇 = 原版去掉 5 豁免与 12 等级，其它沿用原版（XP / 金币除外）；班恩只强化 HP，其它无加成；耶格未列出的 XP / 金币项无加成。
- **新增三档（班恩 / 米尔寇 / 耶格）固定不给额外 XP / 金币**：`M_GSELEG.lua` 只在原版档位（巴尔遗产）处理 XP / 金币，配置表里 `xp` / `gold` 填了也会被忽略。
- HP 倍率允许小数（Lua 浮点计算）；结果 **floor 向下取整**。
- HP cap：当前 HP 与最大 HP 都钳到上限（默认 `32767`，即 `int16` 上限；由 `Baldur.lua` 的 `ExpandedLegacyHpCap` 控制）。
- APR 在 CRE / 派生属性里是编码字节：`0..5` = `0..5` 次/轮，`6..10` = `0.5 / 1.5 / 2.5 / 3.5 / 4.5` 次/轮（编辑器编号 7 = `1.5`）。配置里的 `apr` 写**实际加成次数**（可为 0.5 倍数），由 `M_GSELEG.lua` 换算；仍只对 base APR ∈ {1..4, 6..9} 生效，结果上限 5 次/轮。

### 2.4 通用规则（Baldur.lua）

通过 `Infinity_GetINIValue(section, key, default)` 读取（与 gsConfigIA 的 `RgRadarThrottleFrames` 用法一致；写用 `Infinity_SetINIValue`）。暂定：

| 键 | 默认 | 含义 |
|---|---|---|
| `ExpandedLegacyFixSaves` | `1` | 1 = 豁免写入时钳到 0（修复）；0 = 保留原版 byte 回绕（允许取巧） |
| `ExpandedLegacyHpCap` | `32767` | 遗产加成后当前 HP / 最大 HP 的钳制上限（防 16 位溢出） |
| （预留） | — | 未来扩展，如敌人特殊 buff 开关 |

### 2.5 配置表「可调粒度」说明与暂定结构

「粒度」指玩家改配置时能改到多细：

1. **项级**：每个加成项（HP、AC、THAC0、豁免、等级、XP、金币）能不能单独设 —— 暂定**每项独立可设**（原版 HP 就有 `EA>6` / `EA≤6` 两组，保留）。
2. **公式形状**：
   - **A. 系数级（暂定，推荐）**：公式形状固定，玩家只改系数/常数（如 HP `mul`/`add`、AC `-11` 改成 `-8`）。简单、不容易写坏。
   - B. 函数级：每项允许写 Lua 函数（`function(value, ctx) return ... end`），能做任意规则（按等级/类型/随机等），但玩家要会写 Lua、写错会报错。可留作以后可选项。
3. **档位维度**：4 档共用同一套字段结构。

`override/M_GSECFG.lua`（M_ 自动加载，字典表）当前内容：

```lua
-- 0 = 该项无加成；xp 保持不变写 mul = 1, add = 0
gsExpandedLegacy_tiers = {
  [1] = { -- 巴尔遗产（原版数值）
    hp      = { small = { mul = 2, add = 20 }, big = { mul = 3, add = 80 } }, -- small = EA<=6, big = EA>6
    ac      = 11,   -- 两个 AC 字段各减这个数
    thac0   = 5,
    saves   = 5,
    levels  = 12,
    apr     = 1,    -- 实际 APR 加成（可为 0.5 倍数）
    xp      = { mul = 2, add = 1000 },
    gold    = 75,
  },
  [2] = { -- 班恩的遗产：只强化 HP
    hp = { small = { mul = 1.5, add = 10 }, big = { mul = 2, add = 20 } },
    ac = 0, thac0 = 0, saves = 0, levels = 0, apr = 0,
    xp = { mul = 1, add = 0 }, gold = 0,
  },
  [3] = { -- 米尔寇的遗产：原版去掉 5 豁免与 12 等级
    hp = { small = { mul = 2, add = 20 }, big = { mul = 3, add = 80 } },
    ac = 11, thac0 = 5, saves = 0, levels = 0, apr = 1,
    xp = { mul = 1, add = 0 }, gold = 0,
  },
  [4] = { -- 耶格的遗产：APR +1.5（编辑器编号 7）
    hp = { small = { mul = 3, add = 40 }, big = { mul = 4, add = 100 } },
    ac = 12, thac0 = 10, saves = 5, levels = 12, apr = 1.5,
    xp = { mul = 1, add = 0 }, gold = 0,
  },
}
```

（`M_GSECFG.lua` 文件名 8 字符 resref 上限内；字段名沿用原版项目。）

### 2.6 扩展难度选单

- **选项菜单 `OPTIONS_GAMEPLAY`**（`UI.MENU`）：
  - `slider.settings` `5` → `8`（9 档）；
  - `getDifficulty(d)`：`d=5..8` → 4 个遗产档标签；
  - `onOpen`：`Infinity_GetOption(12)` 取引擎滑条位 0..5；若为 5（遗产）则按 mod 档位显示 `4 + tier`；
  - 完成：`difficultySLDR >= 5` → `Infinity_ChangeOption(12, 6, panelID)` + 写 mod 档位 `tier = difficultySLDR - 4`；`<= 4` → 原样 `difficultySLDR + 1`（引擎设成普通难度）。
- **新角色 `CHARGEN_DIFFICULTY`**：
  - `difficulties` 追加 3 行（第 8/9/10 行 = 班恩/米尔寇/耶格）；图标改用专用 64×64 图标 BAM `GSELEGDF`（帧 0/1/2），前 7 行仍用原版 `GUIDIFFS`（由 `bam lua "gselegacy_DiffBam(rowNumber)"` 切换；图标风格参考原版巴尔遗产图标，题材取自三神 D&D 圣徽：班恩=黑手+赤芒、米尔寇=白颅嵌黑三角、耶格=骷髅咬卷轴）；
  - 确认：`currentDifficulty >= 8` → 设 pending 档位 = `currentDifficulty - 6`，再 `AcceptCharacter(7)`；`<= 7` → 原样（7 时为巴尔遗产档位 1）。
- **文本**：`L_en_US.LUA` / `L_zh_CN.LUA` 的 `uiStrings` 追加 key（标签+描述）。
- **UI↔EEex 桥**：InfinityUI 的 `UI.MENU` 里已直接用 `EEex_*` API，实现时验证 M_ 脚本定义的全局函数能否直接被 `UI.MENU` 调用（同一 Lua 状态）。

**实装备注（v0.1.0 UI）**：
- `components/ui.tpa` 负责安装 `override/GSE_UIL.LUA` 并打 `UI.MENU` 补丁；`GSE_UIL.LUA` 通过 `UI.MENU` 里 getDifficulty 块末尾的 `Infinity_DoFile("GSE_UIL")` 载入（resref 7 字符）。
- `GSE_UIL.LUA` 覆盖 `getDifficulty` 并提供 `gselegacy_DifficultyOpen` / `gselegacy_DifficultyDone` / `gselegacy_DiffBam` / `gselegacy_DiffIcon` / `gselegacy_ChargenDifficulty`；标签与描述（中英双语）在文件内按 `uiTranslationFile`（缺失时探测字符串是否含非 ASCII）选择，写入全局 `uiStrings`，**不改 `L_*.LUA`**。
- `UI.MENU` 改动仅 8 处：插入 `Infinity_DoFile("GSE_UIL")`；onOpen 映射；难度滑条 `settings 5 -> 8`；Done 调 `gselegacy_DifficultyDone`；锁定态固定标签 `lua "getDifficulty(5)"` → `lua "gselegacy_LockedDifficulty()"`；`difficulties` 追加 3 行（`GSE_DIFF_LABEL_*` / `GSE_DIFF_DESC_*`）；图标 BAM 改 `bam lua "gselegacy_DiffBam(rowNumber)"`、帧改 `gselegacy_DiffIcon(rowNumber)`；`AcceptCharacter(currentDifficulty)` 包一层 `gselegacy_ChargenDifficulty`（同时兼容 `dwSystemCall('createCharScreen:AcceptCharacter', nil, currentDifficulty)` 写法）。
- 图标：`gsExpandedLegacy/bam/GSELEGDF.BAM`（3 帧 64×64，由 `scripts/make_diff_icons.py` 生成；安装时拷进 `override/`）。
- **尊重原版锁定**：原版在遗产难度下把选项 59 置非 0，`OPTIONS_GAMEPLAY` 隐藏难度滑条并只显示一条固定标签（原版写死 `getDifficulty(5)` → 巴尔遗产）。mod 不解除锁定，只把这条固定标签改为 `gselegacy_LockedDifficulty()`，按 GAM 档位（未写入时回退 `pendingTier`）显示 6..8 对应分支标签。
- 补丁写法按 LF/CRLF 通用（用 `[%WNL%%MNL%%LNL%]` 捕获换行并在替换中复用），WeiDU 24900 沙箱在 4 份 UI.MENU（当前 InfinityUI、原版 2.7、原版 2.6、BGEET t() 版）上均无警告，逐行 diff 仅上述 7 处。
- 主菜单（未进游戏）点 Done 只写引擎选项、不写档位；新角色选择由 `SetPendingTier` 记录，首次进游戏 Unmarshal 时落到 GAM 全局变量。
- 单测：`scripts/test_ui.lua`（Lua 5.2.4 与 LuaJIT 均通过）。

---

## 3. 风险与待验证项

1. 滑条 9 档的图形（旋钮 BAM 帧数）需实机确认。
2. `Infinity_GetOption(12)` 返回值 0..5 的推断需实机确认。
3. `UI.MENU` 补丁锚点要同时兼容原版与 InfinityUI v1.4。
4. 豁免钳 0 后的回滚口径（钳回 / 另存原值）。
5. 换档立即重算的枚举精灵手段。
6. 2.6.6.0 的 `Unmarshal` 噩梦块地址（本机只有 2.7.3.0 exe）。
7. 卸载 mod 后存档里生物仍带 mod 改动（`m_bNightmare=1..4`）的残留行为。
8. `L_*.LUA` 多 mod 覆盖：按表项追加，不整文件覆盖。

---

## 4. 待拍板

- [ ] 配置表字段名/结构（§2.5；粒度定 A 系数级？）
- [ ] 通用规则的 `Baldur.lua` 节名/键名前缀
- [ ] 换档立即重算是否纳入首版
- [ ] 三档的描述文案（简中/英文）
- [ ] 2.6.6.0 噩梦块地址来源（提供 exe / 运行时签名扫描）
