-- gsExpandedLegacy UI 辅助单测（纯 Lua 模拟 UI 环境，不依赖游戏）
-- 用法：lua52 scripts\test_ui.lua  /  python tools\luajit_run.py scripts\test_ui.lua

local ROOT = "gsExpandedLegacy/lua/"

local function expect(name, got, want)
	if got ~= want then
		error(string.format("FAIL %s: got %s want %s", name, tostring(got), tostring(want)), 2)
	end
end

local baseZh = {
	DIFFICULTY_LABEL_EASY = "简单",
	DIFFICULTY_LABEL_NORMAL = "普通",
	DIFFICULTY_LABEL_CORERULES = "核心规则",
	DIFFICULTY_LABEL_HARD = "困难",
	DIFFICULTY_LABEL_INSANE = "疯狂",
	DIFFICULTY_LABEL_LEGACYOFBHAAL = "巴尔遗产",
	MULTIPLAYER_DIFFICULTY_LABEL = "难度：",
}
local baseEn = {
	DIFFICULTY_LABEL_EASY = "Easy",
	DIFFICULTY_LABEL_NORMAL = "Normal",
	DIFFICULTY_LABEL_CORERULES = "Core Rules",
	DIFFICULTY_LABEL_HARD = "Hard",
	DIFFICULTY_LABEL_INSANE = "Insane",
	DIFFICULTY_LABEL_LEGACYOFBHAAL = "LEGACY OF BHAAL",
	MULTIPLAYER_DIFFICULTY_LABEL = "Difficulty:",
}

