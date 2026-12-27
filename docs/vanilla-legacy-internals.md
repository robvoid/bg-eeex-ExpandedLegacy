# 原版「遗产模式（Legacy of Bhaal）」机制调研

> 目标游戏：BG2EE 2.7.3.0（`Baldur.exe` 64 位，`FileVersion 2.7.3.0`）
> 方法：静态反汇编 + `eeex-v1.3.1/EEex/loader/v2.7.3.0/bg2ee/function_names.db` 符号 + `EEex.md` 结构表 + 游戏目录 `override/UI.MENU`、`L_*.LUA`
> 日期：2026-12-27
> 注：地址均为 2.7.3.0；2.6.6.0（EET 常用）偏移不同，如要支持需另配一套。

---

## 1. 遗产加成的唯一应用点：`CGameSprite::Unmarshal`

`CGameSprite::Unmarshal`（`0x14037a3e0`）把传入的 CRE 头（`CCreatureFileHeader`，616 字节）整块拷进精灵的 `m_baseStats`（`sprite + 0x560`），随后在 **`0x14037ad4a` ~ `0x14037b030`** 这一段里对 `m_baseStats` 做原位加减。加成落在 base（归档在 CRE 里、随存档 marshal），不是 `m_derivedStats`。

### 1.1 修改的字段与数值

| `m_baseStats` 偏移 | 字段 | 原版遗产模式操作 |
|---|---|---|
| `+0x0C` | `m_xpValue`（dword） | 非 0 且 `CGameOptions+0x200`（bonus XP）≠0：`x = 2x + 1000` |
| `+0x14` | `m_gold`（dword） | 非 0 且 `CGameOptions+0x1FC`（bonus Gold）≠0：`x += 75` |
| `+0x1C` / `+0x1E` | 当前 HP / 最大 HP（word） | `EA > 6`：`3x + 80`；`EA ≤ 6`：`2x + 20`（两个字段同式） |
| `+0x3E` / `+0x40` | 天生 AC / 基础 AC（word） | 各 `-11` |
| `+0x4A` | 基础 THAC0（byte） | `-5` |
| `+0x4C`~`+0x50` | 五个 base 豁免（byte） | 各 `-5`（溢出见 §2） |
| `+0x22C`~`+0x22E` | 三个职业等级（byte） | 非 0 则各 `+12` |
| `+0x75` | `m_bNightmare` | 写 `1`（表示已应用） |

`EA` 取自来源 CRE 的 `0x270`（判定）与精灵 `m_typeAI.m_EnemyAlly`（`sprite+0x38`，HP 公式分支用）。

### 1.2 适用条件（`0x14037ad4a`~`0x14037ad9f`）

1. `CInfGame` 内嵌 `CGameOptions` 的 `m_bNightmareMode`（`CInfGame + 0x7ec8`）非 0；
2. 生物满足（按代码分支等价写法）：
   `EA > 31` 或 `EA == 5`（CONTROLLED）或（`xpValue == 0` 且 `EA != 2`（PC））；
3. CRE 标志位 22（`0x400000`，*Don't apply nightmare mode modifiers*）未置位；
4. 当前 HP（`+0x1C`）> 0。

### 1.3 反向（撤销）路径

- **Unmarshal 内同一段**（`0x14037adc4` 起）：`m_bNightmare != 0` 但当前不再满足条件时用逆公式撤销（HP `(x-20)/2` 或 `(x-80)/3`；AC/THAC0 `+11/+5`；豁免 `+5`；等级 `-12`；金币 `-75`，bonus XP 条件满足时 `x/2-500`），并把 `m_bNightmare` 清 0。
- **`CGameSprite::NightmareDowngrade`**（`0x140363170`）：独立撤销函数，唯一调用点是 `CInfGame::AddCharacterToParty` 里 `0x14026d54e` 的 `call`（NPC 入队时剥离遗产加成）。调用前后引擎会加减 `sprite+0x4E40` 的 `m_nHPCONBonusTotalOld`（CON 加成的 HP 总量）来抵消整数除法误差。

### 1.4 APR +1（在 `CDerivedStats::Reload`，不在 Unmarshal）

原版说明里「more attacks per round」的实现另在一处：`CDerivedStats::Reload`（`0x1401537c0`），

