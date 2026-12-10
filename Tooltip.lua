-- Tooltip.lua: Glass House's lines on every item tooltip (bags, links,
-- vendors, the auction house). Which lines show is GH.db.settings.lines
-- (docs/PLAN.md "The options panel"); Tooltip.Render shows the rows. Short
-- labels and aligned values, the figures' age in a muted footer.
--
-- Tooltip.Values gathers an item's figures; Tooltip.Render draws them. The
-- options page's and the tab's previews call Render with example values
-- (Tooltip.Preview), so they show what the real tooltip would.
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

local CUT = 0.95                 -- the auction house keeps 5 % of a sale

-- The lines' settings and their defaults (the owner's: "we'll readjust after
-- usage"). stack is "off", "shift" or "always".
Tooltip.DEFAULTS = { lowest = true, stack = "shift", market = false, quantity = false, craft = false,
    vendor = false }

-- "12g 34s 5c" with the client's coin icons.
function GH.Money(copper)
    if GetMoneyString then return GetMoneyString(copper, true) end
    local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
    if g > 0 then return string.format("%dg %ds %dc", g, s, c) end
    if s > 0 then return string.format("%ds %dc", s, c) end
    return c .. "c"
end

-- How long ago a server time was: "just now", "12 min ago", "3 h ago", "2 d ago".
-- 35801 as "35,801", with the client's own separator (FormatLargeNumber,
-- Blizzard_SharedXML/FormattingUtil.lua:41).
function GH.Count(n)
    local f = rawget(_G, "FormatLargeNumber")
    return f and f(n) or tostring(n)
end

-- The small explanatory text (hints, notes, captions): a small white font in a
-- light grey. Blizzard's disabled grey (GameFontDisableSmall, 0.5) was too
-- faint at play scale (the UX re-review).
GH.HINT_GREY = 0.72
function GH.HintText(parent, layer)
    local fs = parent:CreateFontString(nil, layer or "ARTWORK", "GameFontHighlightSmall")
    fs:SetTextColor(GH.HINT_GREY, GH.HINT_GREY, GH.HINT_GREY)
    return fs
end

function GH.Ago(t)
    local s = math.max(0, GetServerTime() - t)
    if s < 60 then return "just now" end
    if s < 3600 then return math.floor(s / 60) .. " min ago" end
    if s < 2 * 86400 then return math.floor(s / 3600) .. " h ago" end
    return math.floor(s / 86400) .. " d ago"
end

