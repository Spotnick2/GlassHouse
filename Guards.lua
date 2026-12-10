-- Guards.lua: the auction house guards (#15; docs/PLAN.md "Guards", agreed
-- with Codex). Each one is its own switch, on by default:
-- - vendor: posting below what a vendor pays gets a confirmation of ours, a
--   button over Blizzard's Post that a click acknowledges, and a line of figures
--   under it.
-- - overpay: buying over `ratio` times the market value gets a red warning
--   beside the purchase's confirmation: Blizzard's buy dialog or buyout popup,
--   and Auctionator's own (its Shopping tab), when it's loaded. Auctionator's
--   Selling tab already confirms below the vendor price itself.
-- - vendorSale: selling to a vendor what the auction house pays more for: a
--   tooltip line at a merchant, then a notice of the sales seen on the buyback
--   page.
--
-- Taint: Glass House never replaces or calls into Blizzard's flow. It only
-- post-hooks (hooksecurefunc), reads getters and C_ functions, and draws frames
-- of its own, parented to UIParent. A pre-hook or a Click() from addon code would
-- run Blizzard's posting insecure.

local ADDON = ...
GlassHouse = GlassHouse or {}
local GH = GlassHouse

local Guards = {}
GH.Guards = Guards

Guards.DEFAULTS = { vendor = true, overpay = true, overpayRatio = 2, vendorSale = true }
Guards.RATIOS = { 1.5, 2, 3, 5 }
Guards.POLL = 0.1                              -- the backstop's period while the AH is open
Guards.FACTION_CUT, Guards.OTHER_CUT = 0.05, 0.15

local WARN = { 1, 0.3, 0.3 }

--------------------------------------------------------------------------------
-- Settings: GH.db.settings.guards keeps only what was changed.
--------------------------------------------------------------------------------

local DEFAULTS_MT = { __index = Guards.DEFAULTS }
function Guards.UseDefaults(t) return setmetatable(t, DEFAULTS_MT) end

local function settings() return GH.db and GH.db.settings.guards or Guards.DEFAULTS end
function Guards.IsOn(name) return settings()[name] == true end

-- The overpay ratio, one of RATIOS (anything else saved reads as the default).
function Guards.Ratio()
    local r = settings().overpayRatio
    for _, v in ipairs(Guards.RATIOS) do if v == r then return r end end
    return Guards.DEFAULTS.overpayRatio
end

function Guards.Set(name, value)
    local g = GH.db.settings.guards
    if value == Guards.DEFAULTS[name] then g[name] = nil else g[name] = value end
    Guards.Check()
    if GH.Options then GH.Options.Refresh() end
end

--------------------------------------------------------------------------------
-- Reading other code's values: never an error, never a secret value.
--------------------------------------------------------------------------------

local function call(fn, ...)
    if type(fn) ~= "function" then return nil end
    local r = { pcall(fn, ...) }
    if not r[1] then return nil end
    return unpack(r, 2, table.maxn(r))
end

local function method(obj, name, ...)
    if type(obj) ~= "table" then return nil end
    local ok, fn = pcall(function() return obj[name] end)
    if not ok or type(fn) ~= "function" then return nil end
    return call(fn, obj, ...)
end

local function plain(v, kind)
    local secret = rawget(_G, "issecretvalue")
    if secret and secret(v) then return nil end
    if type(v) ~= kind then return nil end
    return v
end
Guards.plain, Guards.method = plain, method

local function visible(f) return method(f, "IsVisible") == true end

-- A vendor's price for one, or nil (0: it can't be sold to one).
function Guards.VendorPrice(item)
    local v = plain(select(11, call(C_Item.GetItemInfo, item)), "number")
    if v and v > 0 then return v end
    return nil
end

-- The auction house's cut where the player stands: 5 % at a faction house,
-- 15 % elsewhere (an unknown auctioneer counts as elsewhere: it warns more).
function Guards.Cut() return GH.Scan.AtFactionHouse() and Guards.FACTION_CUT or Guards.OTHER_CUT end