```
14015382a: movzx ecx, byte ptr [rdx + 0x4b]   ; base APR → derived [rbx+0x12]
...
1401539c1: cmp byte ptr [rdx + 0x75], 0       ; m_baseStats.m_bNightmare != 0 ?
1401539c5: je  skip
1401539c7: lea eax, [rcx - 1]
1401539ca: cmp ax, 3                          ; base APR ∈ {1,2,3,4} ?
1401539ce: jbe  inc
1401539d0: lea eax, [rcx - 6]
1401539d3: cmp ax, 3                          ; base APR ∈ {6,7,8,9} ?
1401539d7: ja   skip
1401539d9: inc  cx
1401539dc: mov  word ptr [rbx + 0x12], cx     ; derived m_nNumberOfAttacks = base APR + 1
```

- 改的是派生属性 `m_nNumberOfAttacks`（`CDerivedStatsTemplate+0x12`），**不写回** `m_baseStats`；每次 Reload 重算。
- 只判 `m_bNightmare != 0`，不区分档位；原版允许区间是 base APR ∈ {1..4, 6..9}（0/5/≥10 不加）。
- 因此档位号存 `m_bNightmare = 1..4` 时原版 Reload 仍会给所有档位 +1；要按档位配 APR 需接管 Reload 这一段（Reload 调用点只有 4 处：Unmarshal ×2、QuickLoad、`sub_1403abb2f`）。

### 1.4.1 两个版本的地址对照（BG2EE 2.7.3.0 / 2.6.6.0）

| 位置 | 2.7.3.0 | 2.6.6.0 |
|---|---|---|
| `CGameSprite::Unmarshal` 起点 | `0x14037a3e0` | `0x140379da0` |
| Unmarshal 噩梦块入口 | `0x14037ad4a` | `0x14037a70a` |
| Unmarshal 噩梦块出口 | `0x14037b030` | `0x14037a9f0` |
| `CGameSprite::NightmareDowngrade` | `0x140363170` | `0x140362b30` |
| `CDerivedStats::Reload` 起点 | `0x1401537c0` | `0x1401535b0` |
| Reload APR 段（`cmp [rdx+0x75],0`） | `0x1401539c1`（出口 `0x1401539e0`） | `0x1401537b1`（出口 `0x1401537d0`） |
| `CGameOptions::SetDifficulty` | `0x1401eda60` | `0x1401ed830` |
| `CGameOptions::GetDifficulty` | `0x1401ed040` | `0x1401ece30` |
| `CGameOptions::SetNightmareMode` | `0x1401ee5d0` | `0x1401ee3a0` |
| `CGameOptions::SetOption` | `0x1401ee850` | `0x1401ee620` |
| `CInfGame::AddCharacterToParty` | `0x14026d2d0` 起（调用点在 `0x14026d54e`） | `0x14026d070` 起 |

2.6.6.0 环境：`C:\robovoid\bgt\IA_GrilledFish\bak\chaofan`。

### 1.5 关键选项字段（`CGameOptions` 嵌在 `CInfGame + 0x7cd0`）

| `CGameOptions` 偏移 | `CInfGame` 偏移 | 含义 |
|---|---|---|
| `+0x78` | `+0x7d48` | 难度伤害倍率（Story/Easy `-50`，Normal `-25`，Core `0`，Hard `50`，Insane/LoB `100`） |
| `+0x1F4` | `+0x7ec4` | Story Mode 开关 |
| `+0x1F8` | `+0x7ec8` | `m_bNightmareMode`（遗产模式开关） |
| `+0x1FC` | `+0x7ecc` | bonus Gold 开关 |
| `+0x200` | `+0x7ed0` | bonus XP 开关 |
| `+0x260` | `+0x7f30` | `m_nDifficultyLevel`（1..5：Easy..Insane） |

参考：`CInfGame::InitDifficulty`（`0x1402799e0`）、`CGameOptions::SetOption`（`0x1401ee850`）、`CBaldurMessage::OnSettingsNightmareMode`（`0x140142c70`）会同步这几个字段。

---

## 2. 豁免溢出：`CDerivedStats::Reload` 的 `movzx`

`CDerivedStats::Reload`（`0x1401537c0`）把 `m_baseStats` 灌进派生属性时：

| 指令 | 字段 | 方式 |
|---|---|---|
| `0x140153822: movsx eax, byte ptr [rdx+0x4A]` | THAC0 base | **符号扩展**（-5 正常） |
| `0x140153832: movzx eax, byte ptr [rdx+0x4C]` | 豁免·死亡 | **零扩展**（251 = 251） |
| `0x14015383a/842/84a/852` | 其余四个豁免（`0x4D`~`0x50`） | 同上 `movzx` |

