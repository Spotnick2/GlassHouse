-- The full scan (docs/PLAN.md "Scan"): the call, the answer, the read under a
-- budget, the variants, the throttle, a close during the read, the timeout.
dofile("tests/wow_stubs.lua")
dofile("tests/harness.lua")

AuctionHouseFrame = CreateFrame("Frame", "AuctionHouseFrame", UIParent)
local CLOTH, SWORD, BIG = 2589, 15211, 2 ^ 20
WoW.items[CLOTH] = { class = 7, stack = 20 }
WoW.items[SWORD] = { class = 2, stack = 1 }

local GH = loadAddon()
local Store, Scan = GH.Store, GH.Scan
local P = "PvE:Horde"
local function priceOf(key) return (Store.Get(P, key)) end
local function chatHas(text)
    for _, line in ipairs(newChat()) do if line:find(text, 1, true) then return true end end
    return false
end

-- The link pattern the read uses agrees with the full parser.
for _, ids in ipairs({ {}, { 12718 }, { 12718, 12905 } }) do
    local link = WoW.link(SWORD, ids)
    local _, parsed = Store.ParseLink(link)
    eq(Scan.OneBonus(link), #parsed == 1 and parsed[1] or nil, #ids .. " bonus IDs: the read and the parser agree")
end
eq(Scan.OneBonus(nil), nil, "no link, no bonus ID")

WoW.ah.rows = {
    { id = CLOTH, count = 20, buyout = 2000, link = WoW.link(CLOTH) },           -- 100 each
    { id = CLOTH, count = 3, buyout = 271, link = WoW.link(CLOTH) },             -- 90.33: 91 each, the cheapest
    { id = CLOTH, count = 5, buyout = 0, link = WoW.link(CLOTH) },               -- bid only: skipped
    { id = CLOTH, count = 2, buyout = 600, link = WoW.link(CLOTH), all = false }, -- not all its info: still counts
    { id = SWORD, count = 1, buyout = 50000, link = WoW.link(SWORD, { 12718 }) },
    { id = SWORD, count = 1, buyout = 40000, link = WoW.link(SWORD, { 12905 }) },
    { id = SWORD, count = 1, buyout = 30000, link = nil },                       -- no link: the item only
    { id = BIG, count = 1, buyout = 100, link = WoW.link(BIG) },                 -- itemID too large: skipped
}

-- Not without the auction house.
local ok, why = Scan.Start()
check(not ok and why:find("open the auction house", 1, true), "no scan with the auction house closed")

-- Which auction house: a faction capital's only (docs/PLAN.md "Which auction house").
eq(Scan.NpcID("Creature-0-3110-0-1-8673-00004E1A2B"), 8673, "a creature GUID gives its NPC ID")
eq(Scan.NpcID("Player-3110-0A1B2C3D"), nil, "  a player's gives none")
eq(Scan.NpcID("Pet-0-3110-0-1-8673-0100A1B2C3"), nil, "  nor a pet's")
eq(Scan.NpcID(nil), nil, "  nor no GUID")
for _, case in ipairs({ { 9858, "9858" }, { 8661, "8661" }, { 257037, "257037" }, { nil, "unknown" } }) do
    WoW.npcAt(case[1])
    WoW.fire("AUCTION_HOUSE_SHOW")
    ok, why = Scan.Start()
    check(not ok and why:find("faction auction house only, for now (auctioneer " .. case[2] .. ")", 1, true),
        "no scan at auctioneer " .. case[2])
    local text, can = Scan.Status()
    check(not can and text:find("auctioneer " .. case[2], 1, true), "  the status line says why, the button is grey")
    eq(WoW.ah.calls, 0, "  and the server is never asked")
    WoW.fire("AUCTION_HOUSE_CLOSED")
end
for _, id in ipairs({ 9856, 8722, 15676, 15682, 15683 }) do   -- Grimful (Orgrimmar), Gullem (Thunder
    WoW.npcAt(id)                                             -- Bluff), Yarly, Cain, Naxxremis (Undercity)
    WoW.fire("AUCTION_HOUSE_SHOW")
    check(Scan.AtFactionHouse() and Scan.Auctioneer() == id, "auctioneer " .. id .. " is a faction house")
    WoW.fire("AUCTION_HOUSE_CLOSED")
end
-- /gh status agrees with the button at a goblin house (Codex on #22).
WoW.npcAt(9858)
WoW.fire("AUCTION_HOUSE_SHOW")
newChat()
SlashCmdList.GLASSHOUSE("status")
local said = table.concat(newChat(), " | ")
check(said:find("Next scan available: not at this auction house", 1, true)
    and said:find("auctioneer 9858, not a faction house", 1, true), "/gh status says no scan here at a goblin house")
WoW.fire("AUCTION_HOUSE_CLOSED")
WoW.npcAt(8673)

WoW.fire("AUCTION_HOUSE_SHOW")
ok = Scan.Start()
check(ok, "a scan starts with the auction house open")
eq(WoW.ah.calls, 1, "  one ReplicateItems")
eq(Scan.Phase(), "waiting", "  then it waits for the answer")
ok, why = Scan.Start()
check(not ok and why:find("already running", 1, true), "a second scan meanwhile is refused")
WoW.fire("REPLICATE_ITEM_LIST_UPDATE")
eq(Scan.Phase(), "waiting", "an event with no rows isn't the answer")

-- The answer: read over several frames (a 2 ms budget of 1 ms reads: 2
-- reads a frame, 64 rows), then saved.
WoW.ah.live = true
WoW.profileStep = 1
WoW.fire("REPLICATE_ITEM_LIST_UPDATE")
eq(Scan.Phase(), "reading", "the first event with rows starts the read")
eq(GH.db.lastScan, time(), "  the answered scan's time is kept for the throttle")
WoW.profileStep = 0.01
for _ = 1, 20 do WoW.tick() end
eq(Scan.Phase(), "idle", "read and saved")
eq(priceOf(CLOTH), 91, "the cheapest unit price, rounded up")
eq(priceOf(SWORD), 30000, "the item's price is its cheapest variant's, links or not")
eq(priceOf(Store.Key(SWORD, 12718)), 50000, "each variant has its own")
eq(priceOf(Store.Key(SWORD, 12905)), 40000, "  both of them")
eq(priceOf(BIG), nil, "an itemID of 2^20 is skipped")
check(chatHas("4 prices (4 new) from 8 auctions") , "the chat says what was saved")
local _, b = Store.Get(P, CLOTH)
check(b.src == "me" and b.by == "Karuzo Morphisto" and b.t == GetServerTime(), "  in a batch of ours, at server time")

-- A multi-frame read, counted: 400 rows at 2 reads a frame are several frames.
do
    local rows = {}
    for i = 1, 400 do rows[i] = { id = CLOTH, count = 1, buyout = 1000 + i } end
    WoW.ah.rows = rows
    WoW.epoch = WoW.epoch + 16 * 60
    Scan.Start()
    WoW.profileStep = 1
    WoW.fire("REPLICATE_ITEM_LIST_UPDATE")
    local frames = 0
    while Scan.Phase() == "reading" and frames < 100 do WoW.tick(); frames = frames + 1 end
    WoW.profileStep = 0.01
    check(frames > 3, "a large read spans several frames (" .. frames .. ")")
    for _ = 1, 5 do WoW.tick() end
    eq(priceOf(CLOTH), 1001, "  and finds the cheapest")
end

-- The throttle: 15 minutes after the last answered scan, ours or Auctionator's.
ok, why = Scan.Start()
check(not ok and why:find("next in 15 min", 1, true), "a scan right after the last is refused")
check(Scan.Status():find("Next scan available in 15:00", 1, true), "  the status line says when, to the second")
eq(Scan.Clock(754), "12:34", "the countdown reads minutes and seconds")
eq(Scan.Clock(0.2), "0:01", "  rounded up")
WoW.epoch = WoW.epoch + 15 * 60
eq(Scan.ReadyIn(), 0, "15 minutes later it is ready")
-- Auctionator saves the time it asked, answered or not (Codex on #13): a hint only.
Auctionator = { SavedState = { TimeOfLastReplicateScan = time() - 3 * 60 } }
eq(Scan.ReadyIn(), 0, "Auctionator's attempt 3 minutes ago doesn't block a scan")
local text, can = Scan.Status()
check(can and text:find("Auctionator asked 3 min ago", 1, true), "  the status line mentions it")
Auctionator.SavedState.TimeOfLastReplicateScan = time() - 16 * 60
check(not Scan.Status():find("Auctionator", 1, true), "  not after 15 minutes")
Auctionator = nil

-- No answer (throttled): the scan stops, nothing changes, the throttle stays.
WoW.epoch = WoW.epoch + 15 * 60
local last = GH.db.lastScan
WoW.ah.live = false
Scan.Start()
newChat()
WoW.advance(91)
eq(Scan.Phase(), "idle", "no answer in 90 s: the scan stops")
check(chatHas("No answer from the server"), "  and says so")
eq(GH.db.lastScan, last, "  an unanswered call doesn't count for the throttle")

-- The auction house closed during the read: stopped, nothing changed.
WoW.ah.rows = {}
for i = 1, 400 do WoW.ah.rows[i] = { id = CLOTH, count = 1, buyout = 5 } end
Scan.Start()
WoW.ah.live = true
WoW.profileStep = 1
WoW.fire("REPLICATE_ITEM_LIST_UPDATE")
WoW.tick()
eq(Scan.Phase(), "reading", "a read under way")
WoW.ah.live = false
WoW.fire("AUCTION_HOUSE_CLOSED")
WoW.profileStep = 0.01
eq(Scan.Phase(), "idle", "closing the auction house stops it")
check(chatHas("Nothing changed"), "  and says nothing changed")
for _ = 1, 5 do WoW.tick() end
eq(priceOf(CLOTH), 1001, "  the price is the last saved one")

-- Cancel: while reading, nothing changes; while saving, refused.
WoW.fire("AUCTION_HOUSE_SHOW")
WoW.epoch = WoW.epoch + 16 * 60
WoW.ah.rows = {}
for i = 1, 400 do WoW.ah.rows[i] = { id = CLOTH, count = 1, buyout = 7 } end
ok, why = Scan.Cancel()
check(not ok and why:find("no scan", 1, true), "nothing to cancel when idle")
Scan.Start()
WoW.ah.live = true
WoW.profileStep = 1
WoW.fire("REPLICATE_ITEM_LIST_UPDATE")
WoW.tick()
text, _, progress = Scan.Status()
check(progress > 0.3 and progress < 0.9 and text:find("Reading", 1, true), "reading: the bar is between 30 % and 90 %")
ok = Scan.Cancel()
WoW.profileStep = 0.01
check(ok and Scan.Phase() == "idle", "Cancel stops a read")
for _ = 1, 5 do WoW.tick() end
eq(priceOf(CLOTH), 1001, "  and nothing changed")
check(chatHas("Scan cancelled. Nothing changed."), "  it says so")
check(select(3, Scan.Status()) == nil, "  no bar once idle")

-- Cancelled while waiting, and the server answers anyway: its 15 minutes count.
WoW.epoch = WoW.epoch + 16 * 60
WoW.ah.live = false
Scan.Start()
text, _, progress = Scan.Status()
check(text:find("Waiting", 1, true) and progress >= 0 and progress <= 0.3, "waiting: the bar's first 30 %")
WoW.advance(5)
Scan.Cancel()
eq(Scan.ReadyIn(), 0, "a cancelled wait doesn't count yet")
-- The event names no request: no new call until the cancelled one is answered
-- or timed out (Codex on #13).
ok, why = Scan.Start()
check(not ok and why:find("cancelled scan may still be answered", 1, true), "  but no new scan while it may be answered")
text, can = Scan.Status()
check(not can and text:find("Waiting out the cancelled scan: 1:25", 1, true), "  the status line counts it down")
WoW.ah.live = true
WoW.fire("REPLICATE_ITEM_LIST_UPDATE")
eq(Scan.Phase(), "idle", "  the late answer isn't read")
eq(Scan.ReadyIn(), 15 * 60, "  but its 15 minutes count")
WoW.advance(91)

-- Cancelled while waiting, never answered: a scan can start at the call's own
-- deadline, and the old timer never ends the new call's listening.
WoW.epoch = WoW.epoch + 16 * 60
WoW.ah.live = false
Scan.Start()
WoW.advance(30)
Scan.Cancel()
WoW.advance(59)
check(not Scan.Start(), "a scan waits for the cancelled call's deadline")
WoW.advance(2)
ok = Scan.Start()
check(ok and Scan.Phase() == "waiting", "  then starts")
WoW.advance(10)
Scan.Cancel()
WoW.advance(70)                               -- past the first call's old timers
WoW.ah.live = true
WoW.fire("REPLICATE_ITEM_LIST_UPDATE")
eq(Scan.ReadyIn(), 15 * 60, "  the second cancelled call's late answer still counts")
check(Scan.Status():find("Next scan available in 15:00", 1, true), "  and the button waits")
WoW.advance(91)

-- Closed during the save: the save runs to the end.
WoW.fire("AUCTION_HOUSE_SHOW")
WoW.epoch = WoW.epoch + 16 * 60
WoW.ah.rows = {}
for i = 1, 300 do WoW.ah.rows[i] = { id = 50000 + i, count = 1, buyout = 3 } end
Scan.Start()
WoW.ah.live = true
WoW.fire("REPLICATE_ITEM_LIST_UPDATE")
WoW.tick()
eq(Scan.Phase(), "reading", "the first read done, the second waits for the next frame")
check(Scan.Status():find("Reading 2/2", 1, true), "  the status says the second read")
WoW.tick()
WoW.profileStep = 1
WoW.tick()
eq(Scan.Phase(), "saving", "a save under way")
ok, why = Scan.Cancel()
check(not ok and why:find("being saved", 1, true), "a save can't be cancelled")
check(select(3, Scan.Status()) >= 0.9, "saving: the bar's last 10 %")
WoW.ah.live = false
WoW.fire("AUCTION_HOUSE_CLOSED")
WoW.profileStep = 0.01
for _ = 1, 5 do WoW.tick() end
eq(Scan.Phase(), "idle", "the save ends with the auction house closed")
eq(priceOf(50300), 3, "  with every price in")


-- Market stats from a real read: the cheapest 15 % ranked, quantity and auctions.
WoW.fire("AUCTION_HOUSE_SHOW")
WoW.epoch = WoW.epoch + 16 * 60
local CANDLE, FLOOD = 17020, 3575
WoW.items[CANDLE] = { class = 15, stack = 20 }
WoW.items[FLOOD] = { class = 7, stack = 20 }
WoW.ah.rows = {}
-- 12 candle auctions, out of order, ties at the 8th: units 5..16 with stacks of 2.
local units = { 16, 9, 5, 14, 7, 12, 6, 11, 8, 13, 10, 15 }
for i, u in ipairs(units) do WoW.ah.rows[i] = { id = CANDLE, count = 2, buyout = 2 * u } end
WoW.ah.rows[#WoW.ah.rows + 1] = { id = CANDLE, count = 1, buyout = 12 }   -- a tie with the 8th's price, smaller stack
-- 60 single auctions in a shuffled order (units 100..6000): T = 9, so the value
-- is the 9 cheapest's average, 500 (8 would give 450, a different ratio), and
-- only if the second read keeps exactly the 9 cheapest whatever the order.
local TORCH = 6183
WoW.items[TORCH] = { class = 15, stack = 20 }
local order = {}
for i = 1, 60 do order[i] = 100 * (((i * 37) % 60) + 1) end
for _, u in ipairs(order) do WoW.ah.rows[#WoW.ah.rows + 1] = { id = TORCH, count = 1, buyout = u } end
-- A huge quantity: Q capped while staging, so an odd A stays exact (uncapped,
-- 9e9 units * 2^20 is past 2^53 and A's low bit is lost: Codex F8).
for i = 1, 3 do WoW.ah.rows[#WoW.ah.rows + 1] = { id = FLOOD, count = 3000000000, buyout = 3000000000 } end
WoW.ah.rows[#WoW.ah.rows + 1] = { id = SWORD, count = 1, buyout = 1234, link = WoW.link(SWORD, { 12718 }) }
Scan.Start()
WoW.ah.live = true
WoW.fire("REPLICATE_ITEM_LIST_UPDATE")
for _ = 1, 10 do WoW.tick() end
eq(Scan.Phase(), "idle", "a scan with market stats is saved")
local API = GH.API
local mv, mq, ma = API.GetMarket(CANDLE)
-- Q = 25, T = 4: the two cheapest stacks (5, 5, 6, 6) average 5.5 -> ratio 19 -> 5.5 copper rounded.
check(mq == 25 and ma == 13, "quantity 25 in 13 auctions")
eq(mv, math.floor(5 * 1.005 ^ 19 + 0.5), "  the market value is the cheapest 15 %'s, decoded")
eq(math.floor(GH.db.stats[P][CANDLE] / 2 ^ 43), 19, "  saved as ratio 19 (5.5 over 5: T from Q = 25, not A = 13)")
local tv, tq, ta = API.GetMarket(TORCH)
check(tq == 60 and ta == 60, "60 single auctions")
eq(tv, math.floor(100 * 1.005 ^ math.floor(math.log(500 / 100) / math.log(1.005) + 0.5) + 0.5),
    "  the market value is the 9 cheapest's average (15 %), whatever the order")
local _, fq, fa = API.GetMarket(FLOOD)
check(fq == Store.Q_MAX and fa == 3, "a quantity over the cap stays capped, with its 3 auctions exact")
local _, sq = API.GetMarket(WoW.link(SWORD, { 12718 }))
check(sq ~= nil, "a variant's link gives its item's figures")
eq(GH.db.stats[P][Store.Key(SWORD, 12718)], nil, "  variants get no stats of their own")
check(GH.db.scanReport.heapMax >= 1 and GH.db.scanReport.ranked >= GH.db.scanReport.heapMax,
    "the scan reports the ranked auctions held (at once and in one item)")
eq(GH.db.scanReport.items, 4, "the scan counts its distinct items as it tallies them (candle, torch, flood, sword)")
local report = GH.db.scanReport
check(report.skipped ~= nil and report.noItem ~= nil, "the scan reports the rows it skipped and those without an item")
check(report and report.rows == #WoW.ah.rows and report.peakKB >= 0 and report.maxMs >= 0,
    "the scan keeps its measurements (rows, memory, longest frame)")
WoW.fire("AUCTION_HOUSE_CLOSED")

-- Codex F4: the auction house closed during the second read: nothing changed.
WoW.fire("AUCTION_HOUSE_SHOW")
WoW.epoch = WoW.epoch + 16 * 60
local genBefore = GH.db.gen[P]
local candleBefore = { API.GetMarket(CANDLE) }
WoW.ah.rows = {}
for i = 1, 300 do WoW.ah.rows[i] = { id = CANDLE, count = 1, buyout = 1 } end
Scan.Start()
WoW.ah.live = true
WoW.fire("REPLICATE_ITEM_LIST_UPDATE")
WoW.tick()
WoW.profileStep = 1
WoW.tick()
check(Scan.Phase() == "reading" and Scan.Status():find("Reading 2/2", 1, true), "partway through the second read")
WoW.ah.live = false
WoW.fire("AUCTION_HOUSE_CLOSED")
WoW.profileStep = 0.01
eq(Scan.Phase(), "idle", "  closing the auction house stops it")
eq(GH.db.gen[P], genBefore, "  no new generation")
eq(select(2, API.GetMarket(CANDLE)), candleBefore[2], "  the candle's figures unchanged")
WoW.advance(91)

-- Codex F4: PLAYER_LOGOUT after the first save slice still writes the stats.
WoW.fire("AUCTION_HOUSE_SHOW")
WoW.epoch = WoW.epoch + 16 * 60
WoW.ah.rows = {}
for i = 1, 3000 do WoW.ah.rows[i] = { id = 70000 + i, count = 4, buyout = 8 } end
Scan.Start()
WoW.ah.live = true
WoW.fire("REPLICATE_ITEM_LIST_UPDATE")
local guard = 0
while Scan.Phase() == "reading" and guard < 200 do WoW.tick(); guard = guard + 1 end
WoW.profileStep = 1
WoW.tick()
eq(Scan.Phase(), "saving", "a big save under way")
WoW.fire("PLAYER_LOGOUT")
local allStats = true
for i = 1, 3000 do
    local _, q, a = API.GetMarket(70000 + i)
    if q ~= 4 or a ~= 1 then allStats = false end
end
check(allStats, "  the logout's finish writes every item's stats from its ranked auctions")
WoW.profileStep = 0.01
WoW.fire("AUCTION_HOUSE_CLOSED")
for _ = 1, 3 do WoW.tick() end

-- /gh price with a name says what it takes (the owner typed "Linen Cloth").
newChat()
SlashCmdList.GLASSHOUSE("price Linen Cloth")
local said = table.concat(newChat(), " | ")
check(said:find("takes an item link", 1, true) and not said:find("no price for", 1, true),
    "/gh price with a name explains it takes a link or an itemID")
newChat()
SlashCmdList.GLASSHOUSE("price 999999")
said = table.concat(newChat(), " | ")
check(said:find("no price for 999999", 1, true), "  an itemID never seen: no price")

-- Codex on #23: the longest frame includes the end of a read (a slow memory reading).
WoW.fire("AUCTION_HOUSE_SHOW")
WoW.epoch = WoW.epoch + 16 * 60
WoW.ah.rows = {}
for i = 1, 10 do WoW.ah.rows[i] = { id = 80000 + i, count = 1, buyout = 5 } end
local realUpdate = UpdateAddOnMemoryUsage
UpdateAddOnMemoryUsage = function() WoW.profileMs = WoW.profileMs + 50 end
Scan.Start()
WoW.ah.live = true
WoW.fire("REPLICATE_ITEM_LIST_UPDATE")
for _ = 1, 6 do WoW.tick() end
UpdateAddOnMemoryUsage = realUpdate
eq(Scan.Phase(), "idle", "a small scan saved")
check(GH.db.scanReport.maxMs >= 50, "  the longest frame counts a read's end (50 ms memory reading)")
WoW.fire("AUCTION_HOUSE_CLOSED")

-- Codex on #23: a variant's price older than its item's figures. Scan 1 lists the
-- sword's variant with its link; scan 2 lists it without one, so only the item's
-- price and figures are new.
local VARIANT = WoW.link(SWORD, { 12761 })
WoW.fire("AUCTION_HOUSE_SHOW")
WoW.epoch = WoW.epoch + 16 * 60
WoW.ah.rows = { { id = SWORD, count = 1, buyout = 7000, link = VARIANT } }
Scan.Start()
WoW.ah.live = true
WoW.fire("REPLICATE_ITEM_LIST_UPDATE")
for _ = 1, 6 do WoW.tick() end
WoW.fire("AUCTION_HOUSE_CLOSED")
WoW.advance(3600)
WoW.fire("AUCTION_HOUSE_SHOW")
WoW.epoch = WoW.epoch + 16 * 60
WoW.ah.rows = { { id = SWORD, count = 1, buyout = 6000 } }
Scan.Start()
WoW.ah.live = true
WoW.fire("REPLICATE_ITEM_LIST_UPDATE")
for _ = 1, 6 do WoW.tick() end
WoW.fire("AUCTION_HOUSE_CLOSED")
local vCopper, vSeen, vExact = API.GetPrice(VARIANT)
local _, _, _, mSeen = API.GetMarket(VARIANT)
check(vCopper == 7000 and vExact and mSeen > vSeen, "a variant's price can be older than its item's figures")
newChat()
SlashCmdList.GLASSHOUSE("price " .. VARIANT)
local saidV = table.concat(newChat(), " | ")
check(saidV:find("with a buyout in 1 auction (the item's, seen", 1, true),
    "  /gh price then gives the figures' own age, and says they count buyouts")
newChat()
SlashCmdList.GLASSHOUSE("price " .. SWORD)
saidV = table.concat(newChat(), " | ")
check(saidV:find("with a buyout in 1 auction.", 1, true) and not saidV:find("the item's, seen", 1, true),
    "  for the item itself, one age")

-- Codex on #23: the store refusing the save on the read's last frame ends the
-- scan cleanly, with no error from timing the frame afterwards.
WoW.fire("AUCTION_HOUSE_SHOW")
WoW.epoch = WoW.epoch + 16 * 60
WoW.ah.rows = { { id = 90001, count = 1, buyout = 5 } }
local realBegin = Store.Begin
Store.Begin = function() return nil, "no free batch slot" end
Scan.Start()
WoW.ah.live = true
WoW.fire("REPLICATE_ITEM_LIST_UPDATE")
newChat()
local okTicks, err = pcall(function() for _ = 1, 4 do WoW.tick() end end)
Store.Begin = realBegin
check(okTicks, "a refused save raises no error: " .. tostring(err))
eq(Scan.Phase(), "idle", "  the scan ends")
check(table.concat(newChat(), " | "):find("couldn't be saved (no free batch slot)", 1, true), "  and says why")
eq(priceOf(90001), nil, "  nothing saved")
WoW.fire("AUCTION_HOUSE_CLOSED")

done("test_scan")
