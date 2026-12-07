-- Tooltip.lua: the price on every item tooltip (bags, links, vendors, the
-- auction house), "Auction (3 h ago)  12g 34s", the cheapest variant marked
-- as such, and the price of a full stack with Shift.
--
-- The hook is Shatter's (Tooltip.lua): TooltipDataProcessor.AddTooltipPostCall
-- on Item, which runs after the tooltip's own lines on every rebuild (a
-- rebuild clears the lines first, so they're never added twice). The link
-- comes the way TooltipUtil.GetDisplayedItem reads it: the item's GUID, else
-- the tooltip data's hyperlink, so a variant's own price is found. Forbidden
-- tooltips are left alone.

local ADDON = ...
GlassHouse = GlassHouse or {}
local GH = GlassHouse

local Tooltip = {}
GH.Tooltip = Tooltip

local GOLD = { 1, 0.82, 0 }

-- "12g 34s 5c" with the client's coin icons.
function GH.Money(copper)
    if GetMoneyString then return GetMoneyString(copper, true) end
    local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
    if g > 0 then return string.format("%dg %ds %dc", g, s, c) end
    if s > 0 then return string.format("%ds %dc", s, c) end
    return c .. "c"
end

-- How long ago a server time was: "just now", "12 min ago", "3 h ago", "2 d ago".
function GH.Ago(t)
    local s = math.max(0, GetServerTime() - t)
    if s < 60 then return "just now" end
    if s < 3600 then return math.floor(s / 60) .. " min ago" end
    if s < 2 * 86400 then return math.floor(s / 3600) .. " h ago" end
    return math.floor(s / 86400) .. " d ago"
end

local function linkOf(data)
    if data.guid and C_Item and C_Item.GetItemLinkByGUID then
        local link = C_Item.GetItemLinkByGUID(data.guid)
        if link then return link end
    end
    return data.hyperlink
end

-- The lines for one item tooltip, added to `tooltip`.
function Tooltip.Add(tooltip, data)
    if not (GH.db and GH.db.settings.tooltip) then return end
    if type(data) ~= "table" or (tooltip.IsForbidden and tooltip:IsForbidden()) then return end
    local itemID = tonumber(data.id)
    local item = linkOf(data) or itemID
    if not item then return end
    local copper, seenAt, exact = GH.API.GetPrice(item)
    if not copper then return end
    local label = (exact and "Auction" or "Auction, any variant") .. " (" .. GH.Ago(seenAt) .. ")"
    tooltip:AddDoubleLine(label, GH.Money(copper), GOLD[1], GOLD[2], GOLD[3], 1, 1, 1)
    if itemID and IsShiftKeyDown() then
        local stack = C_Item.GetItemMaxStackSizeByID(itemID)
        if stack and stack > 1 then
            tooltip:AddDoubleLine("  a stack of " .. stack, GH.Money(copper * stack), GOLD[1], GOLD[2], GOLD[3], 1, 1, 1)
        end
    end
end

-- Once, at login. A client without the processor gets no tooltip lines.
local registered = false
function Tooltip.Initialize()
    if registered then return end
    if not (TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType) then
        return
    end
    registered = true
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
        local ok, err = pcall(Tooltip.Add, tooltip, data)
        if not ok and GH.debug then GH.Say("tooltip: " .. tostring(err)) end
    end)
end
