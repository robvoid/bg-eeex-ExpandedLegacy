-- gsExpandedLegacy —— Expanded Legacy 主脚本
--
-- 目标：BG2EE 2.7.3.0 / 2.6.6.0（EEex v1.3.1）
-- 功能：接管原版「遗产模式（Legacy of Bhaal）」加成链路，按档位（1 巴尔 / 2 班恩 /
--       3 米尔寇 / 4 耶格）套用与撤销；数值由 override/M_GSECFG.lua 提供。
-- 设计见仓库 docs/design.md、docs/vanilla-legacy-internals.md。
--
-- 加载时机：引擎按 M_*.lua 自动加载（Infinity_DoFile），本文件顶层只放纯 Lua；
-- 引擎函数/钩子一律推迟到 EEex_Menu_AddAfterMainFileLoadedListener 回调里。
--
-- 三处钩子（全部先 EEex_DisableCodeProtection 再 EEex_EnableCodeProtection）：
--   1) CGameSprite::Unmarshal 噩梦块入口 → gselegacy_OnUnmarshal(sprite, creBuf)
--      整段跳过原版块，由 Lua 判定适用性并按档位套用/撤销（写 m_baseStats）
--   2) CGameSprite::NightmareDowngrade 入口 → gselegacy_OnDowngrade(sprite)
--      整函数替换为按 m_bNightmare 记录档位的逆运算
--   3) CDerivedStats::Reload 的 APR+1 段 → gselegacy_OnReloadApr(baseStats, derivedStats)
--      按档位配置的 apr 加成重算派生 m_nNumberOfAttacks
--
-- 档位号一律存在 m_baseStats.m_bNightmare（base+0x75）：0 = 未应用，1..4 = 档位。
-- 存档级当前档位：GAM 全局变量 GSELEGACY_TIER（EEex_GameState_*GlobalInt）。

if EEex_Active == false then return end

gsExpandedLegacy = gsExpandedLegacy or {}
local gel = gsExpandedLegacy

gel.VERSION = "0.1.0"

-- 档位编号（与 m_baseStats.m_bNightmare 存档值一致）
gel.TIER_BHAAL  = 1 -- 巴尔遗产（原版）
gel.TIER_BANE   = 2 -- 班恩的遗产
gel.TIER_MYRKUL = 3 -- 米尔寇的遗产
gel.TIER_JERGAL = 4 -- 耶格的遗产

-- 存档级当前档位：GAM 全局整数（EEex_GameState_*GlobalInt）
gel.GLOBAL_TIER_KEY = "GSELEGACY_TIER"

-- Baldur.lua 通用规则（'Game Options' 节）
gel.INI_SECTION = "Game Options"
gel.INI_KEY_FIX_SAVES = "ExpandedLegacyFixSaves" -- 1 = 豁免写入钳到 0（默认）；0 = 保留原版回绕
gel.INI_KEY_HP_CAP = "ExpandedLegacyHpCap"       -- 遗产加成后的 HP 钳制上限（默认 32767）
gel.INI_KEY_PENDING_TIER = "ExpandedLegacyPendingTier" -- 新角色选择的待生效档位（1..4，进游戏后落 GAM 并清 0）
-- 待生效档位是跨 Lua 重载的临时状态，单独放一个节，不混进 'Game Options' 玩家配置
gel.INI_SECTION_STATE = "gsExpandedLegacy"

-- 内存偏移
local BASE_OFF = 0x560 -- m_baseStats = sprite + 0x560（CCreatureFileHeader 副本）
local SPRITE_EA_OFF = 0x38 -- m_typeAI.m_EnemyAlly
local CRE_EA_OFF = 0x270 -- 来源 CRE 头的 EA
local OFF_FLAGS = 0x08
local OFF_XPVALUE = 0x0C
local OFF_GOLD = 0x14
local OFF_HP = 0x1C
local OFF_MAXHP = 0x1E
local OFF_AC_NAT = 0x3E
local OFF_AC_BASE = 0x40
local OFF_THAC0 = 0x4A
local OFF_APR_BASE = 0x4B
local OFF_SAVES = 0x4C -- 5 字节：0x4C..0x50
local OFF_NIGHTMARE = 0x75
local OFF_LEVELS = 0x22C -- 3 字节：0x22C..0x22E

-- CGameOptions（嵌在 CInfGame + 0x7cd0）里的选项字段
local OFF_CINF_NIGHTMARE = 0x7EC8
local OFF_CINF_BONUS_GOLD = 0x7ECC
local OFF_CINF_BONUS_XP = 0x7ED0

-- 派生属性（CDerivedStats）里的每轮攻击次数
local OFF_DERIVED_APR = 0x12

-- 原版 APR+1 的允许区间：base APR ∈ {1..4, 6..9}
local function aprInVanillaRange(v)
	return (v >= 1 and v <= 4) or (v >= 6 and v <= 9)
end

-- CRE APR 字节编码（m_numberOfAttacksBase / 派生 m_nNumberOfAttacks）：
--   0..5 = 0..5 次/轮；6..10 = 0.5, 1.5, 2.5, 3.5, 4.5 次/轮。
-- 换算成「半次」为单位，便于支持 1.5 这类小数加成；上限 5 次/轮（编码 5）。
local function aprKeyToHalves(k)
	if k <= 5 then
		return k * 2
	end
	return (k - 6) * 2 + 1
