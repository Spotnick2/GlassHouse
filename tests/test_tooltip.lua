-- The tooltip's lines (docs/PLAN.md "The options panel"): which show under
-- which settings, their text, the stack modes, the market and quantity, the
-- craft cost from LibForeverRecipes r5 (full, partial, yields), the vendor
-- line, and the settings keeping only what was changed.
dofile("tests/wow_stubs.lua")
dofile("tests/harness.lua")

local GH = loadAddon()
local Store, Tooltip = GH.Store, GH.Tooltip
local P = "PvE:Horde"
local M = GH.Money

-- Prices and stats straight into the store (one commit per call).
local t0 = GetServerTime()
local function prices(staging, stats, t)
    local cm = assert(Store.Begin(P, staging, { t = t or t0, by = "Karuzo", src = "me" },
        stats and function(key) return stats[key] end))
    cm:Step(nil)
end

local function linesOf(tip)
    local out = {}
    for i = 1, tip:NumLines() do
        local l = (tip._lines or {})[i] or ""
        local r = (tip._linesRight or {})[i]
        out[i] = r and (l .. " = " .. r) or l
    end
    return out
end
local function tooltipFor(item, itemID, shift)
    local tip = CreateFrame("GameTooltip", nil, UIParent)
    WoW.shift = shift == true
    for _, fn in ipairs(WoW.tooltipPostCalls[Enum.TooltipDataType.Item]) do
        fn(tip, { id = itemID, hyperlink = type(item) == "string" and item or nil })
    end
    WoW.shift = false
    return linesOf(tip)
end
local function has(lines, text)
    for _, l in ipairs(lines) do
        if l:find(text, 1, true) then return true end
    end
    return false
end

local CLOTH, BOLT, THREAD, ESSENCE = 2589, 2996, 2320, 10938
WoW.items[CLOTH] = { class = 7, stack = 20, sell = 13 }
WoW.items[BOLT] = { class = 7, stack = 10, sell = 100 }
WoW.items[THREAD] = { class = 7, stack = 20 }
local lowest, q, a = 20, 10884, 436
prices({ [CLOTH] = lowest, [BOLT] = 90 }, { [CLOTH] = Store.PackStats(27, lowest, q, a) })
local lines = GH.db.settings.lines

