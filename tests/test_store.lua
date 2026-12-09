-- The store (docs/PLAN.md "Data model", the commit and the writer): packing,
-- keys, links, the partition, the merge rule, batch counts, generations, one
-- writer per partition, and a commit finished at PLAYER_LOGOUT.
dofile("tests/wow_stubs.lua")
dofile("tests/harness.lua")

local GH = loadAddon()
local Store = GH.Store

-- Packing: 37 bits of copper, 16 of slot; the largest is exactly 2^53 - 1.
eq(Store.Pack(Store.MAX_COPPER, 65535), 2 ^ 53 - 1, "the largest packed price is 2^53 - 1")
local c, s = Store.Unpack(2 ^ 53 - 1)
eq(c, Store.MAX_COPPER, "  its copper comes back")
eq(s, 65535, "  and its slot")
c, s = Store.Unpack(Store.Pack(123456789, 7))
check(c == 123456789 and s == 7, "an ordinary price round-trips")
eq(Store.Pack(Store.MAX_COPPER + 1, 1), nil, "a price over 37 bits doesn't pack")
eq(Store.Pack(-1, 1), nil, "  nor a negative one")
eq(Store.Pack(1.5, 1), nil, "  nor a fraction")

-- Keys: itemID + 2^20 * bonusID.
eq(Store.Key(2589), 2589, "an item's key is its itemID")
eq(Store.Key(2589, 12718), 2589 + 2 ^ 20 * 12718, "a variant's key adds 2^20 * its bonus ID")
local id, bonus = Store.SplitKey(Store.Key(288206, 13178))
check(id == 288206 and bonus == 13178, "  and splits back")
eq(Store.Key(2 ^ 20), nil, "an itemID of 2^20 has no key")
eq(Store.Key(0), nil, "  nor 0")
eq(Store.Key(2589, -1), nil, "  nor a negative bonus ID")
eq(Store.Key("2589"), nil, "  nor a string")

-- Links.
local base, variant = Store.KeysFor(WoW.link(15211, { 12718 }))
check(base == 15211 and variant == Store.Key(15211, 12718), "a link with one bonus ID asks for its variant and its item")
base, variant = Store.KeysFor(WoW.link(15211))
check(base == 15211 and variant == nil, "a link with none asks for its item")
base, variant = Store.KeysFor(WoW.link(15211, { 12718, 12719 }))
check(base == 15211 and variant == nil, "a link with two (never seen) asks for its item only")
eq(Store.KeysFor(2589), 2589, "an itemID asks for itself")
eq(Store.KeysFor("2589"), 2589, "  so does an itemID in a string")
eq(Store.KeysFor("item:2589"), 2589, "  and a bare item string")
eq(Store.KeysFor("Linen Cloth"), nil, "a name asks for nothing")
eq(Store.KeysFor({}), nil, "  nor a table")
-- A bonus count that doesn't match the IDs present (Codex on #13).
local head = "item:15211" .. string.rep(":", 11)
eq(Store.KeysFor(head .. ":99999999999"), nil, "a huge bonus count with no IDs asks for nothing, at once")
eq(Store.KeysFor(head .. ":1"), nil, "  nor a count of 1 with its ID cut off")
eq(Store.KeysFor(head .. ":2:12718"), nil, "  nor a count of 2 with one ID")
eq(Store.KeysFor(head .. ":-1"), nil, "  nor a negative count")
eq(Store.KeysFor(head .. ":1:"), nil, "  nor an empty ID")
base, variant = Store.KeysFor(head .. ":0")
check(base == 15211 and variant == nil, "a count of 0 asks for its item")
base, variant = Store.KeysFor(head .. ":1:12718")
check(base == 15211 and variant == Store.Key(15211, 12718), "  and a count of 1 that ends the string, for its variant")

-- The merge rule.
check(Store.Beats({ t = 2, by = "B" }, { t = 1, by = "A" }), "the newer batch wins")
check(not Store.Beats({ t = 1, by = "A" }, { t = 2, by = "B" }), "  the older loses")
check(Store.Beats({ t = 1, by = "A" }, { t = 1, by = "B" }), "the same time: the lower scanner name wins")
check(not Store.Beats({ t = 1, by = "B" }, { t = 1, by = "A" }), "  the higher loses")
check(not Store.Beats({ t = 1, by = "A" }, { t = 1, by = "A" }), "the same batch again changes nothing")

-- The partition.
local function partitionWith(rules, faction)
    GH._test.resetStore()
    WoW.rules = rules
    WoW.player.faction = faction
    return Store.Partition()
