-- gsExpandedLegacy 逻辑单测（不依赖游戏：用纯 Lua 模拟 EEex 内存读写）
-- 用法：lua52 scripts\test_core.lua   （在仓库根运行；也兼容 LuaJIT）

local ROOT = "gsExpandedLegacy/lua/"

-- 极简内存模型（按字节）
local mem = {}
local function rd8(a) return mem[a] or 0 end
local function wr8(a, v) mem[a] = math.floor(v) % 256 end
local function rd16(a) return rd8(a) + rd8(a + 1) * 256 end
local function wr16(a, v)
	v = math.floor(v) % 65536
	wr8(a, v % 256); wr8(a + 1, math.floor(v / 256) % 256)
end
local function rd32(a)
	return rd8(a) + rd8(a + 1) * 256 + rd8(a + 2) * 65536 + rd8(a + 3) * 16777216
end
local function wr32(a, v)
	v = math.floor(v) % 4294967296
	for i = 0, 3 do
		wr8(a + i, math.floor(v / (256 ^ i)) % 256)
	end
end
local function rd64(a)
	return rd32(a) + rd32(a + 4) * 4294967296
end

EEex_Active = true
EEex_ReadU8 = rd8
EEex_ReadU16 = rd16
EEex_ReadU32 = rd32
EEex_ReadU64 = rd64
EEex_WriteU8 = wr8
EEex_WriteU16 = wr16
EEex_WriteU32 = wr32
EEex_Menu_AddAfterMainFileLoadedListener = function() end

local iniOverrides = {}
function Infinity_GetINIValue(sec, key, default)
	if iniOverrides[key] ~= nil then return iniOverrides[key] end
	return default
end

local globalVars = {}
function EEex_GameState_GetGlobalInt(k) return globalVars[k] or 0 end
function EEex_GameState_SetGlobalInt(k, v) globalVars[k] = v end

dofile(ROOT .. "M_GSECFG.lua")
dofile(ROOT .. "M_GSELEG.lua")

local gel = gsExpandedLegacy
assert(gel, "M_GSELEG.lua 未初始化")

-- 版本目标（2.7.3.0 地址）
gel.versionKey = "2.7"
gel.version = nil
-- 直接给 version 结构（避免读真实 exe 签名）
gel.version = {
	gameSlot = 0x140667548,
}

-- 搭建 fake CInfGame / options
local SLOT = 0x140667548
local OUTER = 0x500000
local CINF = 0x600000
rd64 = function(a) return 0 end -- 不用
mem[SLOT] = 0 -- 让 rd64 走下面覆盖
-- 自己实现 EEex_ReadU64 对 SLOT 的特殊处理
EEex_ReadU64 = function(a)
	if a == SLOT then return OUTER end
	if a == OUTER + 0x1090 then return CINF end
	return rd32(a) + rd32(a + 4) * 4294967296
end
wr32(CINF + 0x7EC8, 1) -- nightmare on
wr32(CINF + 0x7ED0, 1) -- bonus XP on
wr32(CINF + 0x7ECC, 1) -- bonus Gold on

local SPRITE = 0x100000
local BASE = SPRITE + 0x560
local CRE = 0x200000

-- 原始属性
wr8(SPRITE + 0x38, 255) -- EA > 6
wr8(CRE + 0x270, 255) -- EA > 6
wr32(BASE + 0x08, 0)
wr32(BASE + 0x0C, 100) -- xpValue
wr32(BASE + 0x14, 50) -- gold
wr16(BASE + 0x1C, 100) -- cur hp
wr16(BASE + 0x1E, 120) -- max hp
wr16(BASE + 0x3E, 10) -- AC natural
wr16(BASE + 0x40, 8) -- AC base
wr8(BASE + 0x4A, 18) -- THAC0
wr8(BASE + 0x4B, 1) -- base APR
local saves = { 12, 10, 9, 8, 11 }
for i = 0, 4 do wr8(BASE + 0x4C + i, saves[i + 1]) end
wr8(BASE + 0x22C, 3); wr8(BASE + 0x22D, 0); wr8(BASE + 0x22E, 2)
wr8(BASE + 0x75, 0)

local function expect(name, got, want)
	if got ~= want then
		error(string.format("FAIL %s: got %s want %s", name, tostring(got), tostring(want)), 2)
	end
end

-- 1) 第一次 Unmarshal：套用档位 1（巴尔遗产）
globalVars["GSELEGACY_TIER"] = 1
gselegacy_OnUnmarshal(SPRITE, CRE)
expect("hp", rd16(BASE + 0x1C), 3 * 100 + 80)
expect("maxhp", rd16(BASE + 0x1E), 3 * 120 + 80)
expect("acNat", rd16(BASE + 0x3E), (10 - 11) % 65536)
expect("acBase", rd16(BASE + 0x40), (8 - 11) % 65536)
expect("thac0", rd8(BASE + 0x4A), 18 - 5)
expect("save1", rd8(BASE + 0x4C), 7)
expect("save5", rd8(BASE + 0x50), 6)
expect("level1", rd8(BASE + 0x22C), 15)
expect("level2", rd8(BASE + 0x22D), 0)
expect("level3", rd8(BASE + 0x22E), 14)
expect("xp", rd32(BASE + 0x0C), 100 * 2 + 1000)
expect("gold", rd32(BASE + 0x14), 125)
expect("flag", rd8(BASE + 0x75), 1)