`CGameSprite::UpdateLuaStats` 读 `base` 豁免同样是 `movzx`（`0x140382e1c`、`0x140382ed4`）。

→ 基础豁免 ≤ 4 的生物被原版 `-5` 后，字节回绕到 249~255，派生豁免直接坏掉。这也是「钳到 0」方案针对的点（不改引擎读法，只在写入时不写出 `<0` 的值）。

---

## 3. 难度选单

### 3.1 引擎层：`CGameOptions::SetDifficulty`（`0x1401eda60`）

只接受 `1..7`（`cmp eax, 6; ja` 之外静默忽略）：

| 值 | 难度 | `[0x78]` 倍率 | `[0x260]` 等级 | 额外调用 |
|---|---|---|---|---|
| 1 | Story Mode | -50 | 1 | `SetStoryMode(true)` |
| 2 | Easy | -50 | 1 | `SetStoryMode(false)` |
| 3 | Normal | -25 | 2 | |
| 4 | Core Rules | 0 | 3 | |
| 5 | Hard | 50 | 4 | |
| 6 | Insane | 100 | 5 | `SetNightmareMode(false)` |
| 7 | Legacy of Bhaal | 100 | 5 | `SetNightmareMode(true)` |

- `CGameOptions::GetDifficulty`（`0x1401ed040`）：Story→1，Nightmare→`5`，否则返回 `[0x260]`（1..5）。也就是说对游戏逻辑而言「巴尔遗产 = Insane（5）+ nightmare 标志」。
- `CGameOptions::SetOption`（`0x1401ee850`）：选项 id 12（难度）收到的值 `v` 会 `v+1` 后传给 `SetDifficulty`（`0x1401eee08: lea edx,[rdi+1]`）。Story Mode 走单独选项（65）/`SetStoryMode`（`0x1401ef540`）。
- `SetNightmareMode`（`0x1401ee5d0`）会把 `[0x1F8]=1`、`[0x260]=5`、`[0x7f30]` 记下原难度等，并触发一个消息对象（`0x140204ec0`）。

### 3.2 UI 层（`override/UI.MENU`，当前主目录这份被 InfinityUI v1.4 修改过）

- **选项菜单 `OPTIONS_GAMEPLAY`**：
  - `slider { position "difficultySLDR"; settings 5; bam 'RGDSLDRS'; sliderBackground 'RGDSLDRB'; ... }` → 6 个位置（0..5）。
  - `getDifficulty(d)`：0 Easy、1 Normal、2 Core、3 Hard、4 Insane、5 `string.upper(MULTIPLAYER_DIFFICULTY_LABEL).." "..DIFFICULTY_LABEL_LEGACYOFBHAAL`。
  - 打开：`difficultySLDR = Infinity_GetOption(12, panelID)`；
  - 完成：`Infinity_ChangeOption(12, difficultySLDR + 1, panelID)`（注释：cannot set story mode through slider）。
  - 即 UI 侧 `Infinity_GetOption(12)` 是滑条位 0..5，写回时 +1 变成选项值 1..6（→ 引擎难度 2..7）。（这一点由 UI 用法推出，实机还需确认一次。）
- **新角色难度选单 `CHARGEN_DIFFICULTY`**：
  - Lua 表 `difficulties` 7 行（Story…Legacy），图标 `GUIDIFFS`（帧 `rowNumber-1`，7 帧）；
  - `currentDifficulty = 3`，确认时 `createCharScreen:AcceptCharacter(currentDifficulty)`（内部 `0x1402b0e3a` 附近调 `SetDifficulty`）。
- **文本**：`override/L_*.LUA` 的 `uiStrings` 表（如 `DIFFICULTY_LABEL_LEGACYOFBHAAL = "LEGACY OF BHAAL"`、`DIFFICULTY_DESCRIPTION_LEGACYOFBHAAL*`），是纯 Lua 表，不是 TLK。

---

## 4. 与选单相关的原版行为备注

- 原版 LoB 说明写「一旦选择不能更改」，但选项菜单的难度滑条本身没有锁 LoB（只受 Story Mode 开关 `toggleTitles[1][4] == 0` 限制）。
- 难度/遗产开关只影响**之后**的 `Unmarshal`（新生成或重新加载的生物）；已加载的场上生物不会即时重算。
- `CGameOptions` 字段的改动会经 `CInfGame::SaveOptions` / `LoadOptions` 写进/读自玩家配置（`Baldur.lua`）。