-- The defaults: the lowest price, and the stack with Shift.
local l = tooltipFor(CLOTH, CLOTH)
eq(#l, 1, "by default one line")
eq(l[1], "Auction (just now) = " .. M(20), "  Auction (just now), 20c")
l = tooltipFor(CLOTH, CLOTH, true)
check(#l == 2 and l[2] == "  a stack of 20 = " .. M(400), "  with Shift, a stack of 20")

-- The stack modes.
lines.stack = "off"
eq(#tooltipFor(CLOTH, CLOTH, true), 1, "stack off: none even with Shift")
lines.stack = "always"
eq(#tooltipFor(CLOTH, CLOTH), 2, "stack always: without Shift too")
lines.stack = nil
eq(lines.stack, "shift", "a cleared setting reads its default again")
-- Render alone (the preview passes its own values): off stays off with Shift.
local tipR = CreateFrame("GameTooltip", nil, UIParent)
Tooltip.Render(tipR, { copper = 20, seenAt = t0, exact = true, stack = 20 }, { stack = "off" }, true)
eq(tipR:NumLines(), 0, "Render: stack off draws no stack line even with Shift")
Tooltip.Render(tipR, { copper = 20, seenAt = t0, exact = true, stack = 20 }, { stack = "shift" }, false)
eq(tipR:NumLines(), 0, "  shift without Shift: none")

-- Market value and quantity.
lines.market, lines.quantity = true, true
l = tooltipFor(CLOTH, CLOTH)
check(has(l, "Market value = " .. M(math.floor(20 * 1.005 ^ 60 + 0.5))), "market value line (27c saved as ratio 60)")
check(has(l, "10884 with a buyout in 436 auctions"), "quantity line")
lines.lowest = false
l = tooltipFor(CLOTH, CLOTH)
check(not has(l, "Auction (") and has(l, "Market value"), "the lowest off: the other lines still show")
lines.lowest = nil
-- No stats for the bolt: no market or quantity line.
l = tooltipFor(BOLT, BOLT)
check(has(l, "Auction (") and not has(l, "Market value") and not has(l, "with a buyout"), "no stats: no market lines")
-- Saturated.
local SAT = 4306
WoW.items[SAT] = { class = 7, stack = 20 }
prices({ [SAT] = 10 }, { [SAT] = Store.PackStats(10 * 500, 10, 1, 1) })
check(has(tooltipFor(SAT, SAT), "Market value = over 163x the lowest"), "saturated: over 163x the lowest")
check(has(tooltipFor(SAT, SAT), "1 with a buyout in 1 auction"), "  one auction, singular")
-- A variant's link without its own price: the item's, any variant.
local SWORD = 15211
WoW.items[SWORD] = { class = 2, stack = 1 }
prices({ [SWORD] = 5000 }, { [SWORD] = Store.PackStats(6000, 5000, 3, 3) })
l = tooltipFor(WoW.link(SWORD, { 12718 }), SWORD)
check(has(l, "Auction, any variant (") and has(l, "Market value, any variant") and has(l, "(any variant)"),
    "a variant without its own price: every line says any variant")
-- A variant with its own price (Codex on #25): the price is the variant's, the
-- market lines the item's, labelled so; saturated names the item's lowest.
local BEAR = Store.Key(SWORD, 12718)
prices({ [SWORD] = 4000, [BEAR] = 5500 }, { [SWORD] = Store.PackStats(4000 * 500, 4000, 7, 7) }, t0 + 1)
l = tooltipFor(WoW.link(SWORD, { 12718 }), SWORD)
check(has(l, "Auction (") and not has(l, "Auction, any variant"), "an exact variant: its own price, unlabelled")
check(has(l, "Market value, any variant = over 163x the item's lowest"), "  the market line says any variant and the item's lowest")
check(has(l, "7 with a buyout in 7 auctions (any variant)"), "  the quantity line says any variant")
l = tooltipFor(SWORD, SWORD)
check(has(l, "Market value = over 163x the lowest") and has(l, "7 with a buyout in 7 auctions")
    and not has(l, "any variant"), "  the item itself: no variant labels")
lines.market, lines.quantity = nil, nil

-- The vendor line: only when the vendor pays more than the AH after its cut.
lines.vendor = true
check(not has(tooltipFor(CLOTH, CLOTH), "Vendor"), "vendor 13c, AH 20c (19c after the cut): no vendor line")
check(has(tooltipFor(BOLT, BOLT), "Vendor = " .. M(100) .. " (more than the AH's " .. M(85) .. " after the cut)"),
    "vendor 1s, AH 90c (85c after the cut): the vendor line")
WoW.items[BOLT].sell = 85
check(not has(tooltipFor(BOLT, BOLT), "Vendor"), "  85c is not more than 85c: none")
WoW.items[BOLT].sell = nil
check(not has(tooltipFor(BOLT, BOLT), "Vendor"), "  not cached yet: none")
WoW.items[BOLT].sell = 100
lines.vendor = nil

-- Craft cost: no library, then r4, then r5.
lines.craft = true
check(not has(tooltipFor(BOLT, BOLT), "Craft cost"), "no LibForeverRecipes: no craft line")
eq(select(2, Tooltip.Recipes()), "needs LibForeverRecipes (another addon loads it)", "  and why")
local recipes = {
    [2963] = { makes = BOLT, yield = 1, reagents = { CLOTH, 2 } },               -- Bolt: 2 linen
    [9999] = { makes = BOLT, yieldrange = { 1, 3 }, reagents = { CLOTH, 1 } },  -- a varying count: ignored
}
local rev = 4
local lib = {
    Revision = function() return rev end,
    Makers = function(_, item)
        local out = {}
        for spell, r in pairs(recipes) do if r.makes == item then out[#out + 1] = spell end end
        table.sort(out)
        return #out > 0 and out or nil
    end,
    Recipe = function(_, spell)
        local r = recipes[spell]
        if not r then return nil end
        local out = { spell = spell }
        for k, v in pairs(r) do out[k] = v end
        return out
    end,
}
LibStub = function(name) if name == "LibForeverRecipes-1.0" then return lib end end
check(not has(tooltipFor(BOLT, BOLT), "Craft cost"), "r4 (no yields): no craft line")
eq(select(2, Tooltip.Recipes()), "needs LibForeverRecipes with yields (r5 or later)", "  and why")
rev = 5
-- 2 linen at 20c = 40c a bolt; the bolt sells at 90c: 85c after the cut, profit 45c.
check(has(tooltipFor(BOLT, BOLT), "Craft cost = " .. M(40) .. " · profit " .. M(45)), "r5: the cost per item and the profit")
-- A maker that makes 2: half the cost each.
recipes[2963].yield = 2
check(has(tooltipFor(BOLT, BOLT), "Craft cost = " .. M(20) .. " · profit " .. M(65)), "  divided by the yield")
recipes[2963].yield = 1
-- A loss.
recipes[2963].reagents = { CLOTH, 5 }
check(has(tooltipFor(BOLT, BOLT), "Craft cost = " .. M(100) .. " · loss " .. M(15)), "  a loss when the reagents cost more")
-- Partial: a second maker using unpriced thread could be cheaper.
recipes[3000] = { makes = BOLT, yield = 1, reagents = { CLOTH, 1, THREAD, 1 } }
check(has(tooltipFor(BOLT, BOLT), "Craft cost = at least " .. M(20) .. " (1 reagent unpriced)"),
    "a cheaper maker with an unpriced reagent: its lower bound, no profit")
-- Two partial makers: the cheaper one's bound (each 1 thread unpriced).
recipes[3001] = { makes = BOLT, yield = 1, reagents = { CLOTH, 3, THREAD, 1 } }
recipes[3000].reagents = { CLOTH, 4, THREAD, 1 }
check(has(tooltipFor(BOLT, BOLT), "Craft cost = at least " .. M(60) .. " (1 reagent unpriced)"),
    "  of two partial makers, the cheaper bound (60c, not 80c)")
recipes[3001] = nil
-- Partial but dearer than the full one: the full one, with its profit.
recipes[3000].reagents = { CLOTH, 6, THREAD, 1 }
check(has(tooltipFor(BOLT, BOLT), "Craft cost = " .. M(100) .. " · loss " .. M(15)), "  a dearer partial maker: the full one wins")
-- Only a maker with a varying count: no line.
recipes[2963], recipes[3000] = nil, nil
check(not has(tooltipFor(BOLT, BOLT), "Craft cost"), "only a varying count: no craft line")
-- An item nothing makes: no line, and a library error doesn't break the tooltip.
check(not has(tooltipFor(CLOTH, CLOTH), "Craft cost"), "nothing makes linen: no craft line")
lib.Makers = function() error("not finished loading") end
check(has(tooltipFor(BOLT, BOLT), "Auction ("), "  a library error leaves the price line")
LibStub = nil
lines.craft = nil

-- The settings keep only what was changed.
lines.market = true
local saved = {}
for k, v in pairs(GH.db.settings.lines) do saved[k] = v end
check(saved.market == true and saved.lowest == nil and saved.stack == nil, "the saved lines hold only the change")
eq(GH.db.settings.lines.stack, "shift", "  the rest read their defaults")
-- A reload: the saved table comes back without its metatable.
local GH2 = loadAddon({ db = { prices = {}, batches = {}, settings = { tooltip = true, lines = { market = true } } } })
check(GH2.db.settings.lines.market == true and GH2.db.settings.lines.lowest == true,
    "after a reload: the change kept, the defaults back")

-- The master switch.
GH.db.settings.tooltip = false
eq(#tooltipFor(CLOTH, CLOTH), 0, "/gh tooltip off: no lines at all")

-- /gh line.
GH.db.settings.tooltip = true
newChat()
SlashCmdList.GLASSHOUSE("line")
local said = table.concat(newChat(), " | ")
check(said:find("lowest on, stack shift, market on, quantity off, craft off, vendor off", 1, true),
    "/gh line lists the lines")
check(said:find("craft: needs LibForeverRecipes", 1, true), "  and why craft can't show")
SlashCmdList.GLASSHOUSE("line quantity on")
eq(GH.db.settings.lines.quantity, true, "/gh line quantity on")
SlashCmdList.GLASSHOUSE("line stack always")
eq(GH.db.settings.lines.stack, "always", "/gh line stack always")
SlashCmdList.GLASSHOUSE("line stack shift")
eq(rawget(GH.db.settings.lines, "stack"), nil, "  back to the default: nothing kept")
newChat()
SlashCmdList.GLASSHOUSE("line market maybe")
check(table.concat(newChat(), " | "):find("/gh line market on/off", 1, true), "  a bad value says the usage")
newChat()
local okExtra = pcall(SlashCmdList.GLASSHOUSE, "line market on extra")
check(okExtra and table.concat(newChat(), " | "):find("/gh line <name> on/off", 1, true),
    "  extra words: the usage, no error (Codex on #25)")
newChat()
SlashCmdList.GLASSHOUSE("line colour on")
check(table.concat(newChat(), " | "):find("no line colour", 1, true), "  an unknown line says so")

done("test_tooltip")
