-- GlassHouseProbe (#1): its pure parts (bonus IDs, packing, keys, ruleset),
-- and each procedure walked by ForeverProbe's StepsDriver against a small fake
-- auction house. What it measures needs the live client; this keeps it from
-- breaking there. Runs locally only (ForeverProbe is private; CI skips it).
dofile("tests/wow_stubs.lua")
dofile("tests/harness.lua")

-- The client APIs the probe reads (each in the 71309 dump).
local CLOCK = 0
rawset(_G, "debugprofilestop", function() CLOCK = CLOCK + 0.01; return CLOCK end)
local memKB = 500
rawset(_G, "UpdateAddOnMemoryUsage", function() end)
rawset(_G, "GetAddOnMemoryUsage", function(name) if name == "GlassHouseProbe" then return memKB end return 0 end)
local rules = { [10] = false, [214] = false, [213] = false }
rawset(_G, "Enum", { GameRule = { HardcoreRuleset = 10, RPRuleset = 214, PvPRuleset = 213 } })
rawset(_G, "C_GameRules", { IsGameRuleActive = function(id) return rules[id] end })
rawset(_G, "UnitFactionGroup", function() return "Horde", "Horde" end)
rawset(_G, "UnitGUID", function(u) if u == "player" then return "Player-6796-0A1B2C3D" end end)
rawset(_G, "UnitName", function(u) if u == "player" then return "Karuzo Morphisto" end end)

-- The fake auction house: GetReplicateItemInfo's 18 returns (count 3,
-- buyout 10, owner 14-15, itemID 17, hasAllInfo 18).
local function link(id, bonus)
    local f = { tostring(id) }
    for i = 2, 12 do f[i] = "0" end
    f[13] = tostring(#(bonus or {}))
    for _, b in ipairs(bonus or {}) do f[#f + 1] = tostring(b) end
    return "|cff1eff00|Hitem:" .. table.concat(f, ":") .. "|h[Thing]|h|r"
end
local rows = {
    { id = 300, count = 20, buyout = 2000, link = link(300) },                     -- unit 100
    { id = 300, count = 1, buyout = 90, link = link(300) },                        -- unit 90, the min
    { id = 100, count = 1, buyout = 50000, link = link(100, { 12700 }) },          -- a suffix
    { id = 100, count = 1, buyout = 40000, link = link(100, { 12700, 12701 }) },   -- another suffix
    { id = 200, count = 1, buyout = 17777, link = link(200) },                     -- the market mark, 1g 77s 77c
    { id = 300, count = 0, buyout = 0, link = link(300) },                         -- no buyout
    { id = 300, count = 5, buyout = 600, link = link(300), notAll = true },
    { id = 400, count = 1, buyout = 500, link = link(400, { 99 }) },               -- a non-gear bonus ID
}
local CLASS = { [100] = 2, [200] = 4, [300] = 7, [400] = 7 }
local replicates, live, cleared = 0, true, false
rawset(_G, "C_AuctionHouse", {
    ReplicateItems = function() replicates = replicates + 1 end,
    GetNumReplicateItems = function() return live and #rows or 0 end,
    GetReplicateItemInfo = function(i)
        if cleared then return end   -- the rows gone with the window (run #935)
        local r = rows[i + 1]
        if not r then return end
        return "Thing", 134, r.count, 2, true, 1, 0, 0, 0, r.buyout, 0, false, nil, "Someone", "Someone Else", 0,
            r.id, not r.notAll
    end,
    GetReplicateItemLink = function(i) local r = rows[i + 1]; return r and r.link end,
})
local requested = {}
rawset(_G, "C_Item", {
    GetItemInfoInstant = function(id) return id, "Type", "Sub", "", 134, CLASS[id], 0 end,
    RequestLoadItemDataByID = function(id) requested[#requested + 1] = id end,
})
local roster = { "Player-6796-00000001", "Player-6933-00000002", "Player-6796-00000003" }
rawset(_G, "GetNumGuildMembers", function() return #roster end)
rawset(_G, "GetGuildRosterInfo", function(i)
    return "Name" .. i, "Rank", 1, 60, "Warrior", "Zone", "", "", true, 0, "WARRIOR", 0, 0, false, false, 0, roster[i]
end)

local FP = loadForeverProbe()
local Driver = dofile(FOREVERPROBE_ROOT .. "/testing/StepsDriver.lua")
local NS
local function loadModule()
    NS = {}
    assert(loadfile("Tools/GlassHouseProbe/GlassHouseProbe.lua"))("GlassHouseProbe", NS)
    WoW.fire("ADDON_LOADED", "GlassHouseProbe")
end
loadModule()
WoW.fire("PLAYER_LOGIN")
local T = NS._test
local function logHas(text)
    for _, l in ipairs(GlassHouseProbeDB.log) do if l:find(text, 1, true) then return true end end
    return false
end

-- Pure parts --------------------------------------------------------------------

eq(#T.bonusIDs(link(300)), 0, "a plain link has no bonus IDs")
eq(table.concat(T.bonusIDs(link(100, { 12700, 12701 })), ","), "12700,12701", "a link's bonus IDs, from field 13")
eq(T.bonusIDs(nil), nil, "no link: nil")
eq(#T.bonusIDs("|Hitem:5|h"), 0, "a short link: none")
eq(T.pack(2 ^ 37 - 1, 65535), 2 ^ 53 - 1, "the packed maximum is 2^53-1")
eq(T.pack(2 ^ 37, 1), nil, "a price over 37 bits isn't packed")
eq(T.pack(1.5, 1), nil, "nor a fraction")
local c, s = T.unpack(T.pack(123456789, 4321))
check(c == 123456789 and s == 4321, "pack / unpack round trip")
eq(T.key(100, 2), 100 + 2 * 1048576, "a suffix key")
eq(T.key(100), 100, "the base key")
eq(T.percentile({ 5, 1, 3 }, 1), 5, "percentile: the max")
eq(T.serverField("Player-6933-0ABC"), "6933", "the GUID's server field")
eq(T.ruleset(), "PvE", "no rule on: PvE")
rules[213] = true
eq(T.ruleset(), "PvP", "PvP")
rules[10] = true
eq(T.ruleset(), "Hardcore", "Hardcore is checked first")
rules[10], rules[213] = 0, false
eq(T.ruleset(), nil, "a non-boolean is no reading")
rules[10] = false

-- The scan procedure -----------------------------------------------------------

local d = Driver.new({ advance = WoW.advance, login = function() WoW.fire("PLAYER_LOGIN") end })
local function ticks(n) for _ = 1, n or 30 do WoW.tick() end end
d:Start(T.Probe, "scan")
eq(d:At(), 2, "the who step runs by itself")
WoW.fire("AUCTION_HOUSE_SHOW")
eq(d:At(), 4, "the auction house opens, the memory is read, then Scan")
d:Press("Scan")
eq(replicates, 1, "Scan calls ReplicateItems once")
-- Run #937: the first answer can carry no rows; the read waits for an event with rows.
live = false
WoW.fire("REPLICATE_ITEM_LIST_UPDATE")
d:Advance(1)
eq(d:At(), 5, "an answer with 0 rows: still waiting")
check(d:View().status:find("answered with 0 rows", 1, true), "  and the panel says so")
live = true
WoW.fire("REPLICATE_ITEM_LIST_UPDATE")
d:Advance(1)
eq(d:At(), 7, "the rows come: the read pass starts")
eq(GlassHouseProbeDB.result.rowsAtFirst, 0, "the first answer's rows are saved")
eq(GlassHouseProbeDB.result.rowsEvent, 2, "  and the event that brought rows")
ticks()
d:Advance(1)
local S = T.scan()
eq(S.rows, #rows, "every row read")
eq(S.noBuyout, 1, "  one without a buyout")
eq(#S.notAll, 1, "  one without all its info")
eq(S.suffixRows, 2, "  two suffix rows among the gear")
eq(S.baseKeys, 4, "four base keys")
eq(S.suffixKeys, 2, "two suffix keys")
eq(S.min[300], 90, "an item's lowest unit price")
eq(S.min[100], 40000, "a suffix row updates its base key too")
eq(S.min[T.key(100, 1)], 50000, "  and its own key")
check(GlassHouseProbeDB.mem[2].label:find("scan staged (4 base + 2 suffix keys)", 1, true), "the staged memory is read")
ticks()
d:Advance(1)
eq(d:Result(10).check, "FAIL", "a non-gear row with bonus IDs fails the audit")
check(logHas("class 7=1"), "  and is named by class")
local R = GlassHouseProbeDB.result
eq(R.read.rows, #rows, "the read pass is saved in the result table")
eq(R.counts.notAllPriced, 1, "  with the incomplete rows that had a price")
eq(R.audit.byClass, "class 7=1 gear=2", "  and the audit")
-- The event storm: more events, then quiet; the incomplete row completes with another buyout.
eq(d:At(), 11, "waiting for the events to stop")
for _ = 1, 3 do WoW.fire("REPLICATE_ITEM_LIST_UPDATE") end
rows[7].notAll, rows[7].buyout = false, 650
d:Advance(4)
eq(d:At(), 11, "  not quiet for 5 s yet")
d:Advance(2)
eq(R.storm.events, 5, "every event counted")
check(not logHas("REPLICATE_ITEM_LIST_UPDATE #4"), "  but not each one logged")
eq(R.recount.still, 0, "the recount: none still incomplete")
eq(R.recount.priceChanged, 1, "  one sampled price changed")
eq(S.packedKeys, 6, "every key packed")
eq(R.packed.keys, 6, "  saved in the result")
eq(next(S.min), nil, "the staging is released for the alone reading")
eq(replicates, 1, "one ReplicateItems in all")
rows[7].notAll, rows[7].buyout = true, 600
live = false
WoW.fire("AUCTION_HOUSE_CLOSED")
check(logHas("after close: 0 rows"), "the rows after the close are read")
eq(d:At(), 17, "the prices are saved, then the /reload")
eq(GlassHouseProbeDB.pricesKeys, 6, "the packed table is in the saved table")
eq(GlassHouseProbeDB.prices[300], 90 * 65536 + 1, "  packed with its slot")

local function reload()
    d:Reload(function()
        WoW.frames = {}
        loadForeverProbe()
        loadModule()
    end)
    T = NS._test
end
eq(GlassHouseProbeDB.prices[T.SENTINEL_KEY], T.BOUNDARY.mid, "a sentinel is saved inside the prices table")
check(GlassHouseProbeDB.sample and GlassHouseProbeDB.prices[GlassHouseProbeDB.sample.key] == GlassHouseProbeDB.sample.value,
    "  and a real entry to compare")
eq(d:At(), 17, "a full exit, not a /reload")
eq(select(2, d:At()).reload, "exit", "  asked as one")
reload()
eq(d:Result(18).check, "PASS", "the saved numbers read back after the restart")
check(tostring(d:Result(18).checkDetail):find("6 entries for 6 saved", 1, true), "  with the entry count")
check(GlassHouseProbeDB.loadsLog[#GlassHouseProbeDB.loadsLog].keys == 6, "the load is recorded with its prices")
eq(GlassHouseProbeDB.prices, nil, "the prices are forgotten for the empty run")
reload()
eq(d:Result(21).status, "done", "the empty load is measured")
check(#GlassHouseProbeDB.mem >= 6, "every memory reading is saved")

-- The market procedure: every auction at ..77s 77c is saved, past 50 (run #661:
-- real auctions at that price filled a cap of 50 before the posted ones).
live = true
local base = #rows
for i = 1, 60 do rows[base + i] = { id = 5000 + i, count = 1, buyout = 7777, link = link(5000 + i) } end
d:Start(T.Probe, "market")
check(GlassHouseProbeDB.market.watcher:find("PvE Horde", 1, true), "the watcher is saved")
d:Press("Next")
WoW.fire("AUCTION_HOUSE_SHOW")
d:Press("Scan")
WoW.fire("REPLICATE_ITEM_LIST_UPDATE")
d:Advance(1)
ticks()
d:Advance(1)
local marks = GlassHouseProbeDB.market.marks
eq(#marks, 61, "every marked auction is saved, uncapped")
eq(marks[1], "200:17777", "  as itemID:buyout, the posted one too")
check(tostring(d:Result(7).checkDetail):find("61 auctions at ..77s 77c in 68 rows, all saved", 1, true), "  and counted")
-- A retry (Back twice, Run) starts from nothing, and the first list isn't touched (Codex on #11).
local first = GlassHouseProbeDB.market.marks
d:Press("Back"); d:Press("Back")
eq(d:At(), 6, "back on the read step")
d:Press("Run")
eq(GlassHouseProbeDB.market.complete, false, "a retried read starts unsaved")
eq(GlassHouseProbeDB.market.marks, nil, "  with no list")
ticks()
d:Advance(1)
eq(#GlassHouseProbeDB.market.marks, 61, "  a retry that completes saves its own list, not the first's doubled")
eq(#first, 61, "  and the first read's list isn't appended to")
d:Press("Back"); d:Press("Back"); d:Press("Run")
d:Press("Done")
eq(d:Result(7).check, "FAIL", "  Done early on the retry fails, the first read's flag doesn't pass it")
ticks()
eq(GlassHouseProbeDB.market.complete, false, "  and the retry, stopped, never saves")
d:Press("Finish")
eq(d:Record().status, "done", "the market procedure ends, with no question")
for i = base + 1, base + 60 do rows[i] = nil end

-- A persistence check that bites: an entry changed, or one lost.
GlassHouseProbeDB.prices = { [T.SENTINEL_KEY] = T.BOUNDARY.mid, [300] = 1 }
GlassHouseProbeDB.pricesKeys, GlassHouseProbeDB.sample = 1, { key = 300, value = 2 }
GlassHouseProbeDB.boundary = { max53 = T.BOUNDARY.max53, mid = T.BOUNDARY.mid }
check(not T.checkPersisted(), "a changed entry fails the persistence check")
GlassHouseProbeDB.sample.value = 1
check(T.checkPersisted(), "  the same entry passes")
GlassHouseProbeDB.pricesKeys = 2
check(not T.checkPersisted(), "  a lost entry fails it")
GlassHouseProbeDB.prices[T.SENTINEL_KEY] = 5
GlassHouseProbeDB.pricesKeys = 1
check(not T.checkPersisted(), "  and so does a changed sentinel")
GlassHouseProbeDB.prices, GlassHouseProbeDB.pricesKeys, GlassHouseProbeDB.sample, GlassHouseProbeDB.boundary = nil, nil, nil, nil

-- The market read cut short by the auction house closing: inconclusive (Codex on #9).
d:Start(T.Probe, "market")
d:Press("Next")
WoW.fire("AUCTION_HOUSE_SHOW")
d:Press("Scan")
WoW.fire("REPLICATE_ITEM_LIST_UPDATE")
d:Advance(1)
WoW.fire("AUCTION_HOUSE_CLOSED")
ticks()   -- the stub's rows stay readable: only the stop keeps the pass from going on
d:Advance(1)
eq(d:Result(7).check, "FAIL", "a market read cut short fails its check")
check(tostring(d:Result(7).checkDetail):find("inconclusive", 1, true), "  as inconclusive")
eq(GlassHouseProbeDB.result.interrupted.pass, "read", "  recorded")
eq(T.scan().rows, 0, "the pass stopped at the close")
eq(GlassHouseProbeDB.market.complete, false, "  and nothing is saved (Codex on #11)")
eq(GlassHouseProbeDB.market.marks, nil, "  no partial list")
-- Then a retry of the read (Back twice, Run) with the rows gone: refused, never an
-- empty list saved as complete (Codex on #11).
cleared = true
d:Press("Back"); d:Press("Back")
eq(d:At(), 6, "back on the read step after the close")
d:Press("Run")
ticks()
d:Advance(1)
eq(d:Result(7).check, "FAIL", "a retry after the close fails its check")
eq(GlassHouseProbeDB.market.complete, false, "  and saves nothing")
eq(GlassHouseProbeDB.market.marks, nil, "  no empty list")
check(tostring(d:Result(6).detail):find("Go Back to the Scan step", 1, true), "  it says a new Scan is needed")
-- A new Scan with no answer (throttled, run #937), then Done: still refused (Codex on #11).
while d:At() > 4 do d:Press("Back") end
d:Press("Scan")
d:Press("Done")
ticks()
d:Advance(1)
eq(GlassHouseProbeDB.market.complete, false, "an unanswered Scan, then Done: nothing saved")
check(tostring(d:Result(6).detail):find("no answer with rows", 1, true), "  it says the Scan got no answer")
cleared = false
-- A new Scan brings the rows back, and its read saves.
while d:At() > 4 do d:Press("Back") end
d:Press("Scan")
WoW.fire("REPLICATE_ITEM_LIST_UPDATE")
d:Advance(1)
ticks()
d:Advance(1)
eq(d:Result(7).check, "PASS", "after a new Scan, the read goes through")
eq(GlassHouseProbeDB.market.complete, true, "  and saves its list")
d:Press("Stop")

-- Done pressed while the read is still going: inconclusive, nothing saved (Codex on #11).
d:Start(T.Probe, "market")
d:Press("Next")
WoW.fire("AUCTION_HOUSE_SHOW")
d:Press("Scan")
WoW.fire("REPLICATE_ITEM_LIST_UPDATE")
d:Advance(1)
eq(d:At(), 7, "the read is under way")
d:Press("Done")
eq(d:Result(7).check, "FAIL", "Done before the read ends fails the check")
check(tostring(d:Result(7).checkDetail):find("inconclusive: the read stopped at row", 1, true), "  as inconclusive")
eq(GlassHouseProbeDB.market.marks, nil, "  with no partial list saved")
ticks()
eq(GlassHouseProbeDB.market.complete, false, "  the read stopped when the step was left: it never saves later")
eq(GlassHouseProbeDB.market.marks, nil, "  nor writes a list")
d:Press("Stop")

-- The whisper procedure: the test word arrives, with its server field.
d:Start(T.Probe, "whisper")
WoW.fire("CHAT_MSG_WHISPER", "hello", "Other Person", "", "", "", "", 0, 0, "", 0, 1, "Player-6933-0AAA")
d:Advance(1)
eq(d:At(), 2, "another whisper doesn't end the wait")
WoW.fire("CHAT_MSG_WHISPER", "GHTEST", "Other Person", "", "", "", "", 0, 0, "", 0, 2, "Player-6933-0AAA")
d:Advance(1)
eq(d:At(), 3, "the test word does")
eq(T.whisper.got.server, "6933", "  with the sender's server field")
d:Press("No")
WoW.fire("CHAT_MSG_WHISPER", "ghtest", "Later", "", "", "", "", 0, 0, "", 0, 3, "Player-1-0")
eq(T.whisper.got.sender, "Other Person", "the listener is off after its step")

-- The guild procedure: server fields counted, no names.
d:Start(T.Probe, "guild")
check(tostring(d:Result(1).detail):find("3 members, 3 read; server fields 6796=2 6933=1", 1, true),
    "the roster's server fields, counted")
check(not logHas("Name1"), "  no member's name is logged")
d:Press("Yes"); d:Press("No")
eq(d:Record().status, "done", "the guild procedure ends")

-- A throttled scan: no answer, so after 20 s the rows the client holds are read.
rawset(_G, "Auctionator", { SavedState = { TimeOfLastReplicateScan = time() - 120 } })
GlassHouseProbeDB.prices, GlassHouseProbeDB.pricesKeys = { [300] = 65537 }, 1   -- saved by an earlier run
d:Start(T.Probe, "scan")
check(tostring(d:Result(1).detail):find("Auctionator 2.0 min ago", 1, true), "Auctionator's last full scan is read")
eq(GlassHouseProbeDB.result.loaded.keys, 1, "prices saved by an earlier run are measured")
eq(GlassHouseProbeDB.prices, nil, "  then dropped for an empty baseline")
WoW.fire("AUCTION_HOUSE_SHOW")
d:Press("Scan")
check(logHas("8 rows already held") and logHas("likely throttled"), "the call says rows are held, likely throttled")
WoW.fire("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
check(logHas("THROTTLE AUCTION_HOUSE_THROTTLED_SYSTEM_READY()"), "the client's throttle events are logged")
d:Advance(19)
eq(d:At(), 5, "no answer yet: still waiting")
d:Advance(1)
check(tostring(d:Result(5).detail):find("no answer; 8 rows already held", 1, true), "after 20 s, the held rows")
eq(d:Result(5).check, "PASS", "  are enough to go on")
d:Press("Stop")
-- The market test never takes held rows: they predate the posted auction.
d:Start(T.Probe, "market")
d:Press("Next")
WoW.fire("AUCTION_HOUSE_SHOW")
d:Press("Scan")
d:Advance(30)
eq(d:At(), 5, "the market scan waits for a real answer")
d:Press("Stop")
rawset(_G, "Auctionator", nil)

-- The polish run's settings override (Codex P3 on #29): in memory only, the
-- owner's own table swapped back at the end or at logout, and a second run
-- never takes the override for the owner's choices.
local own = { market = true, stack = "off" }
rawset(_G, "GlassHouse", { db = { settings = { lines = own } } })
check(T.polishOverride(), "polish: every line on")
local over = GlassHouse.db.settings.lines
check(over ~= own and over.vendor and over.stack == "always", "  in a table of its own")
check(own.vendor == nil and own.stack == "off", "  the owner's table untouched")
check(T.polishOverride(), "  a second run")
WoW.fire("PLAYER_LOGOUT")
check(GlassHouse.db.settings.lines == own, "  a stopped run: logout puts the owner's own table back, not the first override")
check(not T.polishRestore(), "  and nothing is left to restore")
T.polishOverride()
check(T.polishRestore() and GlassHouse.db.settings.lines == own, "  the last step puts it back too")
rawset(_G, "GlassHouse", nil)

-- The guards run's ratio (#15): 0.5x in memory, the guards' own function put back.
local ownRatio = function() return 2 end
rawset(_G, "GlassHouse", { Guards = { Ratio = ownRatio } })
check(T.ratioOverride() and GlassHouse.Guards.Ratio() == 0.5, "guards: the ratio is 0.5x for the run")
check(T.ratioOverride(), "  a second run")
check(T.ratioRestore() and GlassHouse.Guards.Ratio == ownRatio, "  the last step puts the guards' own back, not the first override")
check(not T.ratioRestore(), "  and nothing is left to restore")
rawset(_G, "GlassHouse", nil)
check(not T.ratioOverride(), "  without Glass House: nothing")

-- Nothing went to chat.
for _, line in ipairs(newChat()) do check(not line:find("GlassHouseProbe", 1, true), "no probe line in chat: " .. line) end

done("test_probe")