end

local function aprHalvesToKey(h)
	h = math.floor(h + 0.5)
	if h < 0 then
		h = 0
	elseif h > 10 then
		h = 10
	end
	if h % 2 == 0 then
		return math.floor(h / 2)
	end
	return math.floor((h + 11) / 2)
end

-- 钩点地址（BG2EE 2.7.3.0 / 2.6.6.0，均已反汇编核对）
local TARGETS = {
	["2.7"] = {
		name = "BG2EE 2.7.3.0",
		unmarshalEntry = 0x14037AD4A,
		unmarshalExit = 0x14037B030,
		unmarshalPatchLen = 0x14, -- 7+7+6（三条完整指令）
		unmarshalSig = { 0x48, 0x8B, 0x05, 0xF7, 0xC7, 0x2E, 0x00,
			0x48, 0x8B, 0x88, 0x90, 0x10, 0x00, 0x00, 0x8B, 0x81, 0xC8, 0x7E, 0x00, 0x00 },
		downgradeEntry = 0x140363170,
		downgradePatchLen = 5,
		downgradeSig = { 0x4C, 0x8B, 0xC1, 0xC6, 0x81, 0xD5, 0x05, 0x00, 0x00, 0x00, 0x8B, 0x89, 0x6C, 0x05, 0x00, 0x00 },
		aprEntry = 0x1401539C1,
		aprExit = 0x1401539E0,
		aprPatchLen = 6, -- cmp(4) + je short(2)
		aprSig = { 0x80, 0x7A, 0x75, 0x00, 0x74, 0x19 },
		gameSlot = 0x140667548, -- [slot] → 外层对象；[+0x1090] = CInfGame*
	},
	["2.6"] = {
		name = "BG2EE 2.6.6.0",
		unmarshalEntry = 0x14037A70A,
		unmarshalExit = 0x14037A9F0,
		unmarshalPatchLen = 0x14,
		unmarshalSig = { 0x48, 0x8B, 0x05, 0x8F, 0xA9, 0x2E, 0x00,
			0x48, 0x8B, 0x88, 0x90, 0x10, 0x00, 0x00, 0x8B, 0x81, 0xC8, 0x7E, 0x00, 0x00 },
		downgradeEntry = 0x140362B30,
		downgradePatchLen = 5,
		downgradeSig = { 0x4C, 0x8B, 0xC1, 0xC6, 0x81, 0xD5, 0x05, 0x00, 0x00, 0x00, 0x8B, 0x89, 0x6C, 0x05, 0x00, 0x00 },
		aprEntry = 0x1401537B1,
		aprExit = 0x1401537D0,
		aprPatchLen = 6,
		aprSig = { 0x80, 0x7A, 0x75, 0x00, 0x74, 0x19 },
		gameSlot = 0x1406650A0,
	},
}

local GSE_DEBUG_LOG = "C:/robovoid/bgt/IA_GrilledFish/bak/Baldur's Gate II Enhanced Edition/gseleg_debug.log"

local function note(msg)
	local line = "[gseleg] " .. tostring(msg)
	print(line)
	pcall(function()
		if type(io) == "table" and io.open then
			local f = io.open(GSE_DEBUG_LOG, "a")
			if f then
				f:write(line .. "\n")
				f:close()
			end
		end
	end)
end

local errorCount = 0
local function reportError(where, err)
	errorCount = errorCount + 1
	if errorCount <= 5 then
		note(where .. " 出错：" .. tostring(err))
	end
end

-- 当前档位（内存缓存）
gel.tier = nil
-- 新角色创建阶段还没有游戏会话：选择先存这里，进游戏后落到 GAM 全局变量
gel.pendingTier = nil

local fixSavesCache = nil
local hpCapCache = nil

-- 通用规则读取（默认 1 = 修复豁免溢出）
function gel.GetFixSaves()
	if fixSavesCache ~= nil then
		return fixSavesCache
	end
	local v = 1
	if type(Infinity_GetINIValue) == "function" then
		local ok, raw = pcall(Infinity_GetINIValue, gel.INI_SECTION, gel.INI_KEY_FIX_SAVES, 1)
		if ok and tonumber(raw) == 0 then
			v = 0
		end
	end
	fixSavesCache = v
	return v
end

-- HP 上限（默认 32767；限制当前 HP / 最大 HP，防 16 位溢出）
function gel.GetHpCap()
	if hpCapCache ~= nil then
		return hpCapCache
	end
	local v = 32767
	if type(Infinity_GetINIValue) == "function" then
		local ok, raw = pcall(Infinity_GetINIValue, gel.INI_SECTION, gel.INI_KEY_HP_CAP, 32767)
		local n = ok and tonumber(raw) or nil
		if n and n >= 1 then
			if n > 32767 then
				n = 32767
			end
			v = math.floor(n)
		end
	end
	hpCapCache = v
	return v
end

