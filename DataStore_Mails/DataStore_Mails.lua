--[[	*** DataStore_Mails ***
Written by : Thaoky, EU-Marécages de Zangar
July 16th, 2009
--]]
if not DataStore then return end

local addonName = "DataStore_Mails"

_G[addonName] = LibStub("AceAddon-3.0"):NewAddon(addonName, "AceConsole-3.0", "AceEvent-3.0", "AceComm-3.0", "AceSerializer-3.0", "AceTimer-3.0")

local addon = _G[addonName]

local THIS_ACCOUNT = "Default"
local commPrefix = "DS_Mails"		-- let's keep it a bit shorter than the addon name, this goes on a comm channel, a byte is a byte ffs :p
local MAIL_EXPIRY = 30		-- Mails expire after 30 days

-- Message types
local MSG_SENDMAIL_INIT							= 1
local MSG_SENDMAIL_END							= 2
local MSG_SENDMAIL_ATTACHMENT					= 3
local MSG_SENDMAIL_BODY							= 4

local ICON_COIN = "Interface\\Icons\\INV_Misc_Coin_01"
local ICON_NOTE = "Interface\\Icons\\INV_Misc_Note_01"

local AddonDB_Defaults = {
	global = {
		Options = {
			ScanMailBody = 1,					-- by default, scan the body of a mail (this action marks it as read)
			CheckMailExpiry = 1,				-- check mail expiry or not
			MailWarningThreshold = 5,
			CheckMailExpiryAllAccounts = 1,
			CheckMailExpiryAllRealms = 1,
		},
		Characters = {
			['*'] = {				-- ["Account.Realm.Name"] 
				lastUpdate = nil,		-- last time the mail was checked for this char
				lastVisitDate = nil,			-- in YYYY MM DD  hh:mm, for external apps
				Mails = {
					['*'] = {
						icon = nil,
						link = nil,
						count = nil,
						money = nil,
						lastCheck = 0,		-- last time "THIS" mail was checked (can be different than that of the mailbox)
						text = nil,
						subject = nil,
						sender = nil,
						daysLeft = 0,
						returned = nil,
					}
				},
				MailCache = {				-- same structure as "Mail", but serves as a cache for mails sent by a guildmate, until the mail actually arrives in the real mailbox (1h delay)
					['*'] = {
						icon = nil,
						link = nil,
						count = nil,
						money = nil,
						lastCheck = 0,		-- last time "THIS" mail was checked (can be different than that of the mailbox)
						text = nil,
						subject = nil,
						sender = nil,
						daysLeft = 0,
					}
				},
			}
		}
	}
}

-- *** Utility functions ***
local function GetIDFromLink(link)
	return tonumber(link:match("item:(%d+)"))
end

local function GetOption(option)
	return addon.db.global.Options[option]
end

local function GetMailTable(character, index)
	-- depending on the index passed, returns the right mail entry either from the "Mails" table or the "MailCache" table
	-- The assumption is that the MailCache entries come after the Mails entries
	-- This function is pure utility, and is not made public to client addons
	
	if index <= #character.Mails then
		return character.Mails[index]
	else
		index = index - #character.Mails
		return character.MailCache[index]
	end
end

local function GuildWhisper(player, messageType, ...)
	if not DataStore:AllowsDataExchange() then return end
	if DataStore:IsGuildMemberOnline(player) then
		local serializedData = addon:Serialize(messageType, ...)
		DataStore:SendExchange(commPrefix, serializedData, "WHISPER", player)
	end
end

local pendingMail, mailbox