-- 2) APR 钩子：派生 APR = base + 1
local DERIVED = 0x300000
wr16(DERIVED + 0x12, 1)
gselegacy_OnReloadApr(BASE, DERIVED)
expect("apr", rd16(DERIVED + 0x12), 2)

-- 3) 同档位再跑一次：不变
gselegacy_OnUnmarshal(SPRITE, CRE)
expect("idempotent hp", rd16(BASE + 0x1C), 3 * 100 + 80)

-- 4) 切到档位 2（班恩）：只有 HP 加成，其它归零
globalVars["GSELEGACY_TIER"] = 2
gselegacy_OnUnmarshal(SPRITE, CRE)
expect("bane hp", rd16(BASE + 0x1C), 2 * 100 + 20)
expect("bane maxhp", rd16(BASE + 0x1E), 2 * 120 + 20)
expect("bane ac", rd16(BASE + 0x3E), 10)
expect("bane thac0", rd8(BASE + 0x4A), 18)
expect("bane save1", rd8(BASE + 0x4C), 12)
expect("bane level1", rd8(BASE + 0x22C), 3)
expect("bane xp", rd32(BASE + 0x0C), 100)
expect("bane gold", rd32(BASE + 0x14), 50)
expect("bane flag", rd8(BASE + 0x75), 2)
wr16(DERIVED + 0x12, 1)
gselegacy_OnReloadApr(BASE, DERIVED)
expect("bane apr", rd16(DERIVED + 0x12), 1)

-- 4b) 切到档位 3（米尔寇）：原版去掉豁免与等级；新三档固定不给额外 XP/金币
local cfg3 = gsExpandedLegacy_tiers[3]
local savedXp3, savedGold3 = cfg3.xp, cfg3.gold
cfg3.xp = { mul = 2, add = 1000 }
cfg3.gold = 75
globalVars["GSELEGACY_TIER"] = 3
gselegacy_OnUnmarshal(SPRITE, CRE)
expect("myrkul hp", rd16(BASE + 0x1C), 3 * 100 + 80)
expect("myrkul maxhp", rd16(BASE + 0x1E), 3 * 120 + 80)
expect("myrkul ac", rd16(BASE + 0x3E), (10 - 11) % 65536)
expect("myrkul thac0", rd8(BASE + 0x4A), 18 - 5)
expect("myrkul save1", rd8(BASE + 0x4C), 12)
expect("myrkul level1", rd8(BASE + 0x22C), 3)
expect("myrkul xp", rd32(BASE + 0x0C), 100)
expect("myrkul gold", rd32(BASE + 0x14), 50)
expect("myrkul flag", rd8(BASE + 0x75), 3)
cfg3.xp, cfg3.gold = savedXp3, savedGold3
wr16(DERIVED + 0x12, 1)
gselegacy_OnReloadApr(BASE, DERIVED)
expect("myrkul apr", rd16(DERIVED + 0x12), 2)

-- 4c) 切到档位 4（耶格）：最高加成，APR +1.5
globalVars["GSELEGACY_TIER"] = 4
gselegacy_OnUnmarshal(SPRITE, CRE)
expect("jergal hp", rd16(BASE + 0x1C), 4 * 100 + 100)
expect("jergal maxhp", rd16(BASE + 0x1E), 4 * 120 + 100)
expect("jergal ac", rd16(BASE + 0x3E), (10 - 12) % 65536)
expect("jergal thac0", rd8(BASE + 0x4A), 18 - 10)
expect("jergal save1", rd8(BASE + 0x4C), 12 - 5)
expect("jergal level1", rd8(BASE + 0x22C), 3 + 12)
expect("jergal xp", rd32(BASE + 0x0C), 100)
expect("jergal gold", rd32(BASE + 0x14), 50)
expect("jergal flag", rd8(BASE + 0x75), 4)
wr16(DERIVED + 0x12, 1)
gselegacy_OnReloadApr(BASE, DERIVED)
expect("jergal apr +1.5", rd16(DERIVED + 0x12), 8) -- 1 + 1.5 = 2.5 → 编码 8
local origApr = rd8(BASE + 0x4B)
wr8(BASE + 0x4B, 6) -- 0.5 APR
wr16(DERIVED + 0x12, 6)
gselegacy_OnReloadApr(BASE, DERIVED)
expect("jergal apr 0.5+1.5", rd16(DERIVED + 0x12), 2) -- 2.0 → 编码 2
wr8(BASE + 0x4B, 7) -- 1.5 APR
wr16(DERIVED + 0x12, 7)
gselegacy_OnReloadApr(BASE, DERIVED)
expect("jergal apr 1.5+1.5", rd16(DERIVED + 0x12), 3) -- 3.0 → 编码 3
wr8(BASE + 0x4B, 4) -- 4 APR
wr16(DERIVED + 0x12, 4)
gselegacy_OnReloadApr(BASE, DERIVED)
expect("jergal apr cap 5", rd16(DERIVED + 0x12), 5) -- 5.5 封顶 5 次/轮
wr8(BASE + 0x4B, origApr)