local ARMOR_WEAPON = { [2] = true, [4] = true }
local function classOf(itemID)
    return plain(select(6, call(C_Item.GetItemInfoInstant, itemID)), "number")
end

-- "1.5", "2".
local function ratioText(r) return (tostring(r):gsub("%.0$", "")) end

-- Our hooks' errors stay ours: a hook never raises into Blizzard's code.
local function safe(fn)
    return function(...)
        local ok, err = pcall(fn, ...)
        if not ok and GH.debug then GH.Say("guards: " .. tostring(err)) end
    end
end

--------------------------------------------------------------------------------
-- Our frames: a warning line (mouse-transparent) and the Post cover.
--------------------------------------------------------------------------------

-- A dark strip with red text, beside a frame of Blizzard's: its strata, a few
-- levels above it. Takes no clicks.
local function newWarning(width)
    local f = CreateFrame("Frame", nil, UIParent)
    f:EnableMouse(false)
    f:SetSize(width, 20)
    local bg = f:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints(f)
    bg:SetColorTexture(0, 0, 0, 0.85)
    local text = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    text:SetPoint("TOPLEFT", f, "TOPLEFT", 6, -4)
    text:SetPoint("TOPRIGHT", f, "TOPRIGHT", -6, -4)
    text:SetJustifyH("CENTER")
    text:SetTextColor(WARN[1], WARN[2], WARN[3])
    f.text = text
    f:Hide()
    return f
end

local function place(f, target, msg)
    f:ClearAllPoints()
    f:SetPoint("TOP", target, "BOTTOM", 0, -2)
    f:SetFrameStrata(target:GetFrameStrata())
    f:SetFrameLevel(target:GetFrameLevel() + 10)
    f.text:SetText(msg)
    f:SetHeight(math.max(20, (f.text:GetStringHeight() or 12) + 8))
    f:Show()
end

--------------------------------------------------------------------------------
-- Posting below the vendor price.
--------------------------------------------------------------------------------

local post = { ack = nil, values = nil, cover = nil, line = nil }
Guards.post = post

local function sellFrames()
    local ah = rawget(_G, "AuctionHouseFrame")
    if type(ah) ~= "table" then return nil end
    return ah.ItemSellFrame, ah.CommoditiesSellFrame
end

-- What a sell frame is about to post, and whether a vendor pays more: { itemID,
-- link, qty, unit, vendor, after, below }, or nil (no item, no price, no
-- vendor price). The lowest the auction can sell for, per item: a commodity's
-- unit price; an item's bid when it has one, else its buyout (GetPrice is per item).
function Guards.PostValues(sf, commodity)
    local loc = method(sf, "GetItem")
    if type(loc) ~= "table" or method(loc, "IsValid") ~= true then return nil end
    local itemID = plain(call(C_Item.GetItemID, loc), "number")
    if not itemID then return nil end
    local link = plain(call(C_Item.GetItemLink, loc), "string")
    local unit, bid, buyout
    if commodity then
        unit = plain(method(sf, "GetUnitPrice"), "number")
    else
        bid, buyout = method(sf, "GetPrice")
        bid, buyout = plain(bid, "number"), plain(buyout, "number")
        unit = bid or buyout
    end
    if not unit or unit <= 0 then return nil end
    local vendor = Guards.VendorPrice(link or itemID)
    if not vendor then return nil end
    local after = math.floor(unit * (1 - Guards.Cut()))
    return { itemID = itemID, link = link, qty = plain(method(sf, "GetQuantity"), "number") or 0, unit = unit,
        bid = bid, buyout = buyout, vendor = vendor, after = after, below = vendor > after }
end