local function ReadMailAttachments(mailIndex, expected)
	local attachments = {}
	for slot = 1, mailIndex and ATTACHMENTS_MAX_RECEIVE or ATTACHMENTS_MAX_SEND do
		local present, name, icon, count, link
		if mailIndex then
			present = C_Mail.HasInboxItem(mailIndex, slot)
			if present then
				link = GetInboxItemLink(mailIndex, slot)
				name, icon, count = GetInboxItem(mailIndex, slot)
				if link ~= GetInboxItemLink(mailIndex, slot) then return end
			end
		else
			present = C_Mail.HasSendMailItem(slot)
			if present then
				link = GetSendMailItemLink(slot)
				name, icon, count = GetSendMailItem(slot)
			end
		end
		if present then
			if not name or name == "" or not icon or not count or count < 1 or not link or link == "" then return end
			attachments[#attachments + 1] = { icon = icon, link = link, count = count }
		end
	end
	if mailIndex and #attachments ~= (expected or 0) then return end
	return attachments
end

local function SendGuildMail(recipient, subject, body, money, attachments)
	if money == 0 and body == "" and #attachments == 0 then return end
	local player = DataStore:GetNameOfMain(recipient)
	if not player then return end
		
	-- this mail is sent to "player", but is for alt  "recipient"
	GuildWhisper(player, MSG_SENDMAIL_INIT, recipient)
	if attachments then
		for _, attachment in pairs(attachments) do
			GuildWhisper(player, MSG_SENDMAIL_ATTACHMENT, attachment.icon, attachment.link, attachment.count)
		end
	end
		
	-- .. then save the mail itself + gold if any
	if (money > 0) or (strlen(body) > 0) then
		GuildWhisper(player, MSG_SENDMAIL_BODY, subject, body, money)
	end
	GuildWhisper(player, MSG_SENDMAIL_END)
end

-- *** Scanning functions ***
local function ScanMailbox(session)
	if C_Mail.IsCommandPending() then return end
	local character = addon.ThisCharacter
	local numItems, totalItems = GetInboxNumItems()
	if not numItems or (totalItems and numItems < totalItems and (numItems == 0 or totalItems <= (MAX_INBOX_SIZE or 50))) then return end
	local snapshot = {}
	local scanned = time()
	for i = 1, numItems do
		local _, stationaryIcon, mailSender, mailSubject, mailMoney, _, days, numAttachments, wasRead, wasReturned = GetInboxHeaderInfo(i)
		if not days or not mailMoney then return end
		local attachments = ReadMailAttachments(i, numAttachments)
		if not attachments then
			session.waitingItem = true
			return
		end
		local _, _, sender, subject, money, _, _, count, read, returned = GetInboxHeaderInfo(i)
		if sender ~= mailSender or subject ~= mailSubject or money ~= mailMoney
			or count ~= numAttachments or read ~= wasRead or returned ~= wasReturned then return end
		for _, item in ipairs(attachments) do
			item.sender = mailSender
			item.lastCheck = scanned
			item.daysLeft = days
			item.returned = wasReturned
			snapshot[#snapshot + 1] = item
		end

		local inboxText
		if GetOption("ScanMailBody") == 1 and wasRead and mailSender ~= UnitName("player") then
			inboxText = GetInboxText(i)					-- this marks the mail as read
		end
		
		if (mailMoney > 0) or inboxText then			-- if there's money or text .. save the entry
			local mailIcon
			if mailMoney > 0 then
				mailIcon = ICON_COIN
			else
				mailIcon = stationaryIcon
			end
			table.insert(snapshot, {
				icon = mailIcon,
				money = mailMoney,
				text = inboxText,
				subject = mailSubject,
				sender = mailSender,
				lastCheck = scanned,
				daysLeft = days,
				returned = wasReturned,
			} )
		end
	end
	
	local current, total = GetInboxNumItems()
	if mailbox ~= session or session.changed or current ~= numItems or total ~= totalItems
		or C_Mail.IsCommandPending() then return end
	table.sort(snapshot, function(a, b) return a.daysLeft < b.daysLeft end)
	wipe(character.Mails)
	for i, entry in ipairs(snapshot) do character.Mails[i] = entry end
	character.lastUpdate = scanned
	local cache = character.MailCache
	for i = #cache, 1, -1 do
		if cache[i].lastCheck and scanned - cache[i].lastCheck > 3600 then
			table.remove(cache, i)
		end
	end
	return true
end


-- *** Event Handlers ***
local OnMailInboxUpdate

local function RetryMailbox(reset)
	local session = mailbox
	if not session or not session.pending or session.timer then return end
	if reset then session.retries = 0 end
	if session.retries >= 4 then return end
	session.retries = session.retries + 1
	session.timer = C_Timer.NewTimer(0.25, function()
		session.timer = nil
		if mailbox == session and session.pending then OnMailInboxUpdate() end
	end)
end

OnMailInboxUpdate = function(event)
	local session = mailbox
	if not session or (event == "BAG_UPDATE" and not session.pending) then return end
	if session.scanning then
		session.changed = true
		return
	end
	if event == "MAIL_INBOX_UPDATE" then session.retries = 0 end
	session.scanning, session.changed, session.waitingItem = true, nil, nil
	session.pending = not ScanMailbox(session)
	session.scanning = nil
	if mailbox ~= session then return end
	if session.pending then
		RetryMailbox()
	else
		addon:SendMessage("DATASTORE_MAILS_UPDATED", DataStore:GetCharacter())
	end
end

local function StopMailbox()
	if mailbox and mailbox.timer then mailbox.timer:Cancel() end
	mailbox, pendingMail, addon.isOpen = nil, nil, nil
	if addon.Attachments then wipe(addon.Attachments) end
	addon:UnregisterEvent("GET_ITEM_INFO_RECEIVED")
end

local function OnMailSendInfoUpdate()
	if not mailbox then return end
	local attachments = ReadMailAttachments()
	mailbox.waitingSend = not attachments
	addon.Attachments = attachments or {}
end

local function OnItemInfoReceived()
	if mailbox and mailbox.waitingSend then OnMailSendInfoUpdate() end
	if mailbox and mailbox.waitingItem then RetryMailbox(true) end
end

local function OnMailClosed()
	StopMailbox()
	addon:UnregisterEvent("MAIL_CLOSED")
	addon:UnregisterEvent("MAIL_INBOX_UPDATE")
	
	local character = addon.ThisCharacter
	character.lastVisitDate = date("%Y/%m/%d %H:%M")
	
	addon:UnregisterEvent("MAIL_SEND_INFO_UPDATE")
end

local function OnMailShow(event)
	-- the event may be triggered multiple times, exit if the mailbox is already open
	if addon.isOpen then return end	
	
	addon:RegisterEvent("MAIL_CLOSED", OnMailClosed)
	addon:RegisterEvent("MAIL_INBOX_UPDATE", OnMailInboxUpdate)
	addon:RegisterEvent("MAIL_SEND_INFO_UPDATE", OnMailSendInfoUpdate)
	addon:RegisterEvent("GET_ITEM_INFO_RECEIVED", OnItemInfoReceived)

	-- create a temporary table to hold the attachments that will be sent, keep it local since the event is rare
	mailbox = { retries = 0 }
	addon.isOpen = true
	OnMailSendInfoUpdate()
	if not event or (GetInboxNumItems() or 0) > 0 then OnMailInboxUpdate("MAIL_INBOX_UPDATE") end
end

-- ** Mixins **
local function _GetMailboxLastVisit(character)
	return character.lastUpdate or 0
end

local function _GetMailItemCount(character, searchedID)
	local count = 0
	for _, v in pairs (character.Mails) do
		local link = v.link
		if link and (GetIDFromLink(link) == searchedID) then
			count = count + (v.count or 1)
		end
	end
	
	for _, v in pairs (character.MailCache) do
		local link = v.link
		if link and (GetIDFromLink(link) == searchedID) then
			count = count + (v.count or 1)
		end
	end
	return count
end

local function _GetMailAttachments()
	return addon.Attachments
end

local function _GetNumMails(character)
	return #character.Mails + #character.MailCache
end

local function _GetMailInfo(character, index)
	local data = GetMailTable(character, index)
	return data.icon, data.count, data.link, data.money, data.text, data.returned
end

local function _GetMailSender(character, index)
	local data = GetMailTable(character, index)
	return data.sender
end

local function _GetMailExpiry(character, index)
	local data = GetMailTable(character, index)

	-- return the mail expiry, expressed in days and in seconds
	local diff = time() - data.lastCheck
	local days = data.daysLeft - (diff / 86400)
	local seconds = (data.daysLeft * 86400) - diff
	
	return days, seconds
end

local function _GetMailSubject(character, index)
	local data = GetMailTable(character, index)
	
	if data.subject then			-- if there's a subject, use it
		return data.subject
	end
	-- otherwise, return the name of the item
	
	local name
	local link = data.link
	if link then
		local id = GetIDFromLink(link)
		if id then name = GetItemInfo(id) end
	end
	return name
end

local function _GetNumExpiredMails(character, threshold)
	local count = 0
	for i = 1, _GetNumMails(character) do
		if _GetMailExpiry(character, i) < threshold then
			count = count + 1
		end
	end
	return count
end

local function _SaveMailToCache(character, mailMoney, mailBody, mailSubject, mailSender)
	local mailIcon = (mailMoney > 0) and ICON_COIN or ICON_NOTE
	
	table.insert(character.MailCache, {
		money = mailMoney,
		icon = mailIcon,
		text = mailBody,
		subject = mailSubject,
		sender = mailSender,
		lastCheck = time(),
		daysLeft = MAIL_EXPIRY,
	} )
end

local function _SaveMailAttachmentToCache(character, mailIcon, mailLink, mailCount, mailSender)
	table.insert(character.MailCache, {
		icon = mailIcon,
		link = mailLink,
		count = mailCount,
		sender = mailSender,
		lastCheck = time(),
		daysLeft = MAIL_EXPIRY,
	} )
end

local function _IsMailBoxOpen()
	return addon.isOpen
end

local PublicMethods = {
	GetMailboxLastVisit = _GetMailboxLastVisit,
	GetMailItemCount = _GetMailItemCount,
	GetMailAttachments = _GetMailAttachments,
	GetNumMails = _GetNumMails,
	GetMailInfo = _GetMailInfo,
	GetMailSender = _GetMailSender,
	GetMailExpiry = _GetMailExpiry,
	GetMailSubject = _GetMailSubject,
	GetNumExpiredMails = _GetNumExpiredMails,
	SaveMailToCache = _SaveMailToCache,
	SaveMailAttachmentToCache = _SaveMailAttachmentToCache,
	IsMailBoxOpen = _IsMailBoxOpen,
}

-- *** Guild Comm ***
local incoming = {}

local function CancelMailExchange()
	wipe(incoming)
	if pendingMail then pendingMail.share = false end
end

local function GetIncoming(sender)
	local transfer = incoming[sender]
	if transfer and GetTime() - transfer.started <= 60 then return transfer end
	incoming[sender] = nil
end

local GuildCommCallbacks = {
	[MSG_SENDMAIL_INIT] = function(sender, recipient)
		incoming[sender] = nil
		if type(recipient) ~= "string" or recipient == "" then return end
		local key = DataStore:GetCharacter(recipient)
		if key then
			incoming[sender] = { key = key, recipient = recipient, started = GetTime(), attachments = {} }
		end
	end,
	[MSG_SENDMAIL_END] = function(sender)
		local transfer = GetIncoming(sender)
		if not transfer then return end
		incoming[sender] = nil
		if not transfer.body and #transfer.attachments == 0 then return end
		if DataStore:GetCharacter(transfer.recipient) ~= transfer.key then return end
		local data = addon.Characters[transfer.key]
		for _, item in ipairs(transfer.attachments) do
			_SaveMailAttachmentToCache(data, item.icon, item.link, item.count, sender)
		end
		if transfer.body then
			_SaveMailToCache(data, transfer.money, transfer.body, transfer.subject, sender)
		end
		data.lastUpdate = data.lastUpdate or 0
		addon:SendMessage("DATASTORE_MAILS_UPDATED", transfer.key)
		addon:SendMessage("DATASTORE_GUILD_MAIL_RECEIVED", sender, transfer.recipient)
	end,
	[MSG_SENDMAIL_ATTACHMENT] = function(sender, icon, link, count)
		local transfer = GetIncoming(sender)
		if not transfer then return end
		local items = transfer.attachments
		if #items >= ATTACHMENTS_MAX_RECEIVE or (type(icon) ~= "string" and type(icon) ~= "number")
			or type(link) ~= "string" or (GetIDFromLink(link) or 0) <= 0
			or type(count) ~= "number" or count < 1 or count % 1 ~= 0 then
			incoming[sender] = nil
			return
		end
		items[#items + 1] = { icon = icon, link = link, count = count }
	end,
	[MSG_SENDMAIL_BODY] = function(sender, subject, body, money)
		local transfer = GetIncoming(sender)
		if not transfer then return end
		if transfer.body or (subject and type(subject) ~= "string") or type(body) ~= "string"
			or type(money) ~= "number" or money < 0 or money % 1 ~= 0 then
			incoming[sender] = nil
			return
		end
		transfer.subject, transfer.body, transfer.money = subject, body, money
	end,
}

local function OnGuildMemberOffline(event, sender)
	if sender then incoming[sender] = nil end
end

local function ReceiveGuildMail(prefix, data, channel, sender)
	if channel ~= "WHISPER" or not sender then return end
	if not DataStore:IsGuildMemberOnline(sender) then
		incoming[sender] = nil
		return
	end
	local handler = DataStore:GetGuildCommHandler()
	handler(prefix, data, channel, sender)
end

local function CheckExpiries()
	local allAccounts = GetOption("CheckMailExpiryAllAccounts")
	local allRealms = GetOption("CheckMailExpiryAllRealms")
	local threshold = GetOption("MailWarningThreshold")
	local expiryFound
	
	local account, realm
	for key, character in pairs(addon.db.global.Characters) do
		account, realm = DataStore:SplitKey(key)
		
		if allAccounts == 1 or ((allAccounts == 0) and (account == THIS_ACCOUNT)) then		-- all accounts, or only current and current was found
			if allRealms == 1 or ((allRealms == 0) and (realm == GetRealmName())) then			-- all realms, or only current and current was found
	
			-- detect return vs delete
				local numExpiredMails = _GetNumExpiredMails(character, threshold)
				if numExpiredMails > 0 then
					expiryFound = true
					addon:SendMessage("DATASTORE_MAIL_EXPIRY", character, key, threshold, numExpiredMails)
				end
			end
		end
	end
	
	if expiryFound then
		-- global expiry message, register this one if your addon just wants to know that at least one mail has expired, and you don't care which.
		addon:SendMessage("DATASTORE_GLOBAL_MAIL_EXPIRY", threshold)
	end
end

function addon:OnInitialize()
	addon.db = LibStub("AceDB-3.0"):New(addonName .. "DB", AddonDB_Defaults)

	DataStore:RegisterModule(addonName, addon, PublicMethods)
	DataStore:SetGuildCommCallbacks(commPrefix, GuildCommCallbacks)
	
	DataStore:SetCharacterBasedMethod("GetMailboxLastVisit")
	DataStore:SetCharacterBasedMethod("GetMailItemCount")
	DataStore:SetCharacterBasedMethod("GetNumMails")
	DataStore:SetCharacterBasedMethod("GetMailInfo")
	DataStore:SetCharacterBasedMethod("GetMailSender")
	DataStore:SetCharacterBasedMethod("GetMailExpiry")
	DataStore:SetCharacterBasedMethod("GetMailSubject")
	DataStore:SetCharacterBasedMethod("GetNumExpiredMails")
	DataStore:SetCharacterBasedMethod("SaveMailToCache")
	DataStore:SetCharacterBasedMethod("SaveMailAttachmentToCache")
	
	addon:SetupOptions()
end

local function OnMailSendSuccess(event)
	RetryMailbox(true)
	local mail = pendingMail
	if not mail or mail.session ~= mailbox or (event == "MAIL_SEND_SUCCESS" and mail.returned) then return end
	pendingMail = nil
	local recipient, subject, body = mail.recipient, mail.subject, mail.body
	for name, key in pairs(DataStore:GetCharacters()) do
		if strlower(name) == strlower(recipient) then
			local character = addon.db.global.Characters[key]
			for _, attachment in ipairs(mail.attachments) do
				table.insert(character.Mails, {
					icon = attachment.icon,
					link = attachment.link,
					count = attachment.count,
					sender = UnitName("player"),
					lastCheck = time(),
					daysLeft = MAIL_EXPIRY,
					returned = mail.returned,
				})
			end
			if mail.money > 0 or body ~= "" then
				table.insert(character.Mails, {
					money = mail.money,
					icon = mail.money > 0 and ICON_COIN or ICON_NOTE,
					text = body,
					subject = subject,
					sender = UnitName("player"),
					lastCheck = time(),
					daysLeft = MAIL_EXPIRY,
					returned = mail.returned,
				})
			end
			character.lastUpdate = time()
			table.sort(character.Mails, function(a, b) return a.daysLeft < b.daysLeft end)
			addon:SendMessage("DATASTORE_MAILS_UPDATED", key)
			return
		end
	end
	if mail.share and DataStore:AllowsDataExchange() then
		SendGuildMail(recipient, subject, mail.returned and "" or body, mail.returned and 0 or mail.money, mail.attachments)
	end
end

local function OnMailFailed()
	RetryMailbox(true)
	pendingMail = nil
end

local function OnMailSuccess()
	if pendingMail and pendingMail.returned then OnMailSendSuccess() else RetryMailbox(true) end
end

function addon:OnEnable()
	addon:RegisterComm(commPrefix, ReceiveGuildMail)
	addon:RegisterMessage("DATASTORE_EXCHANGE_STOPPED", CancelMailExchange)
	addon:RegisterMessage("DATASTORE_GUILD_MEMBER_OFFLINE", OnGuildMemberOffline)
	addon:RegisterEvent("MAIL_SHOW", OnMailShow)
	addon:RegisterEvent("MAIL_SEND_SUCCESS", OnMailSendSuccess)
	addon:RegisterEvent("MAIL_SUCCESS", OnMailSuccess)
	addon:RegisterEvent("MAIL_FAILED", OnMailFailed)
	addon:RegisterEvent("BAG_UPDATE", OnMailInboxUpdate)
	
	if MailFrame and MailFrame:IsShown() then OnMailShow() end
	if GetOption("CheckMailExpiry") == 1 then
		addon:ScheduleTimer(CheckExpiries, 5)
	end
end

function addon:OnDisable()
	CancelMailExchange()
	StopMailbox()
	addon:UnregisterEvent("MAIL_SHOW")
	addon:UnregisterEvent("MAIL_SEND_SUCCESS")
	addon:UnregisterEvent("MAIL_SUCCESS")
	addon:UnregisterEvent("MAIL_FAILED")
	addon:UnregisterEvent("MAIL_CLOSED")
	addon:UnregisterEvent("MAIL_INBOX_UPDATE")
	addon:UnregisterEvent("MAIL_SEND_INFO_UPDATE")
	addon:UnregisterEvent("BAG_UPDATE")
end


-- *** Hooks ***

hooksecurefunc("SendMail", function(recipient, subject, body)
	pendingMail = nil
	if not mailbox or not recipient then return end
	if mailbox.waitingSend then OnMailSendInfoUpdate() end
	if mailbox.waitingSend then return end
	pendingMail = {
		session = mailbox, share = DataStore:AllowsDataExchange(),
		recipient = recipient, subject = subject, body = body or "",
		money = GetSendMailMoney() or 0, attachments = addon.Attachments,
	}
	addon.Attachments = {}
end)

hooksecurefunc("ReturnInboxItem", function(index)
	pendingMail = nil
	if not mailbox then return end
	local _, _, sender, subject, money, _, _, count, wasRead = GetInboxHeaderInfo(index)
	if not sender then return end
	local attachments = ReadMailAttachments(index, count)
	if not attachments then return end
	pendingMail = {
		session = mailbox, share = DataStore:AllowsDataExchange(),
		recipient = sender, subject = subject, money = money or 0, returned = true,
		attachments = attachments,
		body = wasRead and GetOption("ScanMailBody") == 1 and GetInboxText(index) or "",
	}
end)
