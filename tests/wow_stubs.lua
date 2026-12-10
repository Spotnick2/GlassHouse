-- wow_stubs.lua: Glass House's WoW: Forever mock for Lua 5.1 unit tests.
-- dofile("tests/wow_stubs.lua") FIRST in every test; drive it via the WoW table.
--
-- The mechanics are WowTestKit's core (tests/kit.lua loads the commit and the
-- build tests/kit.pin names): strict globals, secrets, events checked against
-- the build, widgets that record every method called, print with the
-- stray-"|" check, timers, hooksecurefunc, fire / fireAllRegistered / tick,
-- check / eq / done. Its README is the reference. This file adds the client
-- APIs Glass House touches. Before stubbing a global, confirm it is in the API
-- dump (References\Forever\api, the highest build).

dofile("tests/kit.lua")

-- What the addon's metadata answers (the deployed copy says "dev").
WoW.addonVersion = "dev"

C_AddOns = {
    GetAddOnMetadata = function(name, field)
        if name == "GlassHouse" and field == "Version" then return WoW.addonVersion end
        return nil
    end,
}

-- FrameXML's slash command table (ChatFrame), filled by the addon.
SlashCmdList = {}

-- The character (dump: UnitName, UnitFactionGroup, C_GameRules.IsGameRuleActive).
WoW.player = { name = "Karuzo Morphisto", faction = "Horde" }
WoW.rules = { [10] = false, [214] = false, [213] = false }      -- Hardcore, RP, PvP
function UnitName(unit) if unit == "player" then return WoW.player.name end end
function UnitFactionGroup(unit) if unit == "player" then return WoW.player.faction, WoW.player.faction end end
-- The auctioneer the window opened at (dump: UnitGUID): an Orgrimmar one unless a test says otherwise.
function WoW.npcAt(id) WoW.npcGUID = id and ("Creature-0-3110-0-1-" .. id .. "-00004E1A2B") or nil end
WoW.npcAt(8673)
function UnitGUID(unit) if unit == "npc" then return WoW.npcGUID end end
C_GameRules = { IsGameRuleActive = function(id) return WoW.rules[id] end }
Enum = { GameRule = { HardcoreRuleset = 10, RPRuleset = 214, PvPRuleset = 213 }, TooltipDataType = { Item = 0 } }

