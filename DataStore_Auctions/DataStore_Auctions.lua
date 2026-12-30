--[[	*** DataStore_Auctions ***
Written by : Thaoky, EU-Marécages de Zangar
July 15th, 2009
--]]
if not DataStore then return end

local addonName = "DataStore_Auctions"

_G[addonName] = LibStub("AceAddon-3.0"):NewAddon(addonName, "AceConsole-3.0", "AceEvent-3.0", "AceTimer-3.0")

local addon = _G[addonName]

local THIS_ACCOUNT = "Default"
local frame = CreateFrame("Frame")

local AddonDB_Defaults = {
	global = {
		Options = {
			AutoClearExpiredItems = 1,		-- Automatically clear expired auctions and bids
		},
		Characters = {
			['*'] = {				-- ["Account.Realm.Name"] 
				Auctions = {},
				Bids = {},
				lastUpdate = nil,				-- last time the AH was checked for this char
				lastVisitDate = nil,			-- in YYYY MM DD  hh:mm, for external apps
			}
		}
	}
}

local function GetOption(option)
	return addon.db.global.Options[option]
end


-- ** Mixins **
local function _GetNumAuctions(character)
	return #character.Auctions
end

local function _GetNumBids(character)
	return #character.Bids
end

local function _GetAuctionHouseItemInfo(character, list, index)
	if list == "Auctions" or list == "Bids" then
		local item = character[list][index]
		if not item then return end
		local isGoblin, itemID, count, name, price1, price2, timeLeft = strsplit("|", item)
		isGoblin = tonumber(isGoblin)
		isGoblin = (isGoblin == 1) and true or nil
		return isGoblin, tonumber(itemID), tonumber(count), name, tonumber(price1), tonumber(price2), tonumber(timeLeft)
	end
end

local function _GetAuctionHouseLastVisit(character)
	return character.lastUpdate or 0
end

local function _GetAuctionHouseItemCount(character, searchedID)
	local count = 0
	for k, v in pairs (character.Auctions) do
		local _, id, itemCount = strsplit("|", v)
		if id and (tonumber(id) == searchedID) then 
			itemCount = tonumber(itemCount) or 1
			count = count + itemCount
		end 
	end
	return count
end

local function _ClearAuctionEntries(character, AHType, AHZone)
	-- this function clears the "auctions" or "bids" of a specific AH (faction or goblin)
	-- AHType = "Auctions" or "Bids" (the name of the table in the DB)
	-- AHZone = 0 for player faction, or 1 for goblin
	local ah = character[AHType]
	
	for i = #ah, 1, -1 do			-- parse backwards to avoid messing up the index
		local faction = strsplit("|", ah[i])
		if faction then
			if tonumber(faction) == AHZone then
				table.remove(ah, i)
			end
		end
	end
end

local PublicMethods = {
	GetNumAuctions = _GetNumAuctions,
	GetNumBids = _GetNumBids,
	GetAuctionHouseItemInfo = _GetAuctionHouseItemInfo,
	GetAuctionHouseLastVisit = _GetAuctionHouseLastVisit,
	GetAuctionHouseItemCount = _GetAuctionHouseItemCount,
	ClearAuctionEntries = _ClearAuctionEntries,
}

-- maximum time left in seconds per auction type : [1] = max 30 minutes, [2] = 2 hours, [3] = 12 hours, [4] = more than 12, but max 48 hours
-- info : http://www.wowwiki.com/API_GetAuctionItemTimeLeft
local maxTimeLeft = { 30*60, 2*60*60, 12*60*60, 48*60*60 }

local function CheckExpiries()
	local AHTypes = { "Auctions", "Bids" }
	local timeLeft, diff
	
	for key, character in pairs(addon.db.global.Characters) do
		for _, ahType in pairs(AHTypes) do					-- browse both auctions & bids
			for index = #character[ahType], 1, -1 do		-- from last to first, to make sure table.remove does not screw up indexes.
				timeLeft = select(7, _GetAuctionHouseItemInfo(character, ahType, index))
				if not timeLeft or (timeLeft < 1) or (timeLeft > 4) then
					timeLeft = 4	-- timeLeft is supposed to always be between 1 and 4, if it's not in this range, set it to the longest value (4 = more than 12 hours)
				end

				diff = time() - (character.lastUpdate or time())
				if diff > maxTimeLeft[timeLeft] then	-- has expired
					table.remove(character[ahType], index)
				end
			end
		end
	end
end

