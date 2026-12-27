-- gsExpandedLegacy —— 档位数值配置表（可编辑）
--
-- 这个文件由引擎按 M_*.lua 自动加载（只放纯 Lua）。玩家可以按需修改各档数值。
--
-- 档位编号：
--   1 = 巴尔遗产（原版）  2 = 班恩的遗产  3 = 米尔寇的遗产  4 = 耶格的遗产
--
-- 字段说明（0 表示该项无加成；xp 保持不变写 mul = 1, add = 0）：
--   hp.small / hp.big : HP 变换 x -> floor(mul * x + add)
--                       small = EA <= 6；big = EA > 6（原版这样分组）
--                       mul 可为小数（如 1.5）
--   ac                 : 天生 AC 与基础 AC 各减这个数（原版 11）
--   thac0              : 基础 THAC0 减这个数（原版 5）
--   saves              : 五个 base 豁免各减这个数（原版 5）
--   levels             : 三个职业等级（非 0 时）各加这个数（原版 12）
--   apr                : 派生每轮攻击次数（APR）加成，单位是「次/轮」，可为 0.5 的倍数
--                        内部按 CRE APR 编码换算（编号 7 = +1.5 次/轮）
--                        沿用原版 base APR ∈ {1..4,6..9} 才加的区间，结果上限 5 次/轮
--   xp                 : XP 值变换 x -> mul * x + add（仅档位 1 巴尔遗产生效；需要游戏内 bonus XP 开着）
--   gold               : 携带金币加这个数（仅档位 1 巴尔遗产生效；需要游戏内 bonus Gold 开着）
--                        新增三档（班恩 / 米尔寇 / 耶格）固定不给额外 XP / 金币，配置里填了也会被忽略

gsExpandedLegacy_tiers = {
	[1] = { -- 巴尔遗产（原版数值）
		hp = { small = { mul = 2, add = 20 }, big = { mul = 3, add = 80 } },
		ac = 11,
		thac0 = 5,
		saves = 5,
		levels = 12,
		apr = 1,
		xp = { mul = 2, add = 1000 },
		gold = 75,
	},
	[2] = { -- 班恩的遗产：只强化 HP，其它无加成
		hp = { small = { mul = 1.5, add = 10 }, big = { mul = 2, add = 20 } },
		ac = 0,
		thac0 = 0,
		saves = 0,
		levels = 0,
		apr = 0,
		xp = { mul = 1, add = 0 },
		gold = 0,
	},
	[3] = { -- 米尔寇的遗产：巴尔遗产去掉 5 豁免与 12 等级
		hp = { small = { mul = 2, add = 20 }, big = { mul = 3, add = 80 } },
		ac = 11,
		thac0 = 5,
		saves = 0,
		levels = 0,
		apr = 1,
		xp = { mul = 1, add = 0 },
		gold = 0,
	},
	[4] = { -- 耶格的遗产：最高 HP/属性，APR +1.5（编号 7）
		hp = { small = { mul = 3, add = 40 }, big = { mul = 4, add = 100 } },
		ac = 12,
		thac0 = 10,
		saves = 5,
		levels = 12,
		apr = 1.5,
		xp = { mul = 1, add = 0 },
		gold = 0,
	},
}