local function loadConfig()
	local tiers = gsExpandedLegacy_tiers
	if type(tiers) ~= "table" then
		note("未找到 override/M_GSECFG.lua（gsExpandedLegacy_tiers 缺失）")
		return false
	end
	for i = 1, 4 do
		if type(tiers[i]) ~= "table" then
			note("配置表缺少档位 " .. i)
			return false
		end
	end
	return true
end

local function getCfg(tier)
	local tiers = gsExpandedLegacy_tiers
	if type(tiers) ~= "table" then
		return nil
	end
	return tiers[tier]
end

local function num(v, default)
	local n = tonumber(v)
	if n == nil then
		return default
	end
	return n
end

local function clamp(v, lo, hi)
	if v < lo then return lo end
	if v > hi then return hi end
	return v
end

-- ---------------------------------------------------------------------------
-- 内存读写封装（EEex 指针都是 Lua 数字）
-- ---------------------------------------------------------------------------
local function readU8(addr)
	return EEex_ReadU8(addr)
end

local function readU16(addr)
	return EEex_ReadU16(addr)
end

local function readU32(addr)
	return EEex_ReadU32(addr)
end

local function writeU8(addr, v)
	EEex_WriteU8(addr, math.floor(v) % 256)
end

local function writeU16(addr, v)
	EEex_WriteU16(addr, math.floor(v) % 65536)
end

local function writeU32(addr, v)
	v = math.floor(v)
	if v < 0 then
		v = 0
	elseif v > 4294967295 then
		v = 4294967295
	end
	EEex_WriteU32(addr, v)
end

-- CInfGame*（读不到返回 0）
local function getCInfGame()
	-- 优先直接走 EEex 绑定的 EngineGlobals（不依赖硬编码全局地址）
	local eg = rawget(_G, "EngineGlobals")
	if eg ~= nil and type(EEex_UDToPtr) == "function" then
		local ok, cinf = pcall(function()
			local ud = eg.g_pBaldurChitin.m_pObjectGame
			if ud == nil then
				return 0
			end
			return EEex_UDToPtr(ud)
		end)
		if ok and type(cinf) == "number" and cinf ~= 0 then
			return cinf
		end
	end
	local t = gel.version
	if not t or not t.gameSlot or type(EEex_ReadU64) ~= "function" then
		return 0
	end
	local ok, outer = pcall(EEex_ReadU64, t.gameSlot)
	if not ok or type(outer) ~= "number" or outer == 0 then
		return 0
	end
	local ok2, cinf = pcall(EEex_ReadU64, outer + 0x1090)
	if not ok2 or type(cinf) ~= "number" then
		return 0
	end
	return cinf
end

-- ---------------------------------------------------------------------------
-- 存档级档位（GAM 全局整数）
-- ---------------------------------------------------------------------------
local function readGlobalTier()
	if type(EEex_GameState_GetGlobalInt) ~= "function" then
		return 0
	end
	local ok, v = pcall(EEex_GameState_GetGlobalInt, gel.GLOBAL_TIER_KEY)
	if not ok then
		return 0
	end
	v = tonumber(v) or 0
	if v >= 1 and v <= 4 then
		return v
	end
	return 0
end

local function writeGlobalTier(v)
	if type(EEex_GameState_SetGlobalInt) ~= "function" then
		return false
	end
	local ok = pcall(EEex_GameState_SetGlobalInt, gel.GLOBAL_TIER_KEY, v)
	return ok
end

local lastResolveLog = nil

local function readPendingIni()
	if type(Infinity_GetINIValue) ~= "function" then
		return nil
	end
	local ok, raw = pcall(Infinity_GetINIValue, gel.INI_SECTION_STATE, gel.INI_KEY_PENDING_TIER, 0)
	if not ok then
		return nil
	end
	local v = tonumber(raw) or 0
	if v >= 1 and v <= 4 then
		return v
	end
	return nil
end

local function writePendingIni(tier)
	if type(Infinity_SetINIValue) ~= "function" then
		return false
	end
	local v = tonumber(tier) or 0
	if v < 1 or v > 4 then
		v = 0
	end
	local ok = pcall(Infinity_SetINIValue, gel.INI_SECTION_STATE, gel.INI_KEY_PENDING_TIER, tostring(v))
	return ok
end

-- 是否已进入实际游戏会话（主菜单/角色创建阶段为 false）
function gel.IsInGame()
	local inGame = getCInfGame() ~= 0
	if inGame then
		gel.sawGame = true
	end
	return inGame
end

local lastFlushLog = nil