end
eq(partitionWith({ [10] = false, [214] = false, [213] = false }, "Horde"), "PvE:Horde", "PvE Horde")
eq(partitionWith({ [10] = false, [214] = false, [213] = true }, "Alliance"), "PvP:Alliance", "PvP Alliance")
eq(partitionWith({ [10] = false, [214] = true, [213] = true }, "Horde"), "RP-PvP:Horde", "RP and PvP: RP-PvP")
eq(partitionWith({ [10] = true, [214] = false, [213] = true }, "Horde"), "Hardcore:Horde", "Hardcore first")
eq(partitionWith({ [10] = false, [214] = nil, [213] = false }, "Horde"), nil, "a rule the client doesn't answer: none")
eq(partitionWith({ [10] = false, [214] = false, [213] = false }, "Neutral"), nil, "no faction yet: none")
eq(partitionWith({ [10] = false, [214] = false, [213] = false }, "Horde"), "PvE:Horde", "back to PvE Horde")
WoW.player.faction = "Alliance"
eq(Store.Partition(), "PvE:Horde", "  kept once known")
WoW.player.faction = "Horde"

-- Commits.
local P = "PvE:Horde"
local db = GH.db
local function commit(staging, t, by)
    local cm = assert(Store.Begin(P, staging, { t = t, by = by, src = "me" }))
    eq(cm:Step(nil), true, "  the commit runs to the end")
    return cm
end
local function priceOf(key) local cp, b = Store.Get(P, key); return cp, b end
local function batches()
    local n = 0
    for _ in pairs(db.batches[P]) do n = n + 1 end
    return n
end

local c1 = commit({ [10] = 100, [20] = 200 }, 1000, "Karuzo")
local cp, b = priceOf(10)
check(cp == 100 and b.t == 1000 and b.by == "Karuzo" and b.src == "me", "a scan's price is stored with its batch")
eq(b.n, 2, "  the batch counts its two prices")
eq(db.gen[P], 1, "  the generation is 1")
check(c1.set == 2 and c1.added == 2, "  two set, two new")

commit({ [10] = 50 }, 2000, "Karuzo")
eq(priceOf(10), 50, "a newer scan replaces a price")
eq(priceOf(20), 200, "  and keeps one it didn't list")
local _, b10 = priceOf(10)
local _, b20 = priceOf(20)
check(b10.n == 1 and b20.n == 1, "  each batch counts one price")
eq(db.gen[P], 2, "  generation 2")

local c3 = commit({ [20] = 10 }, 900, "Karuzo")
eq(priceOf(20), 200, "an older batch doesn't replace a price")
eq(c3.kept, 1, "  it is counted as kept")
eq(batches(), 2, "  and its empty batch is dropped")
eq(db.gen[P], 3, "  the generation still moves")

commit({ [20] = 30 }, 1000, "Zed")
eq(priceOf(20), 200, "the same time, a higher scanner name: kept")
commit({ [20] = 40 }, 1000, "Abe")
eq(priceOf(20), 40, "the same time, a lower scanner name: replaced")
eq(batches(), 2, "the batch whose last price was replaced is dropped")
commit({ [20] = 99 }, 1000, "Abe")
eq(priceOf(20), 40, "the same batch replayed changes nothing")

local over = commit({ [30] = Store.MAX_COPPER + 1 }, 3000, "Karuzo")
eq(priceOf(30), nil, "a price over 37 bits is skipped")
eq(over.set, 0, "  and not counted as set")

-- A commit in slices: the batch first, the generation last; one writer.
local big = {}
for k = 1001, 1200 do big[k] = k end
local genBefore = db.gen[P]
local cm = assert(Store.Begin(P, big, { t = 5000, by = "Karuzo", src = "me" }))
eq(cm:Step(0.001), false, "a slice of a big commit isn't the end")
check(cm.set > 0 and cm.set < 200, "  it merged part of it (" .. cm.set .. ")")
eq(db.gen[P], genBefore, "  the partition's generation hasn't moved")
eq(db.batches[P][cm.slot].gen, genBefore + 1, "  but its batch record already carries the next")
check(Store.Busy(P), "  the writer is held")
local again, why = Store.Begin(P, { [1] = 1 }, { t = 6000, by = "Karuzo", src = "me" })
check(again == nil and why == "busy", "a second commit is refused while the first runs")
local ran = false
Store.WhenFree(P, function() ran = true end)
check(not ran, "work for the writer waits")
while not cm:Step(0.001) do end
check(ran, "  and runs once the commit ends")
eq(db.gen[P], genBefore + 1, "the generation moves at the end")
check(not Store.Busy(P), "  and the writer is free")
local now = false
Store.WhenFree(P, function() now = true end)
check(now, "work for a free writer runs at once")