-- What an acknowledgement covers: the item, the quantity and every price
-- posted. An item posts its bid and its buyout, so a buyout-only change asks
-- again too, though the bid stays the threshold (Codex on #32).
local function sameValues(a, b)
    return a ~= nil and b ~= nil and a.itemID == b.itemID and a.link == b.link and a.qty == b.qty and a.unit == b.unit
        and a.bid == b.bid and a.buyout == b.buyout
end

local function postTip(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine("Below the vendor price", 1, 1, 1)
    GameTooltip:AddLine("A vendor pays more for this than the auction would after the auction house's cut. "
        .. "Click to acknowledge, then Post. Glass House asks again if the item, quantity or price changes.",
        nil, nil, nil, true)
    GameTooltip:Show()
end

local function makePostFrames()
    if post.cover then return end
    local b = CreateFrame("Button", nil, UIParent, "UIPanelButtonTemplate")
    b:SetText("|cffff4d4dBelow vendor|r")
    b:SetScript("OnClick", function(self)
        post.ack = post.values
        self:Hide()
        GameTooltip:Hide()
    end)
    b:SetScript("OnEnter", postTip)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    b:Hide()
    post.cover = b
    post.line = newWarning(260)
end

local function hidePost()
    if post.cover then post.cover:Hide(); post.line:Hide() end
end

-- The visible sell frame's values against the vendor; the cover and the line
-- follow. Any change from the acknowledged values asks again.
function Guards.CheckPost()
    local sf, v
    if Guards.IsOn("vendor") then
        local item, commodities = sellFrames()
        if visible(item) then sf, v = item, Guards.PostValues(item, false)
        elseif visible(commodities) then sf, v = commodities, Guards.PostValues(commodities, true) end
    end
    if post.ack and not sameValues(v, post.ack) then post.ack = nil end
    post.values = v
    local button = sf and sf.PostButton
    if not (v and v.below and type(button) == "table") then return hidePost() end
    makePostFrames()
    -- The figures stay visible, acknowledged or not: gamepad navigation clicks
    -- Blizzard's button directly, past the cover.
    place(post.line, button, string.format("A vendor pays %s; this sells for %s after the cut",
        GH.Money(v.vendor), GH.Money(v.after)))
    if post.ack then
        post.cover:Hide()
    else
        local c = post.cover
        c:ClearAllPoints()
        c:SetAllPoints(button)
        -- Its strata, a level above: under Blizzard's own covers (the dialog
        -- overlay at 1000, multisell's at 1500).
        c:SetFrameStrata(button:GetFrameStrata())
        c:SetFrameLevel(button:GetFrameLevel() + 1)
        c:Show()
    end
end

--------------------------------------------------------------------------------
-- Buying over the market value.
--------------------------------------------------------------------------------

local buy = { commodity = nil, item = nil, warning = nil }
Guards.buy = buy

-- The warning for paying `unit` per item, or nil: over ratio * market (the
-- item's market value, its base key), at a faction house.
function Guards.Overpay(item, unit)
    if not (unit and unit > 0) then return nil end
    local market, _, _, seenAt = GH.API.GetMarket(item)
    if not (market and market > 0) then return nil end
    local ratio = Guards.Ratio()
    if unit <= ratio * market then return nil end
    return string.format("Over %sx the market: %s each, market %s%s", ratioText(ratio),
        GH.Money(math.floor(unit + 0.5)), GH.Money(market), seenAt and (" (" .. GH.Ago(seenAt) .. ")") or "")
end

-- An auction's item and whether it may be priced by its base market: a
-- variant (one bonus ID) never is, nor armor or weapons without a link.
local function auctionItem(info)
    if type(info) ~= "table" then return nil end
    local link = plain(info.itemLink, "string")
    local key = type(info.itemKey) == "table" and info.itemKey or nil
    local itemID = key and plain(key.itemID, "number")
    if link then
        local base, variant = GH.Store.KeysFor(link)
        if not base or variant then return nil end
        return link
    end
    if not itemID or ARMOR_WEAPON[classOf(itemID)] then return nil end
    return itemID
end

-- Blizzard's item buyout: the popup for our pending auction, its quantity from
-- the item buy frame's selected row (no row, no warning: the Bids tab).
local function itemWarning(ah)
    local pending = buy.item
    if not pending then return nil end
    local popup = call(rawget(_G, "StaticPopup_FindVisible"), "BUYOUT_AUCTION")
    if type(popup) ~= "table" or type(popup.data) ~= "table" or popup.data.auctionID ~= pending.auctionID then
        return nil
    end
    local item = auctionItem(call(C_AuctionHouse.GetAuctionInfoByID, pending.auctionID))
    if not item then return nil end
    local list = type(ah.ItemBuyFrame) == "table" and ah.ItemBuyFrame.ItemList or nil
    local row = method(list, "GetSelectedEntry")
    if type(row) ~= "table" or row.auctionID ~= pending.auctionID then return nil end
    local qty = plain(row.quantity, "number")
    if not (qty and qty > 0) then return nil end
    return Guards.Overpay(item, pending.buyout / qty), popup
end

-- Auctionator's own confirmations (its Shopping tab), which call
-- ConfirmCommoditiesPurchase / PlaceBid themselves: { dialog, ... } from our
-- hooks on its dialogs. A purchase ends when its dialog hides after showing
-- (its item dialog shows once the item has loaded).
local atr = { commodity = nil, item = nil }
Guards.atr = atr

local function pending(p)
    if not p then return false end
    if visible(p.dialog) then p.seen = true; return true end
    return false
end

local function auctionatorWarning()
    local c = atr.commodity
    if pending(c) then
        if c.quantity > 0 and c.total then return Guards.Overpay(c.itemID, c.total / c.quantity), c.dialog end
    elseif c and c.seen then
        atr.commodity = nil
    end
    local i = atr.item
    -- Keyed to the auction the dialog holds now (it keeps rowData.auctionID).
    if pending(i) and i.dialog.auctionID == i.auctionID then
        -- rowData.price is what one buys for: the buyout PlaceBid gets, never divided.
        local item = i.link and auctionItem({ itemLink = i.link })
        if item then return Guards.Overpay(item, i.price), i.dialog end
    elseif i and i.seen and not visible(i.dialog) then
        atr.item = nil
    end
    return nil
end

function Guards.CheckBuy()
    local msg, target
    local ah = rawget(_G, "AuctionHouseFrame")
    if Guards.IsOn("overpay") and GH.Scan.AtFactionHouse() and type(ah) == "table" then
        local d = ah.BuyDialog
        local c = buy.commodity
        if c and visible(d) then
            c.seen = true
            if c.quantity > 0 and c.total then msg, target = Guards.Overpay(c.itemID, c.total / c.quantity), d end
        elseif c and c.seen then
            -- SetItemID comes before the dialog's Show (Blizzard_AuctionHouseFrame.lua:844-846):
            -- a purchase ends when its dialog hides after showing.
            buy.commodity = nil
        end
        if not msg then msg, target = itemWarning(ah) end
        if not msg then msg, target = auctionatorWarning() end
    end
    if msg and target then
        buy.warning = buy.warning or newWarning(300)
        place(buy.warning, target, msg)
    elseif buy.warning then
        buy.warning:Hide()
    end
end

--------------------------------------------------------------------------------
-- Hooks, events and the backstop poll.
--------------------------------------------------------------------------------

local hooked = {}
local poll                                     -- the backstop, made below
Guards.hooked = hooked

-- Auctionator 359's buy frames, globals made in its AH frame's OnShow, which
-- waits while the window's scale is under 0.5 (Source_ModernAH/Core/Mixin.lua:
-- 60-80, 115-130): looked up at every check while the AH is open, until both
-- are hooked. Anything missing or renamed: no hook, never an error.
local function hookAuctionator()
    if not hooked.atrCommodity then
        local cf = rawget(_G, "AuctionatorBuyCommodityFrame")
        if type(cf) == "table" then
            -- Which of the two shows is Auctionator's setting (Commodity/Mixins/Main.lua:262-282).
            for _, key in ipairs({ "FinalConfirmationDialog", "QuantityCheckConfirmationDialog" }) do
                local d = cf[key]
                if type(d) == "table" and type(d.SetDetails) == "function" then
                    hooksecurefunc(d, "SetDetails", safe(function(self, details)
                        if type(details) ~= "table" then return end
                        local itemID, quantity = plain(details.itemID, "number"), plain(details.quantity, "number")
                        atr.commodity = itemID and quantity and { dialog = self, itemID = itemID, quantity = quantity,
                            total = plain(details.total, "number") } or nil
                        Guards.CheckBuy()
                    end))
                    hooked.atrCommodity = true
                end
            end
        end
    end
    if not hooked.atrItem then
        local f = rawget(_G, "AuctionatorBuyItemFrame")
        local d = type(f) == "table" and f.BuyDialog or nil
        if type(d) == "table" and type(d.ReceiveEvent) == "function" then
            -- Its event bus looks ReceiveEvent up at dispatch (Source/Utilities/EventBusMixin.lua:77).
            hooksecurefunc(d, "ReceiveEvent", safe(function(self, _, rowData)
                if type(rowData) ~= "table" then return end
                local auctionID, price = plain(rowData.auctionID, "number"), plain(rowData.price, "number")
                atr.item = auctionID and price and { dialog = self, auctionID = auctionID, price = price,
                    link = plain(rowData.itemLink, "string") } or nil
                Guards.CheckBuy()
            end))
            hooked.atrItem = true
        end
    end
end

function Guards.Check()
    if poll:IsShown() then hookAuctionator() end
    Guards.CheckPost()
    Guards.CheckBuy()
end
-- Blizzard's auction house UI loads on demand: its frames are hooked at the
-- first AUCTION_HOUSE_SHOW, before any click.
local function hookBlizzard()
    local ah = rawget(_G, "AuctionHouseFrame")
    if hooked.blizzard or type(ah) ~= "table" then return end
    hooked.blizzard = true
    local checkPost = safe(Guards.CheckPost)
    local item, commodities = ah.ItemSellFrame, ah.CommoditiesSellFrame
    for _, sf in ipairs({ item, commodities }) do
        if type(sf) == "table" and type(sf.UpdatePostButtonState) == "function" then
            hooksecurefunc(sf, "UpdatePostButtonState", checkPost)
        end
    end
    -- Its stack count is set after its Post state updates: the hook runs after the whole method.
    if type(commodities) == "table" and type(commodities.SetItem) == "function" then
        hooksecurefunc(commodities, "SetItem", checkPost)
    end
    if type(ah.StartItemBuyout) == "function" then
        hooksecurefunc(ah, "StartItemBuyout", safe(function(_, auctionID, buyout)
            auctionID, buyout = plain(auctionID, "number"), plain(buyout, "number")
            buy.item = auctionID and buyout and { auctionID = auctionID, buyout = buyout } or nil
            Guards.CheckBuy()
        end))
    end
    local d = ah.BuyDialog
    if type(d) == "table" and type(d.SetItemID) == "function" then
        hooksecurefunc(d, "SetItemID", safe(function(_, itemID, quantity, _, total)
            itemID, quantity = plain(itemID, "number"), plain(quantity, "number")
            buy.commodity = itemID and quantity and { itemID = itemID, quantity = quantity, total = plain(total, "number") }
                or nil
            Guards.CheckBuy()
        end))
    end
end

poll = CreateFrame("Frame")
poll:Hide()
local since = 0
poll:SetScript("OnUpdate", function(_, elapsed)
    since = since + (elapsed or 0)
    if since < Guards.POLL then return end
    since = 0
    safe(Guards.Check)()
end)
Guards.poller = poll

local function closed()
    poll:Hide()
    post.ack, post.values, buy.commodity, buy.item, atr.commodity, atr.item = nil, nil, nil, nil, nil, nil
    hidePost()
    if buy.warning then buy.warning:Hide() end
end

local events = CreateFrame("Frame")
events:RegisterEvent("AUCTION_HOUSE_SHOW")
events:RegisterEvent("AUCTION_HOUSE_CLOSED")
events:RegisterEvent("AUCTION_HOUSE_AUCTION_CREATED")
events:RegisterEvent("AUCTION_MULTISELL_START")
events:RegisterEvent("COMMODITY_PRICE_UPDATED")
events:SetScript("OnEvent", safe(function(_, event, a, b)
    if event == "AUCTION_HOUSE_SHOW" then
        hookBlizzard()
        poll:Show()
        Guards.Check()
    elseif event == "AUCTION_HOUSE_CLOSED" then
        closed()
    elseif event == "AUCTION_HOUSE_AUCTION_CREATED" or event == "AUCTION_MULTISELL_START" then
        -- Posted: the next post asks again.
        post.ack = nil
        Guards.CheckPost()
    elseif event == "COMMODITY_PRICE_UPDATED" then
        -- The server's quote, falling as well as rising.
        local total = plain(b, "number")
        if buy.commodity and total then
            buy.commodity.total = total
            Guards.CheckBuy()
        end
    end
end))

--------------------------------------------------------------------------------
-- Selling to a vendor below the auction value: a tooltip line at a merchant
-- before, a notice after. A right-click sale can't be stopped without
-- replacing Blizzard's bag button, so this one warns.
--------------------------------------------------------------------------------

Guards.SALE_MARGIN = 100                     -- 1s per item more on the AH
local CUT = 1 - Guards.FACTION_CUT           -- the stored prices are this faction's market
local ORANGE = { 1, 0.65, 0.2 }
Guards.NOTICE_MAX = 5

local sale = { open = false, page = nil, dirty = false, sold = {}, notice = nil }
Guards.sale = sale

-- What one sells for on the AH after the cut, and when it was seen, when that
-- beats the vendor's `vendorUnit` by the margin; nil otherwise or without a price.
function Guards.SaleWorth(item, vendorUnit)
    if not (vendorUnit and vendorUnit > 0) then return nil end
    local lowest, seenAt = GH.API.GetPrice(item)
    if not lowest then return nil end
    local after = math.floor(lowest * CUT)
    if after - vendorUnit < Guards.SALE_MARGIN then return nil end
    return after, seenAt
end

-- The line on an item's tooltip while a merchant is open: on its own, never
-- behind the tooltip's switches. Only a copy in a bag slot that the client
-- says isn't bound (it can be auctioned).
function Guards.SaleTooltip(tooltip, data)
    if not (sale.open and Guards.IsOn("vendorSale")) then return end
    if type(data) ~= "table" or method(tooltip, "IsForbidden") == true then return end
    local guid = plain(data.guid, "string")
    if not guid then return end
    local loc = call(C_Item.GetItemLocation, guid)
    if type(loc) ~= "table" or method(loc, "IsBagAndSlot") ~= true then return end
    if call(C_Item.IsBound, loc) ~= false then return end
    local link = plain(call(C_Item.GetItemLinkByGUID, guid), "string")
    if not link then return end
    local after = Guards.SaleWorth(link, Guards.VendorPrice(link))
    if not after then return end
    tooltip:AddLine("Worth more on the AH: " .. GH.Money(after) .. " each after the cut", ORANGE[1], ORANGE[2], ORANGE[3])
    tooltip:Show()
end

-- The buyback page, oldest first (MerchantFrame.lua:547-561 reads the same):
-- { link, qty, price (paid for the stack), bound } per entry; nil when
-- unreadable. A row not fully readable (its link still loading: Blizzard's
-- MerchantFrameItem_UpdateQuality allows a missing one) makes the whole page
-- unreadable: kept as a snapshot, it would match nothing once it loaded and
-- every row after it would read as new (Codex on #32).
function Guards.ReadPage()
    local n = plain(call(rawget(_G, "GetNumBuybackItems")), "number")
    if not n then return nil end
    local page = {}
    for i = 1, n do
        local _, _, price, qty, _, _, bound = call(rawget(_G, "GetBuybackItemInfo"), i)
        local e = { link = plain(call(rawget(_G, "GetBuybackItemLink"), i), "string"), qty = plain(qty, "number"),
            price = plain(price, "number"), bound = plain(bound, "boolean") }
        if not (e.link and e.qty and e.price and e.bound ~= nil) then return nil end
        page[i] = e
    end
    return page
end

local function sameEntry(a, b)
    return a.link == b.link and a.qty == b.qty and a.price == b.price and a.bound == b.bound
end

-- The entries `new` adds to `old`: as much of new's start as possible matched
-- in order against old, gaps allowed (the oldest dropped from a full page, an
-- entry bought back); the rest is new. Greedy, each to the first old entry
-- after the last match, gives the longest matched start (Codex, F4).
function Guards.NewSales(old, new)
    local j, i = 1, 1
    while i <= #new do
        local k = j
        while k <= #old and not sameEntry(old[k], new[i]) do k = k + 1 end
        if k > #old then break end
        j, i = k + 1, i + 1
    end
    local out = {}
    for x = i, #new do out[#out + 1] = new[x] end
    return out
end

local function noticeFrame()
    if sale.notice then return sale.notice end
    local f = CreateFrame("Frame", nil, UIParent)
    f:SetFrameStrata("DIALOG")
    f:SetSize(460, 60)
    f:SetPoint("TOP", UIParent, "TOP", 0, -120)
    local bg = f:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints(f)
    bg:SetColorTexture(0, 0, 0, 0.85)
    local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -8)
    title:SetText("Glass House: sold below the auction value")
    local text = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    text:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -6)
    text:SetPoint("RIGHT", f, "RIGHT", -10, 0)
    text:SetJustifyH("LEFT")
    f.text = text
    local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", f, "TOPRIGHT", 0, 0)
    close:SetScript("OnClick", function() f:Hide() end)
    f.close = close
    f:Hide()
    sale.notice = f
    return f
end

local function showNotice()
    local lines = {}
    for i, s in ipairs(sale.sold) do
        if i > Guards.NOTICE_MAX then
            lines[#lines + 1] = "and " .. (#sale.sold - Guards.NOTICE_MAX) .. " more."
            break
        end
        lines[#lines + 1] = string.format("Sold %s x%d for %s; the AH pays %s after the cut%s.", s.link, s.qty,
            GH.Money(s.price), GH.Money(s.after * s.qty), s.seenAt and (" (seen " .. GH.Ago(s.seenAt) .. ")") or "")
    end
    lines[#lines + 1] = "Check the merchant's Buyback tab."
    local f = noticeFrame()
    f.text:SetText(table.concat(lines, "\n"))
    f:SetHeight((f.text:GetStringHeight() or 12) + 40)
    f:Show()
end

-- The page against the last one read: its new entries worth more on the AH
-- join the visit's notice. An unreadable page changes nothing.
function Guards.ReadSales()
    sale.dirty = false
    local page = Guards.ReadPage()
    if not page then return end
    local old = sale.page
    sale.page = page
    if not (old and Guards.IsOn("vendorSale")) then return end
    local added = false
    for _, e in ipairs(Guards.NewSales(old, page)) do
        local qty = e.qty
        if e.link and not e.bound and e.price and qty and qty > 0 then
            local after, seenAt = Guards.SaleWorth(e.link, e.price / qty)
            if after then
                sale.sold[#sale.sold + 1] = { link = e.link, qty = qty, price = e.price, after = after, seenAt = seenAt }
                added = true
            end
        end
    end
    if added then showNotice() end
end

-- Read on the frame after MERCHANT_UPDATE, as Blizzard's page does
-- (MerchantFrame.lua:96): the event only says the page changed.
local reader = CreateFrame("Frame")
reader:Hide()
reader:SetScript("OnUpdate", function(self)
    self:Hide()
    if sale.open and sale.dirty then safe(Guards.ReadSales)() end
end)

local merchant = CreateFrame("Frame")
merchant:RegisterEvent("MERCHANT_SHOW")
merchant:RegisterEvent("MERCHANT_CLOSED")
merchant:RegisterEvent("MERCHANT_UPDATE")
merchant:SetScript("OnEvent", safe(function(_, event)
    if event == "MERCHANT_SHOW" then
        sale.open, sale.dirty, sale.sold = true, false, {}
        sale.page = Guards.ReadPage()
        if sale.notice then sale.notice:Hide() end
    elseif event == "MERCHANT_CLOSED" then
        sale.open, sale.dirty, sale.page, sale.sold = false, false, nil, {}
        reader:Hide()
        if sale.notice then sale.notice:Hide() end
    elseif event == "MERCHANT_UPDATE" and sale.open then
        sale.dirty = true
        reader:Show()
    end
end))
