-- Tooltip.lua: Glass House's lines on every item tooltip (bags, links,
-- vendors, the auction house). Which lines show is GH.db.settings.lines
-- (docs/PLAN.md "The options panel"):
--   Auction (3 h ago)            12g 34s     the lowest price, with its age
--     a stack of 20              246g 80s    off, with Shift, or always
--   Market value                 13g 10s
--   212 with a buyout in 14 auctions
--   Craft cost                   8g 02s · profit 3g 70s
--   Vendor                       1g 50s (more than the AH's 1g 20s after the cut)
-- A variant's link without its own price shows its item's, "any variant".
--
-- Tooltip.Values gathers an item's figures; Tooltip.Render draws them. The
-- options window's preview calls Render with example values, so it shows what
-- the real tooltip would.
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
-- { copper, seenAt, exact, variant, stack, market, q, a, vendor, craft }.
-- variant: the link names one variant. The market figures are always its
-- item's, so they say "any variant" then, even beside the variant's own price.
function Tooltip.Values(item, itemID, lines)
    local copper, seenAt, exact = GH.API.GetPrice(item)
    if not copper then return nil end
    local _, variantKey = GH.Store.KeysFor(item)
    local v = { copper = copper, seenAt = seenAt, exact = exact, variant = variantKey ~= nil }
    if itemID and lines.stack ~= "off" then v.stack = C_Item.GetItemMaxStackSizeByID(itemID) end
    if lines.market or lines.quantity then
        v.market, v.q, v.a = GH.API.GetMarket(item)
    end
    if itemID and lines.vendor and C_Item.GetItemInfo then
        v.vendor = select(11, C_Item.GetItemInfo(itemID))
    end
    if itemID and lines.craft then v.craft = Tooltip.CraftCost(itemID) end
    return v
end

local function line(tooltip, left, right)
    if right then
        tooltip:AddDoubleLine(left, right, GOLD[1], GOLD[2], GOLD[3], 1, 1, 1)
    else
        tooltip:AddLine(left, GOLD[1], GOLD[2], GOLD[3])
    end
end

local function plural(n, word) return n .. " " .. word .. (n == 1 and "" or "s") end

-- Draws figures `v` on `tooltip`, the lines `lines` turns on; `shift` is
-- whether Shift is held. The real tooltip and the options' preview share it.
function Tooltip.Render(tooltip, v, lines, shift)
    local any = v.exact and "" or ", any variant"
    if lines.lowest then
        line(tooltip, "Auction" .. any .. " (" .. GH.Ago(v.seenAt) .. ")", GH.Money(v.copper))
    end
    -- The market lines are the item's: "any variant" for any variant's link (Codex on #25).
    local anyItem = v.variant and ", any variant" or ""
    local stack = v.stack
    if stack and stack > 1 and (lines.stack == "always" or (lines.stack == "shift" and shift)) then
        line(tooltip, "  a stack of " .. stack, GH.Money(v.copper * stack))
    end
    if lines.market and v.q then
        line(tooltip, "Market value" .. anyItem, v.market and GH.Money(v.market)
            or (v.variant and "over 163x the item's lowest" or "over 163x the lowest"))
    end
    if lines.quantity and v.q then
        line(tooltip, string.format("%d with a buyout in %s%s", v.q, plural(v.a, "auction"),
            v.variant and " (any variant)" or ""))
    end
    local craft = v.craft
    if lines.craft and craft then
        local right
        if craft.partial then
            right = string.format("at least %s (%s unpriced)", GH.Money(craft.cost), plural(craft.unpriced, "reagent"))
        else
            local profit = math.floor(v.copper * CUT) - craft.cost
            right = GH.Money(craft.cost) .. (profit >= 0 and " · profit " .. GH.Money(profit)
                or " · loss " .. GH.Money(-profit))
        end
        line(tooltip, "Craft cost", right)
    end
    -- Only when the vendor pays more: the client shows its own sell price.
    local afterCut = math.floor(v.copper * CUT)
    if lines.vendor and v.vendor and v.vendor > afterCut then
        line(tooltip, "Vendor", string.format("%s (more than the AH's %s after the cut)", GH.Money(v.vendor),
            GH.Money(afterCut)))
    end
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
    end)
end
