-- The API for other addons (docs/API.md, version 1) and the tooltip that
-- reads it.
dofile("tests/wow_stubs.lua")
dofile("tests/harness.lua")

local SWORD, CLOTH = 15211, 2589
WoW.items[CLOTH] = { class = 7, stack = 20 }
WoW.items[SWORD] = { class = 2, stack = 1 }

local GH = loadAddon()
local Store, API = GH.Store, GlassHouse.API
local P = "PvE:Horde"
eq(API.version, 1, "version 1")

local function commit(p, staging, t, by, src)
    local c = assert(Store.Begin(p, staging, { t = t, by = by or "Karuzo Morphisto", src = src or "me" }))
    c:Step(nil)
end

-- Before any price.
eq(API.GetPrice(CLOTH), nil, "no price before any scan")
eq(API.GetLastScan(), nil, "  no last scan")

local T = GetServerTime()
commit(P, { [CLOTH] = 91, [SWORD] = 30000, [Store.Key(SWORD, 12718)] = 50000 }, T - 3600)

-- GetPrice.
local copper, seenAt, exact, source = API.GetPrice(CLOTH)
check(copper == 91 and seenAt == T - 3600 and exact == true and source == "me", "by itemID: price, time, exact, source")
eq(API.GetPrice("2589"), 91, "by itemID in a string")
eq(API.GetPrice(WoW.link(CLOTH)), 91, "by link")
eq(API.GetPrice("item:2589:::::::::::0"), 91, "by item string")
copper, _, exact = API.GetPrice(WoW.link(SWORD, { 12718 }))
check(copper == 50000 and exact == true, "a variant's link: its own price, exact")
copper, _, exact = API.GetPrice(WoW.link(SWORD, { 12905 }))
check(copper == 30000 and exact == false, "a variant never seen: the cheapest variant, not exact")
copper, _, exact = API.GetPrice(SWORD)
check(copper == 30000 and exact == true, "an itemID asks for the cheapest variant: exact")
for _, bad in ipairs({ "Linen Cloth", "", 0, -5, 2 ^ 20, 1.5, true, {} }) do
    eq(API.GetPrice(bad), nil, "bad input " .. tostring(bad) .. ": nil")
end
eq(API.GetPrice(), nil, "no argument: nil")
eq(API.GetPrice(4), nil, "an item never seen: nil")

-- Another partition's prices aren't this character's.
commit("PvE:Alliance", { [CLOTH] = 5 }, T)
eq(API.GetPrice(CLOTH), 91, "the other faction's price isn't read")

-- GetLastScan: the newest batch of this partition.
local at, src = API.GetLastScan()
check(at == T - 3600 and src == "me", "the last scan's time and source")
commit(P, { [CLOTH] = 95 }, T - 60, "Kaleidria", "alt")
at, src = API.GetLastScan()
check(at == T - 60 and src == "alt", "  the newest, from the other account")
copper, seenAt, _, source = API.GetPrice(CLOTH)
check(copper == 95 and seenAt == T - 60 and source == "alt", "GetPrice follows the newest batch")

-- Callbacks.
local calls = {}
check(API.RegisterCallback("A", function(event) calls[#calls + 1] = "A " .. event end), "a callback registers")
API.RegisterCallback("B", function() error("B is broken") end)
API.RegisterCallback("C", function() calls[#calls + 1] = "C" end)
check(not API.RegisterCallback(nil, function() end), "  not without an owner")
check(not API.RegisterCallback("D", "nope"), "  nor without a function")
WoW.errors = {}
commit(P, { [CLOTH] = 96 }, T)
table.sort(calls)
eq(table.concat(calls, ","), "A PRICES_UPDATED,C", "every callback runs after a commit, with PRICES_UPDATED")
eq(#WoW.errors, 1, "  a broken one goes to the error handler")
check(tostring(WoW.errors[1]):find("B is broken", 1, true), "  with its error")
calls = {}
commit("PvE:Alliance", { [CLOTH] = 6 }, T + 1)
eq(#calls, 0, "another partition's commit calls nobody")
API.RegisterCallback("A", function() calls[#calls + 1] = "A2" end)
API.UnregisterCallback("B")
API.UnregisterCallback("C")
commit(P, { [CLOTH] = 97 }, T + 2)
eq(table.concat(calls, ","), "A2", "registering again replaces; unregistering removes")
API.UnregisterCallback("A")

-- The tooltip.
local hook = WoW.tooltipPostCalls[Enum.TooltipDataType.Item][1]
local function tip(data)
    local t = CreateFrame("GameTooltip", nil, UIParent)
    hook(t, data)
    return t._lines or {}, t._linesRight or {}
end
WoW.epoch = T + 2 + 3 * 3600   -- the cloth's newest batch, 3 h ago
local left, right = tip({ id = CLOTH })
eq(left[1], "Lowest buyout · each", "the tooltip's price line")
eq(left[#left], "Seen 3 h ago", "  its age in the footer")
eq(right[1], "0g 0s 97c", "  with the price")
WoW.shift = true
left, right = tip({ id = CLOTH })
eq(left[2], "Stack of 20", "with Shift, a full stack")
eq(right[2], "0g 19s 40c", "  priced")
left = tip({ id = SWORD })
eq(#left, 2, "  not for an item that doesn't stack (its price and the footer)")
WoW.shift = false
left = tip({ id = SWORD, hyperlink = WoW.link(SWORD, { 12905 }) })
eq(left[1], "Lowest buyout · any variant", "a variant never seen shows the cheapest, marked")
eq(left[2], "Seen 4 h ago", "  with its age")
WoW.guidLinks = { ["Item-1"] = WoW.link(SWORD, { 12718 }) }
local _, r = tip({ id = SWORD, guid = "Item-1" })
eq(r[1], "5g 0s 0c", "an item's GUID gives its own variant's price")
left = tip({ id = 4 })
eq(#left, 0, "no line for an item never seen")
SlashCmdList.GLASSHOUSE("tooltip")
left = tip({ id = CLOTH })
eq(#left, 0, "no line with tooltips turned off")
SlashCmdList.GLASSHOUSE("tooltip")
left = tip({ id = CLOTH })
eq(#left, 2, "  and back on")

-- The ages.
eq(GH.Ago(GetServerTime() - 10), "just now", "seconds: just now")
eq(GH.Ago(GetServerTime() - 600), "10 min ago", "minutes")
eq(GH.Ago(GetServerTime() - 3 * 86400), "3 d ago", "days")

done("test_api")
