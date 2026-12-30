--[[	*** DataStore_Talents ***
Written by : Thaoky, EU-Marécages de Zangar
June 23rd, 2009
--]]
if not DataStore then return end

local addonName = "DataStore_Talents"

_G[addonName] = LibStub("AceAddon-3.0"):NewAddon(addonName, "AceConsole-3.0", "AceEvent-3.0")

local addon = _G[addonName]

local THIS_ACCOUNT = "Default"

-- TODO: 
	-- add support for hunter pets' talent trees

local NUM_GLYPH_SLOTS = 6

local AddonDB_Defaults = {
	global = {
		Characters = {
			['*'] = {				-- ["Account.Realm.Name"] 
				lastUpdate = nil,
				ActiveTalents = nil,		-- 1 for primary, 2 for secondary
				Class = nil,				-- englishClass
				PointsSpent = nil,		-- "51,5,15 ...	" 	3 numbers for primary spec, 3 for secondary, comma separated
				TalentTrees = {
					['*'] = {		-- "Fire|2"	= Mage Fire tree, secondary
						['*'] = 0
					}
				},
				Glyphs = {},
			}
		}
	}
}

-- This table saved reference data required to rebuild a talent tree for a class when logged in under another class.
-- The API does not provide that ability, but saving and reusing is fine
local ReferenceDB_Defaults = {
	global = {
		['*'] = {							-- "englishClass" like "MAGE", "DRUID" etc..
			Order = nil,
			Version = nil,					-- build number under which this class ref was saved
			Locale = nil,					-- locale under which this class ref was saved
			Trees = {
				['*'] = {					-- tree name
					icon = nil,
					background = nil,
					talents = {},			-- name, icon, max rank etc..for talent x in this tree
					prereqs = {}			-- prerequisites
				},
			}
		},
	}
}

local TALENT_ICON_PATH = "Interface\\Icons\\"
local BACKGROUND_PATH = "Interface\\TalentFrame\\"

-- *** Utility functions ***
local function GetVersion()
	local _, version = GetBuildInfo()
	return tonumber(version)
end