local function resetEnv(lang, base)
	uiTranslationFile = lang
	uiStrings = {}
	for k, v in pairs(base) do
		uiStrings[k] = v
	end
	getUiString = function(k)
		return uiStrings[k] or ""
	end
	t = getUiString

	fakeTier = 0
	fakeInGame = true
	fakePending = nil
	setTierCalls = {}
	pendingCalls = {}
	changeCalls = {}

	gsExpandedLegacy = {
		pendingTier = nil,
		GetTier = function() return fakeTier end,
		IsInGame = function() return fakeInGame end,
		SetTier = function(v)
			setTierCalls[#setTierCalls + 1] = v
		end,
		SetPendingTier = function(v)
			if v == nil then
				pendingCalls[#pendingCalls + 1] = "nil"
			else
				pendingCalls[#pendingCalls + 1] = v
			end
		end,
	}
	Infinity_ChangeOption = function(opt, val, panel)
		changeCalls[#changeCalls + 1] = { opt, val, panel }
	end
	dofile(ROOT .. "GSE_UIL.LUA")
end

-- 1) 中文标签
resetEnv("zh_cn", baseZh)
expect("zh0", getDifficulty(0), "简单")
expect("zh4", getDifficulty(4), "疯狂")
expect("zh5", getDifficulty(5), "难度： 巴尔遗产")
expect("zh6", getDifficulty(6), "难度： 班恩的遗产")
expect("zh7", getDifficulty(7), "难度： 米尔寇的遗产")
expect("zh8", getDifficulty(8), "难度： 耶格的遗产")

-- 2) OPTIONS_GAMEPLAY 打开：按存档档位映射滑条位置
expect("open normal", gselegacy_DifficultyOpen(3), 3)
fakeTier = 1
expect("open tier1", gselegacy_DifficultyOpen(5), 5)
fakeTier = 2
expect("open tier2", gselegacy_DifficultyOpen(5), 6)
fakeTier = 3
expect("open tier3", gselegacy_DifficultyOpen(5), 7)
fakeTier = 4
expect("open tier4", gselegacy_DifficultyOpen(5), 8)
fakeTier = 0
expect("open no tier", gselegacy_DifficultyOpen(5), 5)

-- 3) OPTIONS_GAMEPLAY 完成
resetEnv("zh_cn", baseZh)
gselegacy_DifficultyDone(3, 8)
expect("done normal opt", changeCalls[1][1], 12)
expect("done normal val", changeCalls[1][2], 4)
expect("done normal panel", changeCalls[1][3], 8)
expect("done normal no setTier", #setTierCalls, 0)
for pos = 5, 8 do
	changeCalls = {}
	setTierCalls = {}
	gselegacy_DifficultyDone(pos, 8)
	expect("done pos" .. pos .. " val", changeCalls[1][2], 6)
	expect("done pos" .. pos .. " opt", changeCalls[1][1], 12)
	expect("done pos" .. pos .. " tier", setTierCalls[1], pos - 4)
end
-- 主菜单（未进游戏）不写档位
resetEnv("zh_cn", baseZh)
fakeInGame = false
gselegacy_DifficultyDone(7, 8)
expect("done mainmenu val", changeCalls[1][2], 6)
expect("done mainmenu no setTier", #setTierCalls, 0)

-- 4) CHARGEN_DIFFICULTY 图标 BAM 与帧
resetEnv("zh_cn", baseZh)
expect("icon1", gselegacy_DiffIcon(1), 0)
expect("icon7", gselegacy_DiffIcon(7), 6)
expect("icon8", gselegacy_DiffIcon(8), 0)
expect("icon9", gselegacy_DiffIcon(9), 1)
expect("icon10", gselegacy_DiffIcon(10), 2)
expect("bam1", gselegacy_DiffBam(1), "GUIDIFFS")
expect("bam7", gselegacy_DiffBam(7), "GUIDIFFS")
expect("bam8", gselegacy_DiffBam(8), "GSELEGDF")
expect("bam9", gselegacy_DiffBam(9), "GSELEGDF")
expect("bam10", gselegacy_DiffBam(10), "GSELEGDF")

-- 5) CHARGEN_DIFFICULTY 接受角色
expect("chg normal", gselegacy_ChargenDifficulty(4), 4)
expect("chg normal pending", pendingCalls[#pendingCalls], "nil")
expect("chg lob", gselegacy_ChargenDifficulty(7), 7)
expect("chg lob pending", pendingCalls[#pendingCalls], 1)
expect("chg tier2", gselegacy_ChargenDifficulty(8), 7)
expect("chg tier2 pending", pendingCalls[#pendingCalls], 2)
expect("chg tier3", gselegacy_ChargenDifficulty(9), 7)
expect("chg tier3 pending", pendingCalls[#pendingCalls], 3)
expect("chg tier4", gselegacy_ChargenDifficulty(10), 7)
expect("chg tier4 pending", pendingCalls[#pendingCalls], 4)

-- 5b) 遗产难度锁定态标签：按存档档位显示正确分支
resetEnv("zh_cn", baseZh)
fakeTier = 0
expect("lock tier0", gselegacy_LockedDifficulty(), "难度： 巴尔遗产")
fakeTier = 1
expect("lock tier1", gselegacy_LockedDifficulty(), "难度： 巴尔遗产")
fakeTier = 2
expect("lock tier2", gselegacy_LockedDifficulty(), "难度： 班恩的遗产")
fakeTier = 3
expect("lock tier3", gselegacy_LockedDifficulty(), "难度： 米尔寇的遗产")
fakeTier = 4
expect("lock tier4", gselegacy_LockedDifficulty(), "难度： 耶格的遗产")
-- GAM 全局还没写入时回退 pendingTier
fakeTier = 0
gsExpandedLegacy.pendingTier = 3
expect("lock pending", gselegacy_LockedDifficulty(), "难度： 米尔寇的遗产")
expect("open pending", gselegacy_DifficultyOpen(5), 7)
gsExpandedLegacy.pendingTier = nil

-- 6) 英文标签
resetEnv("en_us", baseEn)
expect("en0", getDifficulty(0), "Easy")
expect("en5", getDifficulty(5), "DIFFICULTY: LEGACY OF BHAAL")
expect("en6", getDifficulty(6), "DIFFICULTY: LEGACY OF BANE")
expect("en7", getDifficulty(7), "DIFFICULTY: LEGACY OF MYRKUL")
expect("en8", getDifficulty(8), "DIFFICULTY: LEGACY OF JERGAL")

-- 7) 语言变量缺失时用字符串探测回退（中文）
local savedLang = uiTranslationFile
resetEnv(nil, baseZh)
expect("probe zh6", getDifficulty(6), "难度： 班恩的遗产")

-- 8) 没有 gsExpandedLegacy（如 mod 主脚本未加载）时不报错
uiStrings = {}
for k, v in pairs(baseZh) do uiStrings[k] = v end
gsExpandedLegacy = nil
expect("nil gel open", gselegacy_DifficultyOpen(5), 5)
expect("nil gel chg", gselegacy_ChargenDifficulty(9), 7)

print("ALL UI TESTS PASSED")
