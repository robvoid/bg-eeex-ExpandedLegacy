-- gsExpandedLegacy —— UI 辅助（由 UI.MENU 里的 Infinity_DoFile("GSE_UIL") 载入）
--
-- 职责：
--   * 扩展难度标签 / 描述（中英双语，按 UI 语言选择，写入全局 uiStrings）
--   * 重写 getDifficulty：0..5 保持原版（5 = 巴尔遗产），6..8 = 班恩 / 米尔寇 / 耶格
--   * OPTIONS_GAMEPLAY：打开时按存档档位把滑条映射到 5..8；完成时把 5..8 映射回引擎 LoB
--   * CHARGEN_DIFFICULTY：第 8/9/10 行 -> 档位 2/3/4；前 7 行用原版 GUIDIFFS，
--     新增 3 行用专用图标 GSELEGDF（帧 0/1/2 = 班恩/米尔寇/耶格），接受角色时传引擎 LoB
--
-- 顶层只定义函数 / 写 uiStrings，不调引擎状态 API（除读取全局 uiTranslationFile）。
-- 需同时兼容 Lua 5.2 与 LuaJIT（5.1 语法）。

local gseLang = ""
if type(uiTranslationFile) == "string" then
	gseLang = string.lower(uiTranslationFile)
end

local gseZh = string.find(gseLang, "zh", 1, true) ~= nil
if not gseZh and gseLang == "" then
	local probe = nil
	if type(getUiString) == "function" then
		local ok, s = pcall(getUiString, "DIFFICULTY_LABEL_LEGACYOFBHAAL")
		if ok then probe = s end
	elseif type(t) == "function" then
		local ok, s = pcall(t, "DIFFICULTY_LABEL_LEGACYOFBHAAL")
		if ok then probe = s end
	end
	if type(probe) == "string" and string.find(probe, "[\128-\255]") then
		gseZh = true
	end
end

local gseStr
if gseZh then
	gseStr = {
		label_bane = "班恩的遗产",
		label_myrkul = "米尔寇的遗产",
		label_jergal = "耶格的遗产",
		desc_bane = "班恩的暴政令敌人更强壮（HP*2+20）。",
		desc_myrkul = "米尔寇的骸骨之智令敌人更狡猾（HP*3+80，ab 5，ac 11，apr 1）。",
		desc_jergal = "耶格的终末之威令敌人无比凶残（HP*4+100，ab 10，ac 12，save 5，lvl 12，apr 1.5）。",
	}
else
	gseStr = {
		label_bane = "LEGACY OF BANE",
		label_myrkul = "LEGACY OF MYRKUL",
		label_jergal = "LEGACY OF JERGAL",
		desc_bane = "Bane's tyranny makes enemies more robust (HP*2+20).",
		desc_myrkul = "The Lord of Bones' cunning makes enemies more devious (HP*3+80, ab 5, ac 11, apr 1).",
		desc_jergal = "Jergal's dread will makes enemies utterly ferocious (HP*4+100, ab 10, ac 12, save 5, lvl 12, apr 1.5).",
	}
end

if type(uiStrings) ~= "table" then
	uiStrings = {}
end
uiStrings.GSE_DIFF_LABEL_BANE = gseStr.label_bane
uiStrings.GSE_DIFF_LABEL_MYRKUL = gseStr.label_myrkul
uiStrings.GSE_DIFF_LABEL_JERGAL = gseStr.label_jergal
uiStrings.GSE_DIFF_DESC_BANE = gseStr.desc_bane
uiStrings.GSE_DIFF_DESC_MYRKUL = gseStr.desc_myrkul
uiStrings.GSE_DIFF_DESC_JERGAL = gseStr.desc_jergal

local function gseUiString(key)
	if type(getUiString) == "function" then
		local ok, v = pcall(getUiString, key)
		if ok and v ~= nil then
			return v
		end
	end
	if type(t) == "function" then
		local ok, v = pcall(t, key)
		if ok and v ~= nil then
			return v
		end
	end
	return key
end

local gseDbgLast = nil
local function gseDbg(msg)
	if gseDbgLast == msg then
		return
	end
	gseDbgLast = msg
	local line = "[gseleg-ui] " .. tostring(msg)
	if type(print) == "function" then
		pcall(print, line)
	end
	pcall(function()
		if type(io) == "table" and io.open then
			local f = io.open("C:/robovoid/bgt/IA_GrilledFish/bak/Baldur's Gate II Enhanced Edition/gseleg_debug.log", "a")
			if f then
				f:write(line .. "\n")
				f:close()
			end
		end
	end)
end
gseDbg("GSE_UIL loaded")

-- 覆盖原版 getDifficulty：0..5 沿用原标签，6..8 为新增三档
function getDifficulty(d)
	d = tonumber(d) or 0
	local prefix = string.upper(gseUiString("MULTIPLAYER_DIFFICULTY_LABEL")) .. " "
	if d == 0 then
		return gseUiString("DIFFICULTY_LABEL_EASY")
	elseif d == 1 then
		return gseUiString("DIFFICULTY_LABEL_NORMAL")
	elseif d == 2 then
		return gseUiString("DIFFICULTY_LABEL_CORERULES")
	elseif d == 3 then
		return gseUiString("DIFFICULTY_LABEL_HARD")
	elseif d == 4 then
		return gseUiString("DIFFICULTY_LABEL_INSANE")
	elseif d == 5 then
		return prefix .. gseUiString("DIFFICULTY_LABEL_LEGACYOFBHAAL")
	elseif d == 6 then
		return prefix .. gseStr.label_bane
	elseif d == 7 then
		return prefix .. gseStr.label_myrkul
	elseif d == 8 then
		return prefix .. gseStr.label_jergal
	end
	return ""