-- Server time (dump: GetServerTime) moves with time().
function GetServerTime() return time() end
-- WowTestKit #142: the date global (Forever's os.date), on the kit's clock.
function date(fmt, t) return os.date(fmt, t or time()) end
-- debugprofilestop: each read is WoW.profileStep ms later (0.01: a 2 ms budget is 200 reads).
WoW.profileMs, WoW.profileStep = 0, 0.01
function debugprofilestop() WoW.profileMs = WoW.profileMs + WoW.profileStep; return WoW.profileMs end
function IsShiftKeyDown() return WoW.shift == true end
WoW.addonKB = 2048
function UpdateAddOnMemoryUsage() end
function GetAddOnMemoryUsage(name) return name == "GlassHouse" and WoW.addonKB or 0 end
function geterrorhandler() return function(err) WoW.errors[#WoW.errors + 1] = err end end
WoW.errors = {}
-- FrameXML's FormattingUtil (no coin icons here).
function GetMoneyString(copper)
    local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
    return string.format("%dg %ds %dc", g, s, c)
end

-- Items (dump: C_Item.GetItemInfoInstant's 7th return is classID;
-- GetItemLinkByGUID; GetItemMaxStackSizeByID). WoW.items[itemID] = { class, stack }.
WoW.items = {}
C_Item = {
    GetItemInfoInstant = function(id)
        local it = WoW.items[id]
        if not it then return nil end
        return id, "Type", "Sub", "", 134, it.class, 0
    end,
    GetItemLinkByGUID = function(guid) return WoW.guidLinks and WoW.guidLinks[guid] end,
    GetItemMaxStackSizeByID = function(id) local it = WoW.items[id]; return it and it.stack end,
    -- sellPrice is the 11th return (dump); nil until the item is cached (WoW.items[id].sell).
    -- Its argument is an itemID, a name or a link (ItemInfo, dump): a link reads its itemID.
    GetItemInfo = function(id)
        if type(id) == "string" then id = tonumber(id:match("item:(%d+)") or id) end
        local it = WoW.items[id]
        if not it then return nil end
        return "Thing", nil, 1, 1, 1, "Type", "Sub", it.stack or 1, "", 134, it.sell
    end,
}

-- The auction house's full scan: WoW.ah.rows = { { id, count, buyout, link }, ... };
-- GetReplicateItemInfo's 18 returns (count 3, buyout 10, itemID 17, hasAllInfo 18).
WoW.ah = { rows = {}, live = false, calls = 0 }
C_AuctionHouse = {
    ReplicateItems = function() WoW.ah.calls = WoW.ah.calls + 1 end,
    GetNumReplicateItems = function() return WoW.ah.live and #WoW.ah.rows or 0 end,
    GetReplicateItemInfo = function(i)
        local r = WoW.ah.live and WoW.ah.rows[i + 1]
        if not r then return end
        return "Thing", 134, r.count, 2, true, 1, 0, 0, 0, r.buyout, 0, false, nil, nil, nil, 0, r.id, r.all ~= false
    end,
    GetReplicateItemLink = function(i) local r = WoW.ah.live and WoW.ah.rows[i + 1]; return r and r.link end,
}

-- An item link: "item:<id>:" then 11 fields, the bonus count and the IDs.
function WoW.link(id, bonus)
    local f = { tostring(id) }
    for i = 2, 12 do f[i] = "" end
    f[13] = tostring(#(bonus or {}))
    for _, b in ipairs(bonus or {}) do f[#f + 1] = tostring(b) end
    f[#f + 1] = "1:28:2"   -- the modifier links carry (run #939), not a bonus ID
    return "|cff1eff00|Hitem:" .. table.concat(f, ":") .. "|h[Thing]|h|r"
end

-- The tooltip hook (FrameXML's TooltipDataProcessor): the post calls kept, so a
-- test runs them on a tooltip it made.
WoW.tooltipPostCalls = {}
TooltipDataProcessor = {
    AddTooltipPostCall = function(kind, fn)
        WoW.tooltipPostCalls[kind] = WoW.tooltipPostCalls[kind] or {}
        table.insert(WoW.tooltipPostCalls[kind], fn)
    end,
}
GameTooltip = CreateFrame("GameTooltip", "GameTooltip", UIParent)

-- Blizzard's settings window (Blizzard_Settings_Shared): a canvas category,
-- and the category last opened.
Settings = {
    RegisterCanvasLayoutCategory = function(panel, name)
        return { panel = panel, name = name, GetID = function() return name end }
    end,
    RegisterAddOnCategory = function(category) WoW.addonCategory = category end,
    OpenToCategory = function(id) WoW.openedCategory = id end,
}

-- The WowStyle1 dropdown (Blizzard_Menu/Mainline/MenuTemplates.xml:3, mixin
-- DropdownButtonMixin in Blizzard_Menu/DropdownButton.lua): SetupMenu keeps
-- the generator, GenerateMenu runs it again (its text follows the selection).
Kit.allowMethods({
    ["Button:SetupMenu"] = "DropdownButtonMixin:SetupMenu, Blizzard_Menu/DropdownButton.lua:237",
    ["Button:GenerateMenu"] = "DropdownButtonMixin:GenerateMenu, Blizzard_Menu/DropdownButton.lua:255",
    ["Button:SetTooltip"] = "DropdownSelectionTextMixin:SetTooltip, Blizzard_Menu/MenuTemplates.lua:887",
})
WoW.templates.WowStyle1DropdownTemplate = function(w)
    function w:SetupMenu(generator) self._setupMenu = generator end
    function w:SetTooltip(fn) self._tooltipFunc = fn end
    function w:GenerateMenu() self._generated = (self._generated or 0) + 1 end
end

-- Forever's project constants (measured: WOW_PROJECT_ID 18 since 70205, the
-- porting guide; Blizzard_ProjectConstants/Camelot/ProjectConstants.lua:1).
-- LibAHTab reads them at load.
WOW_PROJECT_ID, WOW_PROJECT_MAINLINE, WOW_PROJECT_CAMELOT = 18, 1, 18

-- The tab functions LibAHTab calls (Blizzard_SharedXML/Mainline/
-- SharedUIPanelTemplates.lua:477, :611, :629): a tab remembers whether it's
-- selected.
function PanelTemplates_TabResize(tab) tab._resized = true end
function PanelTemplates_SelectTab(tab) tab._selected = true end
function PanelTemplates_DeselectTab(tab) tab._selected = false end
WoW.templates.AuctionHouseFrameDisplayModeTabTemplate = function() end
Kit.allowMethods({
    ["Frame:SetDisplayMode"] = "AuctionHouseFrameMixin:SetDisplayMode, Blizzard_AuctionHouseUI/Shared/Blizzard_AuctionHouseFrame.lua:541",
    ["Frame:SetTitle"] = "TitledPanelMixin:SetTitle (PortraitFrameTemplate), Blizzard_SharedXML/PortraitFrame.lua:12",
})

-- The auction house window, as much of it as Glass House and LibAHTab use:
-- the gold's border, Blizzard's three tabs, the display mode and the title.
-- Its own tabs' clicks are AuctionHouseFrame:SetDisplayMode(mode), which
-- LibAHTab hooks to hide its tabs' frames.
function WoW.auctionHouse()
    local ah = CreateFrame("Frame", "AuctionHouseFrame", UIParent)
    AuctionHouseFrame = ah
    ah.MoneyFrameBorder = CreateFrame("Frame", nil, ah)
    ah.Tabs = {}
    for i = 1, 3 do
        ah.Tabs[i] = CreateFrame("Button", nil, ah)
        ah.Tabs[i]:SetPoint("BOTTOMLEFT", ah, "BOTTOMLEFT", 80 * i, 0)
    end
    function ah:SetDisplayMode(mode) self.displayMode = mode end
    function ah:SetTitle(title) self.title = title end
    return ah
end

-- WowTestKit #145: on the client, SetOwner drops the tooltip's points unless
-- the anchor is ANCHOR_PRESERVE (a preview anchored before it never showed in
-- game, GlassHouse#28); the kit keeps them.
do
    local kitSetOwner = WoW.Methods.SetOwner
    WoW.Methods.SetOwner = function(tt, owner, anchor, ...)
        kitSetOwner(tt, owner, anchor, ...)
        if anchor ~= "ANCHOR_PRESERVE" then WoW.Methods.ClearAllPoints(tt) end
    end
end

-- WowTestKit #146: a tooltip's lines as the client's font strings, and
-- OnTooltipCleared. A named tooltip's line n is the font string
-- <name>TextLeft<n> (GameTooltipTemplate makes them; Blizzard's code reads them
-- by that name), the first in GameTooltipHeaderText, the others in
-- GameTooltipText. The next content reuses them with whatever font they were
-- given: whether the client's AddLine resets it is unmeasured, and the stub
-- keeps it, the worse case. ClearLines and SetOwner fire OnTooltipCleared, as
-- the client does before new content (GameTooltip.xml clears its money frames
-- there; read, not measured). CreateFont makes a font object; GameTooltipText
-- and GameTooltipHeaderText are FrameXML's (12 and 14 here).
local function fontObject(name, size)
    local f = { _font = { "Fonts\\FRIZQT__.TTF", size, "" } }
    function f:SetFont(file, sz, flags) self._font = { file, sz, flags }; return true end
    function f:GetFont() return self._font[1], self._font[2], self._font[3] end
    function f:GetName() return name end
    if name then _G[name] = f end
    return f
end
function CreateFont(name) return fontObject(name, 12) end
GameTooltipText = fontObject("GameTooltipText", 12)
GameTooltipHeaderText = fontObject("GameTooltipHeaderText", 14)
do
    local M = WoW.Methods
    local kitAddLine, kitAddDoubleLine, kitClearLines, setOwner = M.AddLine, M.AddDoubleLine, M.ClearLines, M.SetOwner
    local function lineFont(tt)
        local name = tt:GetName()
        if not name then return end
        local n = M.NumLines(tt)
        local key = name .. "TextLeft" .. n
        if rawget(_G, key) == nil then
            tt:CreateFontString(key, "ARTWORK"):SetFontObject(n == 1 and GameTooltipHeaderText or GameTooltipText)
        end
    end
    local function cleared(tt)
        local fn = tt._scripts and tt._scripts.OnTooltipCleared
        if fn then fn(tt) end
    end
    M.AddLine = function(tt, ...) kitAddLine(tt, ...); lineFont(tt) end
    M.AddDoubleLine = function(tt, ...) kitAddDoubleLine(tt, ...); lineFont(tt) end
    M.ClearLines = function(tt) kitClearLines(tt); cleared(tt) end
    M.SetOwner = function(tt, ...) setOwner(tt, ...); cleared(tt) end
end

-- Large numbers with the client's separator (Blizzard_SharedXML/FormattingUtil.lua:41,
-- LARGE_NUMBER_SEPERATOR "," on an English client): 35801 -> "35,801".
LARGE_NUMBER_SEPERATOR = ","
function FormatLargeNumber(amount)
    local s = tostring(amount)
    local out = ""
    for i = 4, #s, 3 do out = LARGE_NUMBER_SEPERATOR .. s:sub(-(i - 1), -(i - 3)) .. out end
    return s:sub(1, (#s % 3 == 0) and 3 or (#s % 3)) .. out
end

-- LibStub reads as nil until another addon loads it (LibForeverRecipes comes that way).
Kit.strict({ GlassHouse = true, GlassHouseDB = true, GlassHouseProbeDB = true, Auctionator = true,
    AuctionHouseFrame = true, LibStub = true })
