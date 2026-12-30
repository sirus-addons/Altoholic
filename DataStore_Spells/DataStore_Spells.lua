--[[	*** DataStore_Spells ***
Written by : Thaoky, EU-Marécages de Zangar
July 6th, 2009
--]]
if not DataStore then return end

local addonName = "DataStore_Spells"

_G[addonName] = LibStub("AceAddon-3.0"):NewAddon(addonName, "AceConsole-3.0", "AceEvent-3.0")

local addon = _G[addonName]

local THIS_ACCOUNT = "Default"

local AddonDB_Defaults = {
	global = {
		Characters = {
			['*'] = {				-- ["Account.Realm.Name"] 
				lastUpdate = nil,
				Spells = {
					['*'] = {		-- "General", "Arcane", "Fire", etc...
						['*'] = nil
					}
				},
			}
		}
	}
}

-- ** Mixins **
local function _GetNumSpells(character, school)
	return #(character.Spells[school] or {})
end
	
local function _GetSpellInfo(character, school, index)
	local entry = character.Spells[school] and character.Spells[school][index]
	if not entry then return end
	local spellID, rank = strsplit("|", entry)
	return tonumber(spellID), rank
end

local function _IsSpellKnown(character, spellID)
	for schoolName, _ in pairs(character.Spells) do
		for i = 1, _GetNumSpells(character, schoolName) do
			local id = _GetSpellInfo(character, schoolName, i)
			if id == spellID then
				return true
			end
		end
	end
end

local PublicMethods = {
	GetNumSpells = _GetNumSpells,
	GetSpellInfo = _GetSpellInfo,
	IsSpellKnown = _IsSpellKnown,
}

function addon:OnInitialize()
	addon.db = LibStub("AceDB-3.0"):New(addonName .. "DB", AddonDB_Defaults)

	DataStore:RegisterModule(addonName, addon, PublicMethods)
	DataStore:SetCharacterBasedMethod("GetNumSpells")
	DataStore:SetCharacterBasedMethod("GetSpellInfo")
	DataStore:SetCharacterBasedMethod("IsSpellKnown")
end
	
local function ScanSpells()
	local spells = {}
	for tab = 1, GetNumSpellTabs() do
		local name, _, offset, count = GetSpellTabInfo(tab)
		if not name or not offset or not count then return end
		local school = spells[name] or {}
		spells[name] = school
		for slot = offset + 1, offset + count do
			local kind, id = GetSpellBookItemInfo(slot, BOOKTYPE_SPELL)
			if kind == "SPELL" and id then
				local _, rank = GetSpellBookItemName(slot, BOOKTYPE_SPELL)
				school[#school + 1] = id .. "|" .. (rank or "")
			elseif kind == "FLYOUT" and id then
				local _, _, numSlots, known = GetFlyoutInfo(id)
				if known then
					for i = 1, numSlots do
						local spellID, overrideID, learned = GetFlyoutSlotInfo(id, i)
						if learned and spellID then
							local activeID = overrideID and overrideID > 0 and overrideID or spellID
							local _, rank = GetSpellInfo(activeID)
							school[#school + 1] = activeID .. "|" .. (rank or "")
						end
					end
				end
			end
		end
	end
	if not next(spells) then return end
	local cache = addon.ThisCharacter.Spells
	wipe(cache)
	for name, school in pairs(spells) do
		cache[name] = school
	end
	addon.ThisCharacter.lastUpdate = time()
end

function addon:OnEnable()
	DataStore:RegisterStartupScan(addon, ScanSpells)
	addon:RegisterEvent("SPELLS_CHANGED", ScanSpells)
end

function addon:OnDisable()
	addon:UnregisterEvent("PLAYER_ALIVE")
	addon:UnregisterEvent("PLAYER_ENTERING_WORLD")
	addon:UnregisterEvent("SPELLS_CHANGED")
end