-- PLAYER_LOGOUT finishes a commit before the SavedVariables are written,
-- without publishing.
local published = 0
GH.API.RegisterCallback("test", function() published = published + 1 end)
local late = {}
for k = 2001, 2300 do late[k] = 7 end
local cl = assert(Store.Begin(P, late, { t = 7000, by = "Karuzo", src = "me" }))
cl:Step(0.001)
check(cl.set < 300, "a commit is half done")
WoW.fire("PLAYER_LOGOUT")
eq(cl.set, 300, "PLAYER_LOGOUT merged the rest")
eq(priceOf(2300), 7, "  every price is in")
check(not Store.Busy(P), "  the writer is free")
eq(published, 0, "  and nothing was published during the logout")
eq(cl:Step(nil), true, "a finished commit stays finished")
eq(cl.set, 300, "  without merging again")
GH.API.UnregisterCallback("test")

-- Mutation: a commit finished by its own Step must not merge twice.
local twice = assert(Store.Begin(P, { [40] = 1, [41] = 1 }, { t = 8000, by = "Karuzo", src = "me" }))
twice:Step(nil)
twice:Finish()
eq(twice.set, 2, "Finish after Step adds nothing")


-- Market stats (docs/PLAN.md "Market stats"): the ranking, the market value, the packing.
-- An item's auctions ranked in arrival order, with Q their units (or `q`).
local function market(list, q)
    local h, sum, total, lowest = {}, 0, 0, nil
    for _, u in ipairs(list) do total = total + u[2] end
    local t = Store.Target(q or total)
    for _, u in ipairs(list) do
        sum = Store.RankAdd(h, Store.PackSample(u[1], u[2]), t, sum)
        if not lowest or u[1] < lowest then lowest = u[1] end
    end
    return Store.MarketValue(h, sum, t, lowest), h, sum