function addon:OnInitialize()
	addon.db = LibStub("AceDB-3.0"):New(addonName .. "DB", AddonDB_Defaults)

	DataStore:RegisterModule(addonName, addon, PublicMethods)
	DataStore:SetCharacterBasedMethod("GetNumAuctions")
	DataStore:SetCharacterBasedMethod("GetNumBids")
	DataStore:SetCharacterBasedMethod("GetAuctionHouseItemInfo")
	DataStore:SetCharacterBasedMethod("GetAuctionHouseLastVisit")
	DataStore:SetCharacterBasedMethod("GetAuctionHouseItemCount")
	DataStore:SetCharacterBasedMethod("ClearAuctionEntries")
	addon:SetupOptions()
end

local function WatchAuctionLists()
	frame:RegisterCustomEvent("OWNED_AUCTIONS_UPDATED")
	frame:RegisterCustomEvent("BIDS_UPDATED")
end

function addon:OnEnable()
	if frame.RegisterCustomEvent then
		frame:RegisterCustomEvent("AUCTION_HOUSE_SHOW")
		frame:RegisterCustomEvent("AUCTION_HOUSE_CLOSED")
		if AuctionHouseFrame and AuctionHouseFrame:IsShown() then WatchAuctionLists() end
	end
	
	if GetOption("AutoClearExpiredItems") == 1 then
		addon:ScheduleTimer(CheckExpiries, 3)	-- check AH expiries 3 seconds later, to decrease the load at startup
	end
end

function addon:OnDisable()
	if frame.UnregisterCustomEvent then
		frame:UnregisterCustomEvent("AUCTION_HOUSE_SHOW")
		frame:UnregisterCustomEvent("AUCTION_HOUSE_CLOSED")
		frame:UnregisterCustomEvent("OWNED_AUCTIONS_UPDATED")
		frame:UnregisterCustomEvent("BIDS_UPDATED")
	end
end

local function ScanList(list, hasFullResults, getCount, getInfo)
	if not hasFullResults or not hasFullResults() then return end
	local total = getCount()
	if type(total) ~= "number" or total < 0 or total % 1 ~= 0 then return end
	local faction = GetZonePVPInfo()
	local zone = (faction == "friendly" or faction == "sanctuary") and 0 or 1
	local snapshot = {}
	for i = 1, total do
		local info = getInfo(i)
		if type(info) ~= "table" or type(info.itemKey) ~= "table" then return end
		local id, duration = info.itemKey.itemID, info.timeLeft or 3
		if type(id) ~= "number" or id <= 0 or type(info.quantity) ~= "number" or info.quantity < 1
			or type(duration) ~= "number" or duration < 0 or duration > 3 or duration % 1 ~= 0
			or (info.bidder and type(info.bidder) ~= "string")
			or (info.bidAmount and type(info.bidAmount) ~= "number")
			or (info.buyoutAmount and type(info.buyoutAmount) ~= "number") then return end
		snapshot[i] = format("%s|%s|%s|%s|%s|%s|%s", zone, id, info.quantity, info.bidder or "",
			info.bidAmount or 0, (info.buyoutAmount or 0) * info.quantity, duration + 1)
	end
	if not hasFullResults() or getCount() ~= total then return end

	local data = addon.ThisCharacter
	_ClearAuctionEntries(data, list, zone)
	local target = data[list]
	for _, entry in ipairs(snapshot) do target[#target + 1] = entry end
	data.lastUpdate = time()
	data.lastVisitDate = date("%Y/%m/%d %H:%M")
	addon:SendMessage("DATASTORE_AUCTIONS_UPDATED")
end

frame:SetScript("OnEvent", function(self, event)
	if event == "AUCTION_HOUSE_SHOW" then
		WatchAuctionLists()
	elseif event == "AUCTION_HOUSE_CLOSED" then
		self:UnregisterCustomEvent("OWNED_AUCTIONS_UPDATED")
		self:UnregisterCustomEvent("BIDS_UPDATED")
	elseif event == "OWNED_AUCTIONS_UPDATED" then
		ScanList("Auctions", C_AuctionHouse.HasFullOwnedAuctionResults, C_AuctionHouse.GetNumOwnedAuctions, C_AuctionHouse.GetOwnedAuctionInfo)
	elseif event == "BIDS_UPDATED" then
		ScanList("Bids", C_AuctionHouse.HasFullBidResults, C_AuctionHouse.GetNumBids, C_AuctionHouse.GetBidInfo)
	end
end)