-- 进游戏后尽快把新角色的待生效档位落到 GAM 全局并清掉 INI 临时值。
-- 返回当前 GAM 档位（0 = 仍未写入，例如还不是遗产难度）。
function gel.FlushPendingTier()
	local cinf = getCInfGame()
	if cinf == 0 then
		if lastFlushLog ~= "cinf0" then
			lastFlushLog = "cinf0"
			note("FlushPendingTier: cinf=0（游戏对象还读不到）")
		end
		return gel.GetTier()
	end
	gel.sawGame = true
	local t = readGlobalTier()
	if t > 0 then
		return t
	end
	local p = gel.pendingTier
	if not (p and p >= 1 and p <= 4) then
		p = readPendingIni()
	end
	if not (p and p >= 1 and p <= 4) then
		return 0
	end
	local nm = readU32(cinf + OFF_CINF_NIGHTMARE)
	local diff = readU32(cinf + 0x7F30)
	local lg = "cinf=" .. tostring(cinf) .. " nightmare=" .. tostring(nm) ..
		" diff=" .. tostring(diff) .. " pending=" .. tostring(p)
	if lastFlushLog ~= lg then
		lastFlushLog = lg
		note("FlushPendingTier: " .. lg)
	end
	if nm == 0 then
		return 0
	end
	local v = math.floor(p)
	writeGlobalTier(v)
	local rb = readGlobalTier()
	if rb == v then
		gel.pendingTier = nil
		writePendingIni(0)
		gel.tier = v
		note("FlushPendingTier 已写入 GAM：" .. tostring(v))
		return v
	end
	note("FlushPendingTier 写 GAM 失败：v=" .. tostring(v) .. " readback=" .. tostring(rb))
	return 0
end

-- 读当前存档的遗产档位（0 = 不是遗产模式 / 未知）
function gel.GetTier()
	return readGlobalTier()
end

-- 设置当前存档的遗产档位（1..4；0 = 清除）
function gel.SetTier(tier)
	tier = math.floor(tonumber(tier) or 0)
	if tier < 0 or tier > 4 then
		tier = 0
	end
	gel.tier = tier
	if tier > 0 then
		gel.pendingTier = nil
	end
	local ok = writeGlobalTier(tier)
	note("SetTier(" .. tostring(tier) .. ") writeGlobal=" .. tostring(ok) .. " readback=" .. tostring(readGlobalTier()))
	if not ok then
		gel.pendingTier = tier
	end
end

-- 新角色创建阶段（还没游戏会话）记下选择的档位（同时落 Baldur.lua，UI/M_ 在进游戏时会重载）
function gel.SetPendingTier(tier)
	tier = math.floor(tonumber(tier) or 0)
	if tier < 1 or tier > 4 then
		tier = nil
	end
	gel.pendingTier = tier
	lastFlushLog = nil
	gel.dbgUnmarshalFlush = nil
	gel.dbgSpriteFlush = nil
	gel.dbgKeyFlush = nil
	local ok = writePendingIni(tier)
	note("SetPendingTier(" .. tostring(tier) .. ") ini=" .. tostring(ok))
end

-- 读待生效档位（内存没有时从 Baldur.lua 取）
function gel.GetPendingTier()
	if gel.pendingTier and gel.pendingTier >= 1 and gel.pendingTier <= 4 then
		return gel.pendingTier
	end
	return readPendingIni()
end

-- 遗产模式开着时解析生效档位：GAM 全局变量 → 新角色 pending → 默认 1（巴尔遗产）
local function resolveActiveTier()
	local t = readGlobalTier()
	if t <= 0 and not (gel.pendingTier and gel.pendingTier >= 1 and gel.pendingTier <= 4) then
		local p = readPendingIni()
		if p then
			gel.pendingTier = p
		end
	end
	local logState = tostring(t) .. "/" .. tostring(gel.pendingTier)
	if lastResolveLog ~= logState then
		lastResolveLog = logState
		note("resolveActiveTier global=" .. tostring(t) .. " pending=" .. tostring(gel.pendingTier))
	end
	gel.sawGame = true
	if t > 0 then
		gel.tier = t
		return t
	end
	if gel.pendingTier and gel.pendingTier >= 1 and gel.pendingTier <= 4 then
		local v = math.floor(gel.pendingTier)
		writeGlobalTier(v)
		local rb = readGlobalTier()
		if rb == v then
			gel.pendingTier = nil
			writePendingIni(0)
		end
		gel.tier = v
		note("resolveActiveTier write=" .. tostring(v) .. " readback=" .. tostring(rb))
		return v
	end
	gel.tier = gel.TIER_BHAAL
	return gel.TIER_BHAAL
end