-- *** Scanning functions ***
local function IconName(path)
	if path and strlower(strsub(path, 1, #TALENT_ICON_PATH)) == strlower(TALENT_ICON_PATH) then
		return strsub(path, #TALENT_ICON_PATH + 1)
	end
	return path or "INV_Misc_QuestionMark"
end

local function IconPath(name)
	name = name or "INV_Misc_QuestionMark"
	return name:find("\\", 1, true) and name or TALENT_ICON_PATH .. name
end

local function ScanTalentReference()

	local level = UnitLevel("player")
	if not level or level < 10 then return end		-- don't scan anything for low level characters

	local _, class = UnitClass("player")		-- we need the englishClass
	local ref = addon.ref.global[class]
	
	if GetNumTalentTabs() == 0 then return end
	
	ref.Version = GetVersion()
	ref.Locale = GetLocale()
	local order = {}									-- order of the talent tabs
	
	-- first talent tree, gather reference + user specific
	for tabNum = 1, GetNumTalentTabs() do
		local talentTabName, icon, _, fileName = GetTalentTabInfo( tabNum, nil, nil, 1 );
		order[tabNum] = talentTabName
		
		local ti = ref.Trees[talentTabName]		-- ti for talent info

		ti.background = fileName
		ti.icon = IconName(icon)
		wipe(ti.talents)
		wipe(ti.prereqs)
			
		for talentNum = 1, GetNumTalents(tabNum) do
			local nameTalent, iconPath, tier, column, _, maximumRank = GetTalentInfo(tabNum, talentNum, nil, nil, 1 )

			iconPath = IconName(iconPath)
			local link = GetTalentLink(tabNum, talentNum)
			local id = link and tonumber(link:match("talent:(%d+)")) or 0

			ti.talents[talentNum] = id .. "|" .. nameTalent .. "|" .. iconPath .. "|" .. tier .. "|" ..  column .. "|" .. maximumRank
			
			local prereqTier, prereqColumn = GetTalentPrereqs(tabNum, talentNum)		-- talent prerequisites
			if prereqTier and prereqColumn then
				ti.prereqs[talentNum] = prereqTier .. "|" .. prereqColumn
			end
		end
	end
	
	-- save the order of talent tabs, this is necessary because the order of talent tabs is not the same as that of spell tabs in all languages/classes
	-- it is fine in enUS, but not in frFR (druid at least did not match)
	ref["Order"] = table.concat(order, ",")
end

local function ScanGlyphs(char, group, source)
	for i = 1, NUM_GLYPH_SLOTS do
		local enabled, glyphType, _, spell, icon = GetGlyphSocketInfo(i, source)
		local link = spell and GetGlyphLink(i, source)
		local glyphID = link and link:match("glyph:%d+:(%d+)")
		local index = (group - 1) * NUM_GLYPH_SLOTS + i
		char.Glyphs[index] = table.concat({ enabled and enabled ~= 0 and 1 or 0, glyphType or 0, spell or "", icon or "", glyphID or 0 }, "|")
	end
end

local function ScanTalents()
	if UnitLevel("player") < 10 or GetNumTalentTabs() == 0 or not C_Talent.IsSpecInfoLoaded() then return end

	local char = addon.ThisCharacter
	local active = C_Talent.GetActiveTalentGroup()
	local viewed = C_Talent.GetLastSecondTalentGroup()
	local count = C_Talent.GetNumTalentGroups()
	if not active or active < 1 or active > count then return end

	local _, class = UnitClass("player")
	local ref = addon.ref.global[class]
	if not ref.Order or ref.Version ~= GetVersion() or ref.Locale ~= GetLocale() then
		ScanTalentReference()
	end

	char.ActiveTalents = active
	char.Class = class
	char.TalentGroupCount = count
	char.ScannedGroups = char.ScannedGroups or {}
	local points = {}
	for group = 1, count do
		local source = group == active and 1 or group == viewed and 2
		local spent = { C_Talent.GetTalentGroupPointSpent(group) }
		for tab = 1, GetNumTalentTabs() do
			if source then
				local tree, _, total = GetTalentTabInfo(tab, false, false, source)
				local ranks = char.TalentTrees[tree .. "|" .. group]
				wipe(ranks)
				for i = 1, GetNumTalents(tab) do
					ranks[i] = select(5, GetTalentInfo(tab, i, false, false, source)) or 0
				end
				spent[tab] = total
			end
			points[#points + 1] = spent[tab] or 0
		end
		if source then
			ScanGlyphs(char, group, source)
			char.ScannedGroups[group] = true
		end
	end
	char.PointsSpent = table.concat(points, ",")
	char.lastUpdate = time()
	addon:SendMessage("DATASTORE_TALENTS_UPDATED")
end

-- ** Mixins **
local function _GetReferenceTable()
	return addon.ref.global
end

local function	_GetClassReference(class)
	assert(type(class) == "string")
	return addon.ref.global[class]
end

local function _GetTreeReference(class, tree)
	assert(type(class) == "string")
	assert(type(tree) == "string")
	return addon.ref.global[class].Trees[tree]
end

local function _IsClassKnown(class)
	class = class or ""	-- if by any chance nil is passed, trap it to make sure the function does not fail, but returns nil anyway
	
	local ref = _GetClassReference(class)
	if ref.Order then		-- if the Order field is not nil, we have data for this class
		return true
	end
end

local function _ImportClassReference(class, data)
	assert(type(class) == "string")
	assert(type(data) == "table")
	
	addon.ref.global[class] = data
end

local function _GetClassTrees(class)
	assert(type(class) == "string")
	
	local ref = _GetClassReference(class)
	local order = ref.Order
	if order then
		return order:gmatch("([^,]+)")
	end
	-- to do, add a return value that does not require validity testing by the caller
end

local function _GetTreeInfo(class, tree)
	local t = _GetTreeReference(class, tree)
	
	if t then
		return IconPath(t.icon), BACKGROUND_PATH .. (t.background or "")
	end
end

local function _GetTreeNameByID(class, id)
	-- returns the name of tree "id" for a given class
	assert(type(class) == "string")
	
	local index = 1
	for name in _GetClassTrees(class) do
		if index == id then
			return name
		end
		index = index + 1
	end
end

local function _GetTalentLink(id, rank, name)
	if not id or id == 0 then return end
	return format("|cff4e96f7|Htalent:%s:%s|h[%s]|h|r", id, (rank-1), name)
end

local function _GetNumTalents(class, tree)
	-- returns the number of talents in a given tree
	local t = _GetTreeReference(class, tree)

	if t then
		return #t.talents
	end
end

local function _GetTalentInfo(class, tree, index)
	local t = _GetTreeReference(class, tree)
	local talentInfo = t.talents[index]
	
	if not talentInfo then return end
	
	local id, name, icon, tier, column, maximumRank	= strsplit("|", talentInfo)
	
	return tonumber(id), name, IconPath(icon), tonumber(tier), tonumber(column), tonumber(maximumRank)
end

local function _GetTalentRank(character, tree, specNum, index)
	return character.TalentTrees[tree .. "|" .. specNum][index]
end

local function _GetActiveTalents(character)
	return character.ActiveTalents
end

local function _GetTalentGroupCount(character)
	return character.TalentGroupCount or 2
end

local function _IsTalentGroupKnown(character, group)
	return not character.ScannedGroups or character.ScannedGroups[group] == true
end

local function _GetNumPointsSpent(character, tree, specNum)
	if not character.Class or not character.PointsSpent then return 0 end
	local index = 1
	for treeName in _GetClassTrees(character.Class) do
		if treeName == tree then
			break
		end
		index = index + 1
	end
	
	if index == 4 then return end				-- = 4 means tree was not found
	
	index = index + ((specNum-1) * 3)
	
	return select(index, strsplit(",", character.PointsSpent)) or 0
end
	
local function _GetTalentPrereqs(class, tree, index)
	local t = _GetTreeReference(class, tree)
	local prereq = t.prereqs[index]
		
	if prereq then
		local prereqTier, prereqColumn = strsplit("|", prereq)
		return tonumber(prereqTier), tonumber(prereqColumn)
	end
end

local function _GetGlyphInfo(character, specNum, index)
	index = ((specNum - 1) * NUM_GLYPH_SLOTS) + index		-- 4th glyph = 4 for spec 1, 10 for spec 2
	local glyph = character.Glyphs[index]
	if glyph then
		local enabled, glyphType, spell, icon, glyphID = strsplit("|", glyph)
		return tonumber(enabled), tonumber(glyphType), tonumber(spell), icon, tonumber(glyphID)	
	end
end
	
local function _GetGlyphLink(id, spell, glyphID)
	if not glyphID or glyphID == 0 then return GetSpellLink(spell) end
	local name = GetSpellInfo(spell) or UNKNOWN
	return format("|cff66bbff|Hglyph:2%s:%s|h[%s]|h|r", id, glyphID, name)
end

local PublicMethods = {
	GetReferenceTable = _GetReferenceTable,
	GetClassReference = _GetClassReference,
	GetTreeReference = _GetTreeReference,
	IsClassKnown = _IsClassKnown,
	ImportClassReference = _ImportClassReference,
	GetClassTrees = _GetClassTrees,
	GetTreeInfo = _GetTreeInfo,
	GetTreeNameByID = _GetTreeNameByID,
	GetTalentLink = _GetTalentLink,
	GetNumTalents = _GetNumTalents,
	GetTalentInfo = _GetTalentInfo,
	GetTalentRank = _GetTalentRank,
	GetActiveTalents = _GetActiveTalents,
	GetTalentGroupCount = _GetTalentGroupCount,
	IsTalentGroupKnown = _IsTalentGroupKnown,
	GetNumPointsSpent = _GetNumPointsSpent,
	GetTalentPrereqs = _GetTalentPrereqs,
	GetGlyphInfo = _GetGlyphInfo,
	GetGlyphLink = _GetGlyphLink,
}

function addon:OnInitialize()
	addon.db = LibStub("AceDB-3.0"):New(addonName .. "DB", AddonDB_Defaults)
	addon.ref = LibStub("AceDB-3.0"):New(addonName .. "RefDB", ReferenceDB_Defaults)

	DataStore:RegisterModule(addonName, addon, PublicMethods)
	DataStore:SetCharacterBasedMethod("GetTalentRank")
	DataStore:SetCharacterBasedMethod("GetActiveTalents")
	DataStore:SetCharacterBasedMethod("GetTalentGroupCount")
	DataStore:SetCharacterBasedMethod("IsTalentGroupKnown")
	DataStore:SetCharacterBasedMethod("GetNumPointsSpent")
	DataStore:SetCharacterBasedMethod("GetGlyphInfo")
end

local talentEvents = CreateFrame("Frame")
talentEvents:SetScript("OnEvent", ScanTalents)

function addon:OnEnable()
	DataStore:RegisterStartupScan(addon, ScanTalents)
	addon:RegisterEvent("PLAYER_TALENT_UPDATE", ScanTalents)
	addon:RegisterEvent("GLYPH_ADDED", ScanTalents)
	addon:RegisterEvent("GLYPH_REMOVED", ScanTalents)
	addon:RegisterEvent("GLYPH_UPDATED", ScanTalents)
	talentEvents:RegisterCustomEvent("PLAYER_TALENT_UPDATE_EX")
	talentEvents:RegisterCustomEvent("PLAYER_TALENT_ACTIVE_GROUP_REFRESH")
end

function addon:OnDisable()
	addon:UnregisterEvent("PLAYER_ALIVE")
	addon:UnregisterEvent("PLAYER_ENTERING_WORLD")
	addon:UnregisterEvent("PLAYER_TALENT_UPDATE")
	addon:UnregisterEvent("GLYPH_ADDED")
	addon:UnregisterEvent("GLYPH_REMOVED")
	addon:UnregisterEvent("GLYPH_UPDATED")
	talentEvents:UnregisterCustomEvent("PLAYER_TALENT_UPDATE_EX")
	talentEvents:UnregisterCustomEvent("PLAYER_TALENT_ACTIVE_GROUP_REFRESH")
end