end
eq(Store.Target(1), 1, "T: Q = 1 needs 1 unit")
eq(Store.Target(20), 3, "  Q = 20 needs 3")
eq(Store.Target(10627), 1595, "  linen's 10 627 need 1 595")
eq(market({ { 500, 1 } }), 500, "Q = 1: its unit price")
eq(market({ { 70, 20 } }), 70, "one auction: its unit price")
-- 1 at 1g under 199 at 10g: T = 30, 1 + 29 units.
eq(market({ { 100000, 199 }, { 10000, 1 } }), 97000, "the cheapest 15 %: 1 at 1g and 29 of the 10g stack average 9g 70s")
-- The dearest kept auction gives only the units still needed: T = 3 of Q = 20.
local mv, h = market({ { 90, 8 }, { 40, 10 }, { 10, 2 } })
eq(mv, 20, "  the dearest kept auction gives only what's still needed ((2*10 + 1*40) / 3)")
eq(#h, 2, "  and the 90c stack isn't kept")
-- Linen-like: 415 stacks of ~25, the cheapest 15 % runs far past 8 auctions.
local linen = {}
for i = 1, 400 do linen[i] = { 20 + math.floor(i / 10), 25 } end
mv, h = market(linen)
check(#h > 8 and mv > 20, "a commodity's 15 % spans more than 8 auctions and lies above the lowest")
eq(#h, 60, "  exactly the 60 stacks that cover T = 1 500")
-- The same stacks arriving dearest first: the evictions stop at exactly 60.
local reversed = {}
for i = 1, 400 do reversed[i] = linen[401 - i] end
local mvR, hR = market(reversed)
check(#hR == 60 and mvR == mv, "  arriving dearest first: the same 60 stacks, the same value")
-- Fewer units than T (the rows changed between the reads): every auction, averaged.
local gear = {}
for i = 1, 8 do gear[i] = { 100 * i, 1 } end
mv, h = market(gear, 200)
check(mv == 450 and #h == 8, "covering less than T: all of them, averaged")
-- Codex F1: 56 auctions of 8 192 at 2^37 - 3: the average is the lowest, exactly.
local dear = {}
for i = 1, 56 do dear[i] = { Store.MAX_COPPER - 2, 8192 } end
mv = market(dear)
eq(mv, Store.MAX_COPPER - 2, "equal prices near 2^37 average to exactly the lowest")
check(Store.PackStats(mv, Store.MAX_COPPER - 2, 458752, 56) ~= nil, "  and their stats pack")
-- A count over 65 535 counts as 65 535 (the stated clip).
eq(Store.PackSample(1, 70000) % 65536, 65535, "a count over 65 535 is clipped in its sample")
-- Codex F3: a cheap stack arriving last evicts many singles in one row.
local flood = {}
for i = 1, 300 do flood[i] = { 50 + i, 1 } end
flood[301] = { 10, 2000 }
mv, h = market(flood)
check(#h == 1 and mv == 10, "a cheap big stack arriving last replaces every single it covers")

-- The heap against a full sort: random streams, ties, oversized stacks.
math.randomseed(12345)
local bad = 0
for trial = 1, 400 do
    local list, n = {}, math.random(1, 60)
    for i = 1, n do
        local count = math.random(1, 10) == 1 and math.random(60000, 80000) or math.random(1, 20)
        list[i] = { math.random(1, 12) * 5, count }
    end
    local total = 0
    for _, u in ipairs(list) do total = total + u[2] end
    local q = math.random(1, 3) == 1 and math.random(1, total) or total
    local t = Store.Target(q)
    local got = market(list, q)
    -- Expected: sort the clipped samples, take t units.
    local sorted = {}
    for i, u in ipairs(list) do sorted[i] = Store.PackSample(u[1], u[2]) end
    table.sort(sorted)
    local taken, cost = 0, 0
    for _, v in ipairs(sorted) do
        local c = v % 65536
        local take = math.min(c, t - taken)
        taken, cost = taken + take, cost + take * ((v - c) / 65536)
        if taken >= t then break end
    end
    local want = cost / taken
    if math.abs(got - want) > 1e-9 * want then bad = bad + 1 end
end
eq(bad, 0, "the heap's value matches a full sort on 400 random streams")

local function unpackStats(v, lowest) return { Store.UnpackStats(v, lowest) } end
local v = Store.PackStats(97000, 10000, 200, 2)
local m = unpackStats(v, 10000)
check(m[1] == 97213 and m[2] == 200 and m[3] == 2, "9g 70s over 1g decodes to 97 213 (ratio 456), 200 in 2 auctions")
eq(unpackStats(Store.PackStats(500, 500, 1, 1), 500)[1], 500, "a market at the lowest decodes to it")
m = unpackStats(Store.PackStats(100 * 200, 100, 5, 2), 100)
check(m[1] == nil and m[2] == 5 and m[3] == 2, "over ~163x the lowest: saturated, no market value, Q and A kept")
eq(Store.PackStats(1023 * 1, 1, Store.Q_MAX + 5, Store.A_MAX + 5) <= 2 ^ 53 - 1, true, "  capped Q and A stay in 53 bits")
eq(Store.PackStats(10 ^ 9, 1, Store.Q_MAX, Store.A_MAX), 2 ^ 53 - 1, "the largest stats number is exactly 2^53 - 1")
m = unpackStats(Store.PackStats(100, 100, Store.Q_MAX, 3), 100)
check(m[2] == Store.Q_MAX and m[3] == 3, "Q at its cap keeps an odd A exact")
eq(Store.PackStats(99, 100, 1, 1), nil, "a market below the lowest doesn't pack")

-- Stats belong to the price's batch.
local SP = "PvE:Alliance"
local function statsOf(key) return GH.db.stats[SP] and GH.db.stats[SP][key] end
local function commitWithStats(t, staging, st)
    local cm = assert(Store.Begin(SP, staging, { t = t, by = "Karuzo", src = "me" },
        st and function(key) return st[key] end))
    cm:Step(nil)
end
commitWithStats(9000, { [2589] = 100, [2590] = 50 }, { [2589] = 111, [2590] = 222 })
check(statsOf(2589) == 111 and statsOf(2590) == 222, "a commit writes each key's stats with its price")
commitWithStats(8000, { [2589] = 90 }, { [2589] = 333 })
eq(statsOf(2589), 111, "  an older batch's price loses, and its stats don't replace the newer")
commitWithStats(9500, { [2590] = 40 }, nil)
eq(statsOf(2590), nil, "  a newer price without stats clears the old stats")
local mk, q, a = Store.GetStats(SP, 2589)
check(q ~= nil, "GetStats reads a key's stats")
eq(Store.GetStats(SP, 2590), nil, "  and nil without them")
-- PLAYER_LOGOUT after one slice: Finish writes the remaining keys' stats.
local many, st = {}, {}
for i = 1, 3000 do many[60000 + i] = 7; st[60000 + i] = 444 end
local cm = assert(Store.Begin(SP, many, { t = 9900, by = "Karuzo", src = "me" }, function(key) return st[key] end))
cm:Step(0.001)
check(statsOf(63000) == nil or statsOf(60001) == nil, "a slice leaves keys unmerged")
Store.FinishAll()
local all = true
for i = 1, 3000 do if statsOf(60000 + i) ~= 444 then all = false end end
check(all, "  the logout's Finish writes every remaining key's stats")

done("test_store")