-- ---------------------------------------------------------------------------
-- 按档位套用 / 撤销数值（m_baseStats）
-- ---------------------------------------------------------------------------
-- base = sprite + 0x560；sprite 用于读 EA（m_typeAI.m_EnemyAlly）；
-- cinf 用于读 bonus XP / bonus Gold 开关（读不到 0 则不加这两项）。
local function applyTier(base, sprite, tier, cinf)
	local cfg = getCfg(tier)
	if not cfg then
		return
	end

	local ea = readU8(sprite + SPRITE_EA_OFF)
	local big = ea > 6

	-- HP：x -> floor(mul*x + add)，按 EA 分组，钳到 [1, hpCap]
	local hpCfg = type(cfg.hp) == "table" and cfg.hp or {}
	local grp = big and hpCfg.big or hpCfg.small
	grp = type(grp) == "table" and grp or {}
	local hpMul = num(grp.mul, big and 3 or 2)
	local hpAdd = num(grp.add, big and 80 or 20)
	local hcap = gel.GetHpCap()
	local cur = readU16(base + OFF_HP)
	local max = readU16(base + OFF_MAXHP)
	local cur2 = clamp(math.floor(hpMul * cur + hpAdd), 1, hcap)
	local max2 = clamp(math.floor(hpMul * max + hpAdd), 1, hcap)
	if cur2 > max2 then
		cur2 = max2
	end
	writeU16(base + OFF_HP, cur2)
	writeU16(base + OFF_MAXHP, max2)

	-- AC（天生 / 基础）
	local ac = num(cfg.ac, 11)
	writeU16(base + OFF_AC_NAT, (readU16(base + OFF_AC_NAT) - ac) % 65536)
	writeU16(base + OFF_AC_BASE, (readU16(base + OFF_AC_BASE) - ac) % 65536)

	-- THAC0（byte）
	local thac0 = num(cfg.thac0, 5)
	writeU8(base + OFF_THAC0, (readU8(base + OFF_THAC0) - thac0) % 256)

	-- 五个豁免（byte；默认钳到 0，可被 Baldur.lua 开关关掉）
	local saves = num(cfg.saves, 5)
	local fix = gel.GetFixSaves()
	for i = 0, 4 do
		local a = base + OFF_SAVES + i
		local v = readU8(a) - saves
		if fix == 1 then
			v = clamp(v, 0, 255)
		else
			v = v % 256
		end
		writeU8(a, v)
	end

	-- 三个职业等级（非 0 才加）
	local lv = num(cfg.levels, 12)
	for i = 0, 2 do
		local a = base + OFF_LEVELS + i
		local v = readU8(a)
		if v ~= 0 then
			writeU8(a, clamp(v + lv, 0, 255))
		end
	end

	-- XP 值 / 金币：仅原版档位（巴尔遗产）生效；新增三档固定不给额外 XP / 金币
	if tier == gel.TIER_BHAAL then
		if cinf ~= 0 and readU32(cinf + OFF_CINF_BONUS_XP) ~= 0 then
			local old = readU32(base + OFF_XPVALUE)
			if old ~= 0 then
				local xpCfg = type(cfg.xp) == "table" and cfg.xp or {}
				local mul = num(xpCfg.mul, 2)
				local add = num(xpCfg.add, 1000)
				writeU32(base + OFF_XPVALUE, math.floor(mul * old + add))
			end
		end

		if cinf ~= 0 and readU32(cinf + OFF_CINF_BONUS_GOLD) ~= 0 then
			local old = readU32(base + OFF_GOLD)
			if old ~= 0 then
				writeU32(base + OFF_GOLD, old + num(cfg.gold, 75))
			end
		end
	end
end

-- 线性式逆运算：v = floor(mul*x + add) → 取最近整数
local function invLinear(v, mul, add)
	if mul == 0 then
		return v
	end
	return math.floor((v - add) / mul + 0.5)
end

local function revertTier(base, sprite, tier, cinf)
	local cfg = getCfg(tier)
	if not cfg then
		return
	end

	local ea = readU8(sprite + SPRITE_EA_OFF)
	local big = ea > 6

	-- HP
	local hpCfg = type(cfg.hp) == "table" and cfg.hp or {}
	local grp = big and hpCfg.big or hpCfg.small
	grp = type(grp) == "table" and grp or {}
	local hpMul = num(grp.mul, big and 3 or 2)
	local hpAdd = num(grp.add, big and 80 or 20)
	local hcap = gel.GetHpCap()
	local cur = readU16(base + OFF_HP)
	local max = readU16(base + OFF_MAXHP)
	local cur2 = clamp(invLinear(cur, hpMul, hpAdd), 1, 32767)
	local max2 = clamp(invLinear(max, hpMul, hpAdd), 1, 32767)
	if cur2 > max2 then
		cur2 = max2
	end
	writeU16(base + OFF_HP, cur2)
	writeU16(base + OFF_MAXHP, max2)

	-- AC
	local ac = num(cfg.ac, 11)
	writeU16(base + OFF_AC_NAT, (readU16(base + OFF_AC_NAT) + ac) % 65536)
	writeU16(base + OFF_AC_BASE, (readU16(base + OFF_AC_BASE) + ac) % 65536)

	-- THAC0
	local thac0 = num(cfg.thac0, 5)
	writeU8(base + OFF_THAC0, (readU8(base + OFF_THAC0) + thac0) % 256)

	-- 豁免
	local saves = num(cfg.saves, 5)
	local fix = gel.GetFixSaves()
	for i = 0, 4 do
		local a = base + OFF_SAVES + i
		local v = readU8(a) + saves
		if fix == 1 then
			v = clamp(v, 0, 255)
		else
			v = v % 256
		end
		writeU8(a, v)
	end

	-- 等级
	local lv = num(cfg.levels, 12)
	for i = 0, 2 do
		local a = base + OFF_LEVELS + i
		local v = readU8(a)
		if v ~= 0 then
			writeU8(a, clamp(v - lv, 0, 255))
		end
	end

	-- XP 值 / 金币：仅原版档位（巴尔遗产）生效，与 applyTier 保持一致
	if tier == gel.TIER_BHAAL then
		if cinf ~= 0 and readU32(cinf + OFF_CINF_BONUS_XP) ~= 0 then
			local old = readU32(base + OFF_XPVALUE)
			if old ~= 0 then
				local xpCfg = type(cfg.xp) == "table" and cfg.xp or {}
				local mul = num(xpCfg.mul, 2)
				local add = num(xpCfg.add, 1000)
				writeU32(base + OFF_XPVALUE, clamp(invLinear(old, mul, add), 0, 4294967295))
			end
		end

		if cinf ~= 0 and readU32(cinf + OFF_CINF_BONUS_GOLD) ~= 0 then
			local old = readU32(base + OFF_GOLD)
			if old ~= 0 then
				local gold = num(cfg.gold, 75)
				writeU32(base + OFF_GOLD, clamp(old - gold, 0, 4294967295))
			end
		end
	end
