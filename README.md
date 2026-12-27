# bg-eeex-ExpandedLegacy

BG2EE（2.7.3.0 / 2.6.6.0，需 EEex）的 **Expanded Legacy** mod 项目：复用原版「遗产模式（Legacy of Bhaal）」的加成链路，在难度选单里新增三个档位（班恩的遗产 / 米尔寇的遗产 / 耶格的遗产），档位数值可配置，并修掉豁免按无符号 byte 回溢的问题。

> 当前状态：**核心逻辑与扩展难度选单已实装**（v0.1.0；四档基础数值与新增三档图标已设定；待实机验证 UI、待补换档立即重算）。

## 四档基础数值

| 项 | 1 巴尔遗产（原版） | 2 班恩的遗产 | 3 米尔寇的遗产 | 4 耶格的遗产 |
|---|---|---|---|---|
| HP（EA>6 / EA≤6） | `3x+80` / `2x+20` | `2x+20` / `1.5x+10` | `3x+80` / `2x+20` | `4x+100` / `3x+40` |
| AC（天生与基础各减） | 11 | 0 | 11 | 12 |
| THAC0（ab） | 5 | 0 | 5 | 10 |
| 豁免 | 5 | 0 | 0 | 5 |
| 等级 | 12 | 0 | 0 | 12 |
| APR | +1 | 0 | +1 | +1.5（编号 7） |
| XP 值 | `2x+1000` | 不变 | 不变 | 不变 |
| 金币 | +75 | 0 | 0 | 0 |

数值可在 `gsExpandedLegacy/lua/M_GSECFG.lua` 调整；APR 写实际加成次数（可为 0.5 倍数），上限 5 次/轮。新增三档（班恩 / 米尔寇 / 耶格）固定不给额外 XP / 金币，配置里的 XP / 金币项会被忽略。

## 目录结构

```
<仓库根>/
├── README.md
├── LICENSE
├── docs/                       ← 调研、设计文档
└── gsExpandedLegacy/            ← 实际 mod 产物（WeiDU 安装目录）
    ├── gsExpandedLegacy.tp2
    ├── components/main.tpa
    ├── components/ui.tpa       ← UI.MENU 选单补丁（4 个遗产档位）
    ├── bam/GSELEGDF.BAM        ← 新增三档图标（3 帧 64×64，scripts/make_diff_icons.py 生成）
    ├── lua/M_GSELEG.lua        ← 主脚本（三处 EEex 钩子 + 档位套用/撤销）
    ├── lua/M_GSECFG.lua        ← 可编辑的档位数值表
    ├── lua/GSE_UIL.LUA         ← UI.MENU 调用的选单辅助与标签
    └── lang/{schinese,english}/setup.tra
```

## 文档

- `docs/vanilla-legacy-internals.md` — 原版遗产模式机制调研（反汇编地址、字段、公式、难度选单）
- `docs/design.md` — Expanded Legacy 设计方案、EEex 钩子方案、配置分层、风险与待拍板项