end

local function gseGetGel()
	return rawget(_G, "gsExpandedLegacy")
end

-- 读当前存档档位（读不到返回 0；进游戏后若 GAM 还没写入会顺手把待生效档位落盘）
local function gseGetTier()
	local gel = gseGetGel()
	if gel and type(gel.GetTier) == "function" then
		local ok, tier = pcall(gel.GetTier)
		if ok and type(tier) == "number" then
			if tier <= 0 and type(gel.FlushPendingTier) == "function" then
				local ok2, flushed = pcall(gel.FlushPendingTier)
				if ok2 and type(flushed) == "number" and flushed > 0 then
					return flushed
				end
			end
			return tier
		end
	end
	return 0
end

-- 显示用档位：GAM 全局没写入时回退到 pendingTier（新角色刚进游戏、首个生物尚未 Unmarshal）
local function gseDisplayTier()
	local tier = gseGetTier()
	if tier >= 1 and tier <= 4 then
		return tier
	end
	local gel = gseGetGel()
	if gel then
		local pending = tonumber(gel.pendingTier)
		if not (pending and pending >= 1 and pending <= 4) and type(gel.GetPendingTier) == "function" then
			local ok, p = pcall(gel.GetPendingTier)
			if ok then
				pending = tonumber(p)
			end
		end
		if pending and pending >= 1 and pending <= 4 then
			return math.floor(pending)
		end
	end
	return 0
end

local function gseInGame()
	local gel = gseGetGel()
	if gel and type(gel.IsInGame) == "function" then
		local ok, inGame = pcall(gel.IsInGame)
		if ok then
			return inGame and true or false
		end
	end
	return false
end

-- OPTIONS_GAMEPLAY 打开：引擎 LoB（滑条 5）在存档档位 2..4 时显示为 6..8
function gselegacy_DifficultyOpen(enginePos)
	enginePos = tonumber(enginePos) or 0
	if enginePos >= 5 then
		local tier = gseDisplayTier()
		if tier >= 2 and tier <= 4 then
			return 4 + tier
		end
	end
	return enginePos
end

-- 原版在遗产难度下锁定难度（选项 59 != 0）：滑条隐藏，显示一条固定标签 getDifficulty(5)。
-- 保持锁定不改，只把标签换成按存档档位显示正确分支。
function gselegacy_LockedDifficulty()
	local tier = gseDisplayTier()
	local gel = gseGetGel()
	gseDbg("locked tier=" .. tostring(tier) .. " raw=" .. tostring(gseGetTier()) ..
		" gel=" .. tostring(gel ~= nil) .. " pending=" .. tostring(gel and gel.pendingTier))
	if tier >= 2 and tier <= 4 then
		return getDifficulty(4 + tier)
	end
	return getDifficulty(5)
end

-- OPTIONS_GAMEPLAY 完成：滑条 5..8 都写引擎 LoB（选项值 6），并记录档位 1..4
function gselegacy_DifficultyDone(pos, panel)
	pos = tonumber(pos) or 0
	local engineVal = pos + 1
	if pos >= 5 then
		engineVal = 6
		local tier = pos - 4
		if tier < 1 then
			tier = 1
		elseif tier > 4 then
			tier = 4
		end
		if gseInGame() then
			local gel = gseGetGel()
			gseDbg("done pos=" .. tostring(pos) .. " tier=" .. tostring(tier) .. " gel=" .. tostring(gel ~= nil))
			if gel and type(gel.SetTier) == "function" then
				pcall(gel.SetTier, tier)
			end
		end
	end
	if type(Infinity_ChangeOption) == "function" then
		Infinity_ChangeOption(12, engineVal, panel)
	end
end

-- CHARGEN_DIFFICULTY 图标 BAM：前 7 行沿用原版 GUIDIFFS（0..6），新增三行用 GSELEGDF
function gselegacy_DiffBam(row)
	row = tonumber(row) or 1
	if row >= 8 and row <= 10 then
		return "GSELEGDF"
	end
	return "GUIDIFFS"
end

-- CHARGEN_DIFFICULTY 图标帧：GSELEGDF 帧 0/1/2 = 班恩/米尔寇/耶格
function gselegacy_DiffIcon(row)
	row = tonumber(row) or 1
	if row >= 8 and row <= 10 then
		return row - 8
	end
	if row > 7 then
		return 6
	end
	if row < 1 then
		return 0
	end
	return row - 1
end

-- CHARGEN_DIFFICULTY 接受角色：第 8/9/10 行暂存档位 2/3/4 并交给引擎行 7（LoB）
function gselegacy_ChargenDifficulty(cur)
	cur = tonumber(cur) or 3
	local gel = gseGetGel()
	gseDbg("chargen cur=" .. tostring(cur) .. " gel=" .. tostring(gel ~= nil))
	if cur >= 8 then
		local tier = cur - 6
		if tier < 2 then
			tier = 2
		elseif tier > 4 then
			tier = 4
		end
		if gel and type(gel.SetPendingTier) == "function" then
			pcall(gel.SetPendingTier, tier)
		end
		return 7
	elseif cur == 7 then
		if gel and type(gel.SetPendingTier) == "function" then
			pcall(gel.SetPendingTier, 1)
		end
		return 7
	end
	if gel and type(gel.SetPendingTier) == "function" then
		pcall(gel.SetPendingTier, nil)
	end
	return cur
end