end

-- ---------------------------------------------------------------------------
-- 钩子回调（由 EEex_GenLuaCall 调用）
-- ---------------------------------------------------------------------------
local function onUnmarshalImpl(sprite, creBuf)
	-- 新角色刚进游戏：任意精灵 Unmarshal 时顺手把待生效档位落进 GAM（不依赖打开选项）
	if gel.pendingTier ~= nil then
		if not gel.dbgUnmarshalFlush then
			gel.dbgUnmarshalFlush = true
			note("Unmarshal hook 首次触发待生效落盘尝试")
		end
		pcall(gel.FlushPendingTier)
	end

	local base = sprite + BASE_OFF

	-- 当前 HP（word，原版按有符号比较：<=0 直接跳过）
	local hpNow = readU16(base + OFF_HP)
	if hpNow == 0 or hpNow >= 0x8000 then
		return
	end

	local cinf = getCInfGame()
	local nightmareActive = (cinf ~= 0) and (readU32(cinf + OFF_CINF_NIGHTMARE) ~= 0)

	-- 原版适用性：nightmare 开着 且 满足 EA/xpValue 条件 且 flags 无 0x400000 位
	local desired = 0
	if nightmareActive then
		local ea = readU8(creBuf + CRE_EA_OFF)
		local xpVal = readU32(base + OFF_XPVALUE)
		local eligible = (ea > 31) or (ea == 5) or (xpVal == 0 and ea ~= 2)
		if eligible then
			local flags = readU32(base + OFF_FLAGS)
			if flags % 0x800000 >= 0x400000 then -- bit 22
				eligible = false
			end
		end
		if eligible then
			desired = resolveActiveTier()
		end
	end

	local existing = readU8(base + OFF_NIGHTMARE)
	if existing > 4 then
		existing = gel.TIER_BHAAL -- 未知值：按原版（1）撤销
	end

	if existing == desired then
		return
	end

	if existing ~= 0 then
		revertTier(base, sprite, existing, cinf)
	end
	if desired ~= 0 then
		applyTier(base, sprite, desired, cinf)
	end
	writeU8(base + OFF_NIGHTMARE, desired)
end

function gselegacy_OnUnmarshal(sprite, creBuf)
	local ok, err = pcall(onUnmarshalImpl, sprite, creBuf)
	if not ok then
		reportError("Unmarshal 钩子", err)
	end
end

local function onDowngradeImpl(sprite)
	local base = sprite + BASE_OFF
	local existing = readU8(base + OFF_NIGHTMARE)
	if existing ~= 0 then
		if existing > 4 then
			existing = gel.TIER_BHAAL
		end
		revertTier(base, sprite, existing, getCInfGame())
		writeU8(base + OFF_NIGHTMARE, 0)
	end
end

function gselegacy_OnDowngrade(sprite)
	local ok, err = pcall(onDowngradeImpl, sprite)
	if not ok then
		reportError("Downgrade 钩子", err)
	end
end

local function onReloadAprImpl(base, derived)
	local tier = readU8(base + OFF_NIGHTMARE)
	if tier < 1 or tier > 4 then
		return
	end
	local cfg = getCfg(tier)
	if not cfg then
		return
	end
	local aprBase = readU8(base + OFF_APR_BASE)
	if not aprInVanillaRange(aprBase) then
		return
	end
	local bonusHalves = math.floor(num(cfg.apr, 1) * 2 + 0.5)
	if bonusHalves <= 0 then
		return
	end
	local totalHalves = aprKeyToHalves(aprBase) + bonusHalves
	local v = aprHalvesToKey(totalHalves)
	writeU16(derived + OFF_DERIVED_APR, v)
end

function gselegacy_OnReloadApr(base, derived)
	local ok, err = pcall(onReloadAprImpl, base, derived)
	if not ok then
		reportError("Reload APR 钩子", err)
	end
end

-- ---------------------------------------------------------------------------
-- 钩子安装
-- ---------------------------------------------------------------------------
local function sigMatch(addr, sig)
	for i = 1, #sig do
		local ok, b = pcall(EEex_ReadU8, addr + i - 1)
		if not ok or b ~= sig[i] then
			return false
		end
	end
	return true
end

local function detectTarget()
	for _, key in ipairs({ "2.7", "2.6" }) do
		local t = TARGETS[key]
		if sigMatch(t.unmarshalEntry, t.unmarshalSig)
			and sigMatch(t.downgradeEntry, t.downgradeSig)
			and sigMatch(t.aprEntry, t.aprSig) then
			return key, t
		end
	end
	return nil, nil
end