--------------------------------------------------------------------------------
-- Craft cost: from LibForeverRecipes when another addon loads it (Glass House
-- doesn't embed it: ~0.9 MB, docs/PLAN.md "Craft cost and profit").
--------------------------------------------------------------------------------

-- The library when a copy with yields (r5) is loaded; else nil and why.
function Tooltip.Recipes()
    local lib = LibStub and LibStub("LibForeverRecipes-1.0", true)
    if not lib then return nil, "needs LibForeverRecipes (another addon loads it)" end
    local ok, rev = pcall(lib.Revision, lib)
    if not (ok and type(rev) == "number" and rev >= 5) then
        return nil, "needs LibForeverRecipes with yields (r5 or later)"
    end
    return lib
end

-- The cheapest cost of one item made, from each maker's reagents at their
-- lowest prices divided by its yield. { cost = copper per item } when a fully
-- priced maker is cheapest; { cost, partial = true, unpriced = n } when a maker
-- missing n reagents' prices might be cheaper (a lower bound: no profit then).
-- nil without a maker that has a fixed yield (enchants make nothing; the 7
-- recipes whose count varies have none).
function Tooltip.CraftCost(itemID)
    local lib = Tooltip.Recipes()
    if not (lib and itemID) then return nil end
    local ok, makers = pcall(lib.Makers, lib, itemID)
    if not (ok and type(makers) == "table") then return nil end
    local full, partial, unpricedOf
    for _, spell in ipairs(makers) do
        local okR, r = pcall(lib.Recipe, lib, spell)
        local yield = okR and type(r) == "table" and r.makes == itemID and tonumber(r.yield)
        if yield and yield > 0 and type(r.reagents) == "table" then
            local cost, unpriced = 0, 0
            for i = 1, #r.reagents - 1, 2 do
                local reagent, count = r.reagents[i], r.reagents[i + 1]
                local copper = GH.API.GetPrice(reagent)
                if copper then cost = cost + copper * count else unpriced = unpriced + 1 end
            end
            local per = cost / yield
            if unpriced == 0 then
                if not full or per < full then full = per end
            elseif not partial or per < partial then
                partial, unpricedOf = per, unpriced
            end
        end
    end
    if full and not (partial and partial < full) then return { cost = math.ceil(full) } end
    if partial then return { cost = math.ceil(partial), partial = true, unpriced = unpricedOf } end
    return nil
end

--------------------------------------------------------------------------------
-- The figures and the lines.
--------------------------------------------------------------------------------

-- An item's figures for the lines `lines` turns on, or nil without a price:
-- { copper, seenAt, exact, variant, stack, market, q, a, marketAt, vendor, craft }.
-- variant: the link names one variant. The market figures are always its
-- item's, so they say "any variant" then, even beside the variant's own price.
function Tooltip.Values(item, itemID, lines)
    local copper, seenAt, exact = GH.API.GetPrice(item)
    if not copper then return nil end
    local _, variantKey = GH.Store.KeysFor(item)
    local v = { copper = copper, seenAt = seenAt, exact = exact, variant = variantKey ~= nil }
    if itemID and lines.stack ~= "off" then v.stack = C_Item.GetItemMaxStackSizeByID(itemID) end
    if lines.market or lines.quantity then
        v.market, v.q, v.a, v.marketAt = GH.API.GetMarket(item)
    end
    if itemID and lines.vendor and C_Item.GetItemInfo then
        v.vendor = select(11, C_Item.GetItemInfo(itemID))
    end
    if itemID and lines.craft then v.craft = Tooltip.CraftCost(itemID) end
    return v
end

local function plural(n, word) return n .. " " .. word .. (n == 1 and "" or "s") end

-- Colours: neutral labels, white values, a muted footer; colour only where it
-- means something (a profit, a loss, vendoring paying more).
local LABEL = { 0.85, 0.85, 0.85 }
local MUTED = { 0.55, 0.55, 0.55 }
local GAIN, LOSS, ADVICE = { 0.35, 1, 0.35 }, { 1, 0.4, 0.4 }, { 1, 0.65, 0.2 }
local WHITE = { 1, 1, 1 }

local function row(tooltip, left, right, rightColor, leftColor)
    local l, r = leftColor or LABEL, rightColor or WHITE
    if right then
        tooltip:AddDoubleLine(left, right, l[1], l[2], l[3], r[1], r[2], r[3])
    else
        tooltip:AddLine(left, l[1], l[2], l[3])
    end
end

-- The footer: how old the figures shown are. The lowest price and the market
-- figures can come from different scans (a variant's own price beside its
-- item's market): both ages show then.
local function footer(tooltip, v, lines, pricesShown, marketShown)
    local priceAge = pricesShown and GH.Ago(v.seenAt)
    local marketAge = marketShown and GH.Ago(v.marketAt or v.seenAt)
    local text
    if priceAge and marketAge and priceAge ~= marketAge then
        text = "Seen " .. priceAge .. ", market " .. marketAge
    elseif priceAge or marketAge then
        text = "Seen " .. (priceAge or marketAge)
    end
    if text then row(tooltip, text, nil, nil, MUTED) end
end

-- Half a blank line between groups (the UX re-review: full blank lines made a
-- real item's tooltip tall). Blizzard's blank line (AddLine(" "),
-- SharedTooltipTemplates.lua:116) with its font string in a font half
-- GameTooltipText's size. A tooltip reuses its line font strings for the next
-- thing it shows, so each one goes back to its font when the tooltip is
-- cleared (every new content clears it first; GameTooltip.xml's own
-- OnTooltipCleared clears the money frames there) or hidden. A tooltip without
-- a name (no TextLeftN to find) gets the full blank line.
local gapFont
local shrunk = setmetatable({}, { __mode = "k" })   -- tooltip -> { [font string] = its own font }
local function restoreLines(tooltip)
    local saved = shrunk[tooltip]
    if not saved then return end
    for line, font in pairs(saved) do
        line:SetFontObject(font)
        saved[line] = nil
    end
end
local function gap(tooltip)
    tooltip:AddLine(" ")
    local name = tooltip:GetName()
    local line = name and rawget(_G, name .. "TextLeft" .. tooltip:NumLines())
    local base = rawget(_G, "GameTooltipText")
    if not (line and base) then return end
    if not gapFont then
        local file, size, flags = base:GetFont()
        if not (file and size) then return end
        gapFont = CreateFont("GlassHouseTooltipGap")
        gapFont:SetFont(file, math.max(1, math.floor(size / 2 + 0.5)), flags or "")
    end
    local saved = shrunk[tooltip]
    if not saved then
        saved = {}
        shrunk[tooltip] = saved
        tooltip:HookScript("OnTooltipCleared", restoreLines)
        tooltip:HookScript("OnHide", restoreLines)
    end
    if saved[line] == nil then saved[line] = line:GetFontObject() or base end
    line:SetFontObject(gapFont)
end
Tooltip.GapFont = function() return gapFont end   -- for the tests

-- Draws figures `v` on `tooltip`, the lines `lines` turns on; `shift` is
-- whether Shift is held. The real tooltip and both previews share it:
--   Lowest buyout · each          12g 34s
--   Stack of 20                   246g 80s     (off, with Shift, or always)
--   Market value                  13g 10s
--   Available        212 items · 14 auctions
--
--   Craft cost · each             8g 2s
--   Profit after AH cut           3g 70s 30c   (green; a loss in red)
--
--   Vendor price                  12g 50s      (only when it pays more)
--   Vendoring pays more                        (orange)
--   AH after cut                  11g 72s 30c
--
--   Seen 3 h ago                               (muted)
-- The three groups (prices, crafting, vendor) are kept apart by half a blank
-- line (gap, above), and the footer too once two groups show: one price and
-- its age stay compact.
-- A variant's link without its own price says "any variant" on its price; the
-- market figures are always the item's, so they say it for any variant's link.
function Tooltip.Render(tooltip, v, lines, shift)
    local pricesShown, marketShown = false, false
    local groups, open = 0, false
    -- Before a group's first row: a blank line when another group came first.
    local function begin()
        if open then return end
        if groups > 0 then gap(tooltip) end
        groups, open = groups + 1, true
    end
    local function close() open = false end
    if lines.lowest then
        begin()
        row(tooltip, v.exact and "Lowest buyout · each" or "Lowest buyout · any variant", GH.Money(v.copper))
        pricesShown = true
    end
    local stack = v.stack
    if stack and stack > 1 and (lines.stack == "always" or (lines.stack == "shift" and shift)) then
        begin()
        row(tooltip, "Stack of " .. stack, GH.Money(v.copper * stack))
        pricesShown = true
    end
    -- The market lines are the item's: "any variant" for any variant's link (Codex on #25).
    local anyItem = v.variant and " · any variant" or ""
    if lines.market and v.q then
        begin()
        row(tooltip, "Market value" .. anyItem, v.market and GH.Money(v.market)
            or (v.variant and "over 163x the item's lowest" or "over 163x the lowest"))
        marketShown = true
    end
    if lines.quantity and v.q then
        begin()
        row(tooltip, "Available" .. anyItem, string.format("%s %s · %s", GH.Count(v.q),
            v.q == 1 and "item" or "items", plural(v.a, "auction")))
        marketShown = true
    end
    close()
    local craft = v.craft
    if lines.craft and craft then
        begin()
        -- A partial cost comes from the reagents' prices alone: the item's own
        -- price, and its age in the footer, only with a profit (Codex on #29).
        if craft.partial then
            row(tooltip, "Craft cost · each", "at least " .. GH.Money(craft.cost))
            row(tooltip, plural(craft.unpriced, "reagent") .. " unpriced: no profit shown", nil, nil, MUTED)
        else
            pricesShown = true
            row(tooltip, "Craft cost · each", GH.Money(craft.cost))
            local profit = math.floor(v.copper * CUT) - craft.cost
            if profit >= 0 then
                row(tooltip, "Profit after AH cut", GH.Money(profit), GAIN)
            else
                row(tooltip, "Loss after AH cut", GH.Money(-profit), LOSS)
            end
        end
    end
    close()
    -- Only when the vendor pays more: the client shows its own sell price.
    local afterCut = math.floor(v.copper * CUT)
    if lines.vendor and v.vendor and v.vendor > afterCut then
        begin()
        row(tooltip, "Vendor price", GH.Money(v.vendor))
        row(tooltip, "Vendoring pays more", nil, nil, ADVICE)
        row(tooltip, "AH after cut", GH.Money(afterCut), nil, MUTED)
        pricesShown = true
    end
    if groups > 1 then gap(tooltip) end
    footer(tooltip, v, lines, pricesShown, marketShown)
end

-- The previews' figures (the options page and the tab): every line shows,
-- whatever the auction house holds. Illustrative, and consistent: the stack is
-- 20 x the lowest; the profit is the lowest after the 5 % cut (11g 72s 30c)
-- minus the craft cost; the vendor's 12g 50s beats that 11g 72s 30c.
function Tooltip.Example()
    local seenAt = GetServerTime() - 3 * 3600
    return {
        copper = 123400, seenAt = seenAt, exact = true, variant = false, stack = 20,
        market = 131000, q = 212, a = 14, marketAt = seenAt, vendor = 125000,
        craft = Tooltip.Recipes() and { cost = 80200 } or nil,
    }
end

-- A preview on `tip` (a GameTooltip of ours): the example item with the
-- saved settings, Shift held or not, its top left on `anchor`, scaled down to
-- fit `maxWidth` x `maxHeight`. SetOwner comes first: with ANCHOR_NONE it
-- drops the points set before it, and a preview anchored first never showed
-- (the tab, in game, 2026-12-09; Blizzard anchors after it too,
-- SharedTooltipTemplates.lua:34-35). It stays in its owner's strata: a
-- GameTooltip's own (TOOLTIP) would draw the tab's example over the Settings
-- window opened above the auction house, and over the real tooltips.
function Tooltip.Preview(tip, owner, anchor, shift, maxWidth, maxHeight)
    tip:SetOwner(owner, "ANCHOR_NONE")
    tip:ClearAllPoints()
    tip:SetPoint("TOPLEFT", anchor, "TOPLEFT", 0, 0)
    tip:SetFrameStrata(owner:GetFrameStrata())
    tip:SetFrameLevel(owner:GetFrameLevel() + 10)
    tip:SetScale(1)
    tip:ClearLines()
    tip:AddLine("Example item", 1, 1, 1)
    if GH.db and GH.db.settings.tooltip then
        Tooltip.Render(tip, Tooltip.Example(), Tooltip.Lines(), shift)
    else
        tip:AddLine("Prices on tooltips are off.", MUTED[1], MUTED[2], MUTED[3])
    end
    tip:Show()
    -- A column not laid out yet measures 0: the caller draws again once it is.
    local scale = 1
    local w, h = tip:GetWidth(), tip:GetHeight()
    if maxWidth and maxWidth > 0 and w and w > maxWidth then scale = maxWidth / w end
    if maxHeight and maxHeight > 0 and h and h * scale > maxHeight then scale = maxHeight / h end
    tip:SetScale(scale)
end

-- The saved lines keep only what the owner changed: a missing one reads its
-- default (a metatable, which the SavedVariables don't keep), so a later
-- default reaches everyone who never touched it.
local DEFAULTS_MT = { __index = Tooltip.DEFAULTS }
function Tooltip.UseDefaults(lines)
    return setmetatable(lines, DEFAULTS_MT)
end

function Tooltip.Lines()
    return GH.db and GH.db.settings.lines or Tooltip.DEFAULTS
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
    local lines = Tooltip.Lines()
    local v = Tooltip.Values(item, itemID, lines)
    if v then Tooltip.Render(tooltip, v, lines, IsShiftKeyDown()) end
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
        -- The vendor-sale guard's line, on its own switch (Guards.lua).
        ok, err = pcall(GH.Guards.SaleTooltip, tooltip, data)
        if not ok and GH.debug then GH.Say("tooltip: " .. tostring(err)) end
    end)
end
