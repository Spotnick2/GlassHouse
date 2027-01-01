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

-- The defaults: the lowest price, its age in the footer, and the stack with Shift.
local l = tooltipFor(CLOTH, CLOTH)
eq(#l, 2, "by default the lowest price and the footer")
eq(l[1], "Lowest buyout · each = " .. M(20), "  Lowest buyout · each, 20c")
eq(l[2], "Seen just now", "  the footer gives its age")
l = tooltipFor(CLOTH, CLOTH, true)
check(#l == 3 and l[2] == "Stack of 20 = " .. M(400), "  with Shift, a stack of 20 (20 x 20c)")

-- The stack modes.
lines.stack = "off"
eq(#tooltipFor(CLOTH, CLOTH, true), 2, "stack off: none even with Shift")
lines.stack = "always"
eq(#tooltipFor(CLOTH, CLOTH), 3, "stack always: without Shift too")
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
check(has(l, "Available = 10,884 items · 436 auctions"), "quantity line, with the thousands separator")
lines.lowest = false
l = tooltipFor(CLOTH, CLOTH)
check(not has(l, "Lowest buyout") and has(l, "Market value") and has(l, "Seen just now"),
    "the lowest off: the other lines and the footer still show")
lines.lowest = nil
-- No stats for the bolt: no market or quantity line.
l = tooltipFor(BOLT, BOLT)
check(has(l, "Lowest buyout") and not has(l, "Market value") and not has(l, "Available"), "no stats: no market lines")
-- Saturated.
local SAT = 4306
WoW.items[SAT] = { class = 7, stack = 20 }
prices({ [SAT] = 10 }, { [SAT] = Store.PackStats(10 * 500, 10, 1, 1) })
check(has(tooltipFor(SAT, SAT), "Market value = over 163x the lowest"), "saturated: over 163x the lowest")
check(has(tooltipFor(SAT, SAT), "Available = 1 item · 1 auction"), "  one auction, singular")
-- A variant's link without its own price: the item's, any variant.
local SWORD = 15211
WoW.items[SWORD] = { class = 2, stack = 1 }
prices({ [SWORD] = 5000 }, { [SWORD] = Store.PackStats(6000, 5000, 3, 3) })
l = tooltipFor(WoW.link(SWORD, { 12718 }), SWORD)
check(has(l, "Lowest buyout · any variant") and has(l, "Market value · any variant") and has(l, "Available · any variant"),
    "a variant without its own price: every line says any variant")
-- A variant with its own price (Codex on #25): the price is the variant's, the
-- market lines the item's, labelled so; saturated names the item's lowest.
local BEAR = Store.Key(SWORD, 12718)
prices({ [SWORD] = 4000, [BEAR] = 5500 }, { [SWORD] = Store.PackStats(4000 * 500, 4000, 7, 7) }, t0 + 1)
l = tooltipFor(WoW.link(SWORD, { 12718 }), SWORD)
check(has(l, "Lowest buyout · each") and not has(l, "Lowest buyout · any variant"), "an exact variant: its own price, each")
check(has(l, "Market value · any variant = over 163x the item's lowest"), "  the market line says any variant and the item's lowest")
check(has(l, "Available · any variant = 7 items · 7 auctions"), "  the quantity line says any variant")
l = tooltipFor(SWORD, SWORD)
check(has(l, "Market value = over 163x the lowest") and has(l, "Available = 7 items · 7 auctions")
    and not has(l, "any variant"), "  the item itself: no variant labels")
-- Two hours on, a scan prices the variant alone: its price is new, the
-- market figures still the item's older ones, and the footer keeps both ages.
WoW.epoch = WoW.epoch + 7201   -- the market batch was at t0 + 1
prices({ [BEAR] = 5600 }, nil, GetServerTime())
l = tooltipFor(WoW.link(SWORD, { 12718 }), SWORD)
eq(l[#l], "Seen just now, market 2 h ago", "  a newer variant price beside older market figures: both ages")
lines.market, lines.quantity = nil, nil

-- The footer: one age when the figures shown are equally old, both when the
-- price and the market come from different scans, the market's alone.
local now = GetServerTime()
local function footerOf(v, ls)
    local t = CreateFrame("GameTooltip", nil, UIParent)
    Tooltip.Render(t, v, ls, false)
    local out = linesOf(t)
    return out[#out]
end
-- The groups: prices, crafting and vendor apart, by a blank line; the footer
-- too once two groups show, not under a lone price.
local gv = { copper = 100, seenAt = now, exact = true, stack = 1, vendor = 200, craft = { cost = 50 } }
local function blanks(ls)
    local t = CreateFrame("GameTooltip", nil, UIParent)
    Tooltip.Render(t, gv, ls, false)
    local out, n = linesOf(t), 0
    for _, s in ipairs(out) do if s == " " then n = n + 1 end end
    return n, out
end
local n, gl = blanks({ lowest = true, craft = true, vendor = true })
eq(n, 3, "three groups: a blank line between each, and before the footer")
check(gl[2] == " " and gl[1]:find("^Lowest buyout") and gl[3]:find("^Craft cost"), "  the first one after the prices")
eq((blanks({ lowest = true })), 0, "a lone price and its footer: no blank line")
eq((blanks({ craft = true })), 0, "  nor a lone group of another kind")
eq((blanks({ lowest = true, vendor = true })), 2, "two groups: one between them, one before the footer")
-- Half a blank line (the UX re-review): the blank line's font string in a font
-- half GameTooltipText's size, given back when the tooltip is cleared or hidden,
-- so the next item's line there isn't small (WowTestKit #146 models the lines).
local named = CreateFrame("GameTooltip", "GHTestTip", UIParent)
Tooltip.Render(named, gv, { lowest = true, craft = true }, false)
local gapLine, footGap = rawget(_G, "GHTestTipTextLeft2"), rawget(_G, "GHTestTipTextLeft5")
eq(linesOf(named)[2], " ", "a gap is still a blank line")
check(gapLine and gapLine:GetFontObject() == Tooltip.GapFont(), "  in the gap font")
check(footGap and footGap:GetFontObject() == Tooltip.GapFont(), "  the one before the footer too")
eq(select(2, Tooltip.GapFont():GetFont()), 6, "  half GameTooltipText's 12")
eq(rawget(_G, "GHTestTipTextLeft3"):GetFontObject(), GameTooltipText, "  the next row keeps the tooltip's font")
named:ClearLines()
eq(gapLine:GetFontObject(), GameTooltipText, "cleared: the line has its own font back for the next content")
eq(footGap:GetFontObject(), GameTooltipText, "  every gap line")
Tooltip.Render(named, gv, { lowest = true, craft = true }, false)
-- OnHide alone: a Hide runs OnTooltipCleared as well, which would hide a missing OnHide.
named:GetScript("OnHide")(named)
eq(gapLine:GetFontObject(), GameTooltipText, "  and when the tooltip is hidden")
local unnamed = CreateFrame("GameTooltip", nil, UIParent)
Tooltip.Render(unnamed, gv, { lowest = true, craft = true }, false)
eq(linesOf(unnamed)[2], " ", "a tooltip without a name: the full blank line")

local fv = { copper = 20, seenAt = now, exact = true, market = 27, q = 1, a = 1, marketAt = now - 7200 }
eq(footerOf(fv, { lowest = true, market = true }), "Seen just now, market 2 h ago", "the footer: both ages when they differ")
eq(footerOf(fv, { market = true }), "Seen 2 h ago", "  the market's alone when only it shows")
fv.marketAt = now
eq(footerOf(fv, { lowest = true, market = true }), "Seen just now", "  one age when they agree")

-- The vendor line: only when the vendor pays more than the AH after its cut.
lines.vendor = true
check(not has(tooltipFor(CLOTH, CLOTH), "Vendor"), "vendor 13c, AH 20c (19c after the cut): no vendor line")
l = tooltipFor(BOLT, BOLT)
check(has(l, "Vendor price = " .. M(100)) and has(l, "Vendoring pays more") and has(l, "AH after cut = " .. M(85)),
    "vendor 1s, AH 90c (85c after the cut): the vendor price, the advice, the comparison on its own line")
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
l = tooltipFor(BOLT, BOLT)
check(has(l, "Craft cost · each = " .. M(40)) and has(l, "Profit after AH cut = " .. M(45)), "r5: the cost per item and the profit")
-- A maker that makes 2: half the cost each.
recipes[2963].yield = 2
l = tooltipFor(BOLT, BOLT)
check(has(l, "Craft cost · each = " .. M(20)) and has(l, "Profit after AH cut = " .. M(65)), "  divided by the yield")
recipes[2963].yield = 1
-- A loss.
recipes[2963].reagents = { CLOTH, 5 }
l = tooltipFor(BOLT, BOLT)
check(has(l, "Craft cost · each = " .. M(100)) and has(l, "Loss after AH cut = " .. M(15)), "  a loss when the reagents cost more")
-- Partial: a second maker using unpriced thread could be cheaper.
recipes[3000] = { makes = BOLT, yield = 1, reagents = { CLOTH, 1, THREAD, 1 } }
l = tooltipFor(BOLT, BOLT)
check(has(l, "Craft cost · each = at least " .. M(20)) and has(l, "1 reagent unpriced: no profit shown")
    and not has(l, "Profit") and not has(l, "Loss"), "a cheaper maker with an unpriced reagent: its lower bound, no profit")
lines.lowest = false
l = tooltipFor(BOLT, BOLT)
check(has(l, "at least") and not has(l, "Seen"), "  alone, it shows no age: the bolt's own price isn't used (Codex on #29)")
lines.lowest = nil
-- Two partial makers: the cheaper one's bound (each 1 thread unpriced).
recipes[3001] = { makes = BOLT, yield = 1, reagents = { CLOTH, 3, THREAD, 1 } }
recipes[3000].reagents = { CLOTH, 4, THREAD, 1 }
check(has(tooltipFor(BOLT, BOLT), "Craft cost · each = at least " .. M(60)),
    "  of two partial makers, the cheaper bound (60c, not 80c)")
recipes[3001] = nil
-- Partial but dearer than the full one: the full one, with its profit.
recipes[3000].reagents = { CLOTH, 6, THREAD, 1 }
l = tooltipFor(BOLT, BOLT)
check(has(l, "Craft cost · each = " .. M(100)) and has(l, "Loss after AH cut = " .. M(15)), "  a dearer partial maker: the full one wins")
-- Only a maker with a varying count: no line.
recipes[2963], recipes[3000] = nil, nil
check(not has(tooltipFor(BOLT, BOLT), "Craft cost"), "only a varying count: no craft line")
-- An item nothing makes: no line, and a library error doesn't break the tooltip.
check(not has(tooltipFor(CLOTH, CLOTH), "Craft cost"), "nothing makes linen: no craft line")
lib.Makers = function() error("not finished loading") end
check(has(tooltipFor(BOLT, BOLT), "Lowest buyout"), "  a library error leaves the price line")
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