local function addrHex(addr)
	if type(EEex_ToHex) == "function" then
		local ok, h = pcall(EEex_ToHex, addr, 8)
		if ok and type(h) == "string" then
			return h
		end
	end
	return tostring(addr)
end

local function withCodeProtection(what, fn)
	if type(EEex_DisableCodeProtection) == "function" then
		local ok, err = pcall(EEex_DisableCodeProtection)
		if not ok then
			note(what .. "：关代码保护失败：" .. tostring(err))
		end
	end
	local ok, err = pcall(fn)
	if type(EEex_EnableCodeProtection) == "function" then
		pcall(EEex_EnableCodeProtection)
	end
	if not ok then
		error(err, 0)
	end
end

local function installUnmarshalHook(t)
	withCodeProtection("Unmarshal 钩子", function()
		EEex_HookAfterRestoreWithLabels(t.unmarshalEntry, 0, 0, t.unmarshalPatchLen, {
			{ "manual_return", true },
			{ "gseleg_unmarshal_continue", t.unmarshalExit },
		}, EEex_FlattenTable({
			{[[
				#MAKE_SHADOW_SPACE(80)
				mov qword ptr ss:[rsp+#SHADOW_SPACE_BOTTOM(-8)], rax
				mov qword ptr ss:[rsp+#SHADOW_SPACE_BOTTOM(-16)], rcx
				mov qword ptr ss:[rsp+#SHADOW_SPACE_BOTTOM(-24)], rdx
			]]},
			EEex_GenLuaCall("gselegacy_OnUnmarshal", {
				["args"] = {
					function(off) return { "mov qword ptr ss:[rsp+#$(1)], rbx #ENDL", { off } } end,
					function(off) return { "mov qword ptr ss:[rsp+#$(1)], r12 #ENDL", { off } } end,
				},
			}),
			{[[
				call_error:
				mov rdx, qword ptr ss:[rsp+#SHADOW_SPACE_BOTTOM(-24)]
				mov rcx, qword ptr ss:[rsp+#SHADOW_SPACE_BOTTOM(-16)]
				mov rax, qword ptr ss:[rsp+#SHADOW_SPACE_BOTTOM(-8)]
				#DESTROY_SHADOW_SPACE
				#MANUAL_HOOK_EXIT(0)
				jmp #L(gseleg_unmarshal_continue)
			]]},
		}))
	end)
end

local function installDowngradeHook(t)
	withCodeProtection("Downgrade 钩子", function()
		EEex_HookAfterRestoreWithLabels(t.downgradeEntry, 0, 0, t.downgradePatchLen, {
			{ "manual_return", true },
		}, EEex_FlattenTable({
			{[[
				#STACK_MOD(8)
				#MAKE_SHADOW_SPACE(80)
				mov qword ptr ss:[rsp+#SHADOW_SPACE_BOTTOM(-8)], rax
				mov qword ptr ss:[rsp+#SHADOW_SPACE_BOTTOM(-16)], rcx
				mov qword ptr ss:[rsp+#SHADOW_SPACE_BOTTOM(-24)], rdx
			]]},
			EEex_GenLuaCall("gselegacy_OnDowngrade", {
				["args"] = {
					function(off) return { "mov qword ptr ss:[rsp+#$(1)], rcx #ENDL", { off } } end,
				},
			}),
			{[[
				call_error:
				mov rdx, qword ptr ss:[rsp+#SHADOW_SPACE_BOTTOM(-24)]
				mov rcx, qword ptr ss:[rsp+#SHADOW_SPACE_BOTTOM(-16)]
				mov rax, qword ptr ss:[rsp+#SHADOW_SPACE_BOTTOM(-8)]
				#DESTROY_SHADOW_SPACE
				#MANUAL_HOOK_EXIT(0)
				ret
			]]},
		}))
	end)
end

local function installAprHook(t)
	withCodeProtection("Reload APR 钩子", function()
		EEex_HookAfterRestoreWithLabels(t.aprEntry, 0, 0, t.aprPatchLen, {
			{ "manual_return", true },
			{ "gseleg_apr_continue", t.aprExit },
		}, EEex_FlattenTable({
			{[[
				#MAKE_SHADOW_SPACE(80)
				mov qword ptr ss:[rsp+#SHADOW_SPACE_BOTTOM(-8)], rax
				mov qword ptr ss:[rsp+#SHADOW_SPACE_BOTTOM(-16)], rcx
				mov qword ptr ss:[rsp+#SHADOW_SPACE_BOTTOM(-24)], rdx
			]]},
			EEex_GenLuaCall("gselegacy_OnReloadApr", {
				["args"] = {
					function(off) return { "mov qword ptr ss:[rsp+#$(1)], rdx #ENDL", { off } } end,
					function(off) return { "mov qword ptr ss:[rsp+#$(1)], rbx #ENDL", { off } } end,
				},
			}),
			{[[
				call_error:
				mov rdx, qword ptr ss:[rsp+#SHADOW_SPACE_BOTTOM(-24)]
				mov rcx, qword ptr ss:[rsp+#SHADOW_SPACE_BOTTOM(-16)]
				mov rax, qword ptr ss:[rsp+#SHADOW_SPACE_BOTTOM(-8)]
				#DESTROY_SHADOW_SPACE
				#MANUAL_HOOK_EXIT(0)
				jmp #L(gseleg_apr_continue)
			]]},
		}))
	end)
end

local function installHooks()
	if gel.hooksInstalled then
		return
	end
	if type(EEex_HookAfterRestoreWithLabels) ~= "function"
		or type(EEex_GenLuaCall) ~= "function"
		or type(EEex_ReadU8) ~= "function"
		or type(EEex_WriteU8) ~= "function" then
		note("缺少钩子/内存 API，未安装")
		return
	end
	local key, t = detectTarget()
	if not t then
		note("未找到已知版本签名（BG2EE 2.7.3.0 / 2.6.6.0 都不匹配），钩子未安装")
		return
	end
	gel.versionKey = key
	gel.version = t
	note(string.format("版本=%s（Unmarshal=%s Downgrade=%s APR=%s）", t.name,
		addrHex(t.unmarshalEntry), addrHex(t.downgradeEntry), addrHex(t.aprEntry)))

	local ok1, err1 = pcall(installUnmarshalHook, t)
	if not ok1 then
		note("Unmarshal 钩子安装失败：" .. tostring(err1))
		return
	end
	local ok2, err2 = pcall(installDowngradeHook, t)
	if not ok2 then
		note("Downgrade 钩子安装失败：" .. tostring(err2))
		return
	end
	local ok3, err3 = pcall(installAprHook, t)
	if not ok3 then
		note("Reload APR 钩子安装失败：" .. tostring(err3))
		return
	end
	gel.hooksInstalled = true
	note("三处钩子安装完成")
end

local function onMainFileLoaded()
	if not loadConfig() then
		note("v" .. gel.VERSION .. " 配置无效，跳过初始化")
		return
	end
	if gel.pendingTier == nil then
		gel.pendingTier = readPendingIni()
	end
	installHooks()
	local inGame = gel.IsInGame()
	note(string.format("v%s 启动：档位=%d 待生效=%s InGame=%s 修复豁免=%d HP上限=%d",
		gel.VERSION, gel.GetTier(), tostring(gel.pendingTier), tostring(inGame), gel.GetFixSaves(), gel.GetHpCap()))
	if inGame then
		gel.sawGame = true
		-- 新角色刚进游戏：能拿到游戏对象且噩梦选项开着时，立刻把待生效档位落到 GAM，别等首个 Unmarshal
		if gel.GetTier() <= 0 and gel.pendingTier and gel.pendingTier >= 1 and gel.pendingTier <= 4 then
			local cinf = getCInfGame()
			if cinf ~= 0 and readU32(cinf + OFF_CINF_NIGHTMARE) ~= 0 then
				local v = math.floor(gel.pendingTier)
				writeGlobalTier(v)
				local rb = readGlobalTier()
				if rb == v then
					gel.pendingTier = nil
					writePendingIni(0)
					note("启动时已把待生效档位写入 GAM：" .. tostring(v))
				else
					note("启动时写 GAM 失败：v=" .. tostring(v) .. " readback=" .. tostring(rb))
				end
			end
		end
	end
	if type(EEex_GameState_AddDestroyedListener) == "function" then
		pcall(EEex_GameState_AddDestroyedListener, function()
			if gel.sawGame and gel.pendingTier ~= nil then
				gel.pendingTier = nil
				writePendingIni(0)
				note("会话销毁：清除未消费的待生效档位")
			end
		end)
	end
	-- 进游戏后任意精灵 Unmarshal 完就尽快把待生效档位落进 GAM（不依赖玩家打开选项菜单）
	if type(EEex_Sprite_AddLoadedListener) == "function" then
		pcall(EEex_Sprite_AddLoadedListener, function()
			if gel.pendingTier ~= nil or readPendingIni() ~= nil then
				if not gel.dbgSpriteFlush then
					gel.dbgSpriteFlush = true
					note("精灵加载监听首次触发待生效落盘尝试")
				end
				pcall(gel.FlushPendingTier)
			end
		end)
		note("已注册精灵加载监听（待生效档位自动落盘）")
	else
		note("缺少 EEex_Sprite_AddLoadedListener，跳到打开选项时再落盘")
	end
	-- 任意按键（如快速存档 F5）也尝试落盘一次，作为最终兜底
	if type(EEex_Key_AddPressedListener) == "function" then
		pcall(EEex_Key_AddPressedListener, function()
			if gel.pendingTier ~= nil then
				if not gel.dbgKeyFlush then
					gel.dbgKeyFlush = true
					note("按键监听首次触发待生效落盘")
				end
				pcall(gel.FlushPendingTier)
			end
		end)
	end
end

if type(EEex_Menu_AddAfterMainFileLoadedListener) == "function" then
	EEex_Menu_AddAfterMainFileLoadedListener(onMainFileLoaded)
else
	print("[gseleg] 缺少 EEex_Menu_AddAfterMainFileLoadedListener，未初始化")
end

-- TODO（下一阶段）：
--   1. UI.MENU / L_*.LUA 补丁：扩展难度滑条（9 档）与新角色难度列表（+3 行）
--   2. 换档后立即重算已加载精灵