-- 5) 关掉 nightmare：全部还原
wr32(CINF + 0x7EC8, 0)
gselegacy_OnUnmarshal(SPRITE, CRE)
expect("revert hp", rd16(BASE + 0x1C), 100)
expect("revert maxhp", rd16(BASE + 0x1E), 120)
expect("revert acNat", rd16(BASE + 0x3E), 10)
expect("revert acBase", rd16(BASE + 0x40), 8)
expect("revert thac0", rd8(BASE + 0x4A), 18)
expect("revert save1", rd8(BASE + 0x4C), 12)
expect("revert level1", rd8(BASE + 0x22C), 3)
expect("revert level3", rd8(BASE + 0x22E), 2)
expect("revert xp", rd32(BASE + 0x0C), 100)
expect("revert gold", rd32(BASE + 0x14), 50)
expect("revert flag", rd8(BASE + 0x75), 0)
-- APR：flag=0 时 hook 不改派生
wr16(DERIVED + 0x12, 1)
gselegacy_OnReloadApr(BASE, DERIVED)
expect("apr off", rd16(DERIVED + 0x12), 1)

-- 6) 豁免钳 0 + fix 开关关闭时的回绕
wr32(CINF + 0x7EC8, 1)
globalVars["GSELEGACY_TIER"] = 1
wr8(BASE + 0x4C, 3) -- 3 - 5 → 钳 0
gselegacy_OnUnmarshal(SPRITE, CRE)
expect("save clamp 0", rd8(BASE + 0x4C), 0)
gel.SetTier(0)
iniOverrides["ExpandedLegacyFixSaves"] = 0
-- 重新读 INI：需清缓存（模拟重启）
gel.GetFixSaves = function() return 0 end
wr8(BASE + 0x75, 0)
wr8(BASE + 0x4C, 3)
gselegacy_OnUnmarshal(SPRITE, CRE)
expect("save wrap", rd8(BASE + 0x4C), (3 - 5) % 256)

-- 7) HP 上限 32767（清缓存）
gel.GetHpCap = function() return 32767 end
wr8(BASE + 0x75, 0)
wr16(BASE + 0x1C, 20000)
wr16(BASE + 0x1E, 20000)
globalVars["GSELEGACY_TIER"] = 1
gselegacy_OnUnmarshal(SPRITE, CRE)
expect("hp cap", rd16(BASE + 0x1C), 32767)
expect("maxhp cap", rd16(BASE + 0x1E), 32767)

-- 8) 不适用生物（EA=2 PC 且 xp 非 0）不改
wr8(SPRITE + 0x38, 2)
wr8(CRE + 0x270, 2)
wr32(BASE + 0x0C, 100)
wr8(BASE + 0x75, 0)
wr16(BASE + 0x1C, 50)
wr16(BASE + 0x1E, 60)
gselegacy_OnUnmarshal(SPRITE, CRE)
expect("pc skip flag", rd8(BASE + 0x75), 0)
expect("pc skip hp", rd16(BASE + 0x1C), 50)

-- 9) NightmareDowngrade 替换路径
wr8(SPRITE + 0x38, 255)
wr8(CRE + 0x270, 255)
wr16(BASE + 0x1C, 50)
wr16(BASE + 0x1E, 60)
wr8(BASE + 0x75, 0)
globalVars["GSELEGACY_TIER"] = 1
gselegacy_OnUnmarshal(SPRITE, CRE)
expect("downgrade prep", rd8(BASE + 0x75), 1)
gselegacy_OnDowngrade(SPRITE)
expect("downgrade flag", rd8(BASE + 0x75), 0)
expect("downgrade hp", rd16(BASE + 0x1C), 50)
expect("downgrade maxhp", rd16(BASE + 0x1E), 60)

-- 10) CRE flags bit22（0x400000，无视遗产加成）：所有档位都不处理
wr8(SPRITE + 0x38, 255)
wr8(CRE + 0x270, 255)
wr32(BASE + 0x08, 0x400000)
wr8(BASE + 0x75, 0)
wr16(BASE + 0x1C, 50)
wr16(BASE + 0x1E, 60)
wr8(BASE + 0x4A, 18)
wr8(BASE + 0x4C, 12)
for tier = 1, 4 do
	globalVars["GSELEGACY_TIER"] = tier
	gselegacy_OnUnmarshal(SPRITE, CRE)
	expect("flag22 skip tier" .. tier .. " hp", rd16(BASE + 0x1C), 50)
	expect("flag22 skip tier" .. tier .. " thac0", rd8(BASE + 0x4A), 18)
	expect("flag22 skip tier" .. tier .. " save", rd8(BASE + 0x4C), 12)
	expect("flag22 skip tier" .. tier .. " mark", rd8(BASE + 0x75), 0)
end

print("ALL TESTS PASSED")
