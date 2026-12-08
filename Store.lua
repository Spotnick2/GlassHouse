-- Store.lua: the prices (docs/PLAN.md "Data model", "Scan" commit and writer).
--
-- GlassHouseDB.prices[partition][key] = unitCopper * 65536 + slot: one number
-- per item, never a table (measured: 1.8 MB for 25 178 prices on the client,
-- docs/FOREVER-PROBE.md). The slot points at the batch that set the price,
-- GlassHouseDB.batches[partition][slot] = { t, by, src, gen, n }: its server
-- time, who scanned it, where it came from ("me", "alt", "guild"), the
-- partition's generation it belongs to, and how many prices point at it. A
-- batch goes when its last price is replaced.
--
-- Every change to a partition goes through its writer, one at a time: a commit
-- writes its batch record first, merges its prices a slice at a time (readers
-- may see old and new prices side by side, each with a valid batch), then bumps
-- the partition's generation and publishes. A PLAYER_LOGOUT during a commit
-- finishes it before the SavedVariables are written, so a half-merged scan is
-- never saved.

local ADDON = ...
GlassHouse = GlassHouse or {}
local GH = GlassHouse

local Store = {}
GH.Store = Store

local SLOTS = 65536
local MAX_COPPER = 2 ^ 37 - 1              -- 1 374 389 gold: no auction costs more
local ITEMS = 2 ^ 20                       -- itemIDs below this (the largest seen: 288 206)
local BONUSES = 2 ^ 32                     -- so a key stays below 2^52
Store.MAX_COPPER = MAX_COPPER

--------------------------------------------------------------------------------
-- The pure part: packing, keys, links. No client API.
--------------------------------------------------------------------------------

-- copper and slot in one number, or nil when the copper doesn't fit.
function Store.Pack(copper, slot)
    if type(copper) ~= "number" or copper < 0 or copper > MAX_COPPER or copper % 1 ~= 0 then return nil end
    return copper * SLOTS + slot
end

function Store.Unpack(v)
    local slot = v % SLOTS
    return (v - slot) / SLOTS, slot
end

-- The key of an item (bonusID nil or 0) or of one of its variants: the
-- variant's one bonus ID (measured, run #939: weapons and armor carry one or
-- none; the suffixes are 12718-12761 and 12905-12920). nil when out of range.
function Store.Key(itemID, bonusID)
    if type(itemID) ~= "number" or itemID < 1 or itemID >= ITEMS or itemID % 1 ~= 0 then return nil end
    bonusID = bonusID or 0
    if type(bonusID) ~= "number" or bonusID < 0 or bonusID >= BONUSES or bonusID % 1 ~= 0 then return nil end
    return itemID + ITEMS * bonusID
end

function Store.SplitKey(key)
    local itemID = key % ITEMS
    return itemID, (key - itemID) / ITEMS
end

-- An item string's fields after "item:": the itemID, then 11 fields, then the
-- count of bonus IDs and the IDs (the order Auctionator's Forever fallback
-- rebuilds). Returns the itemID and the list of bonus IDs, or nil. A string
-- whose bonus count doesn't match the IDs it holds is nil: the count is
-- checked against the fields present before any is read.
function Store.ParseLink(link)
    if type(link) ~= "string" then return nil end
    local s = link:match("item:([%-%d:]*)")
    if not s then return nil end
    local f, i = {}, 0
    for v in (s .. ":"):gmatch("([^:]*):") do i = i + 1; f[i] = v end
    local itemID = tonumber(f[1] or "")
    if not itemID then return nil end
    local ids = {}
    local count = (f[13] == nil or f[13] == "") and 0 or tonumber(f[13])   -- "item:2589" has none
    if not count or count < 0 or count % 1 ~= 0 or (count > 0 and 13 + count > i) then return nil end
    for k = 1, count do
        local v = tonumber(f[13 + k])
        if not v then return nil end
        ids[k] = v
    end
    return itemID, ids
end

-- The keys an item asks for: its base key, and the variant's key when the
-- link carries exactly one bonus ID. A link with two or more (never seen)
-- asks for the base price only.
function Store.KeysFor(item)
    if type(item) == "number" then return Store.Key(item) end
    if type(item) ~= "string" then return nil end
    local plainID = tonumber(item)
    if plainID then return Store.Key(plainID) end
    local itemID, ids = Store.ParseLink(item)
    if not itemID then return nil end
    local base = Store.Key(itemID)
    if not base then return nil end
    if #ids == 1 then return base, Store.Key(itemID, ids[1]) end
    return base
end

-- Batch a beats batch b: newer time, then the lower scanner name. The same
-- time and scanner is the same batch: no change (a replay).
function Store.Beats(a, b)
    if not b then return true end
    if a.t ~= b.t then return a.t > b.t end
    return (a.by or "") < (b.by or "")
end

--------------------------------------------------------------------------------
-- The partition: ruleset and faction (docs/PLAN.md "Market scope"; measured,
-- run #666: one auction house per faction, shared by the hidden PvE servers).
--------------------------------------------------------------------------------

local RULES = { { "HardcoreRuleset", 10 }, { "RPRuleset", 214 }, { "PvPRuleset", 213 } }

local function plain(v)
    if issecretvalue and issecretvalue(v) then return nil end
    return v
end

-- The ruleset, or nil when the client doesn't say (then nothing is stored).
-- Hardcore first; RP and PvP together are RP-PvP (porting guide :1062-1073).
function Store.Ruleset()
    local fn = C_GameRules and C_GameRules.IsGameRuleActive
    if type(fn) ~= "function" then return nil end
    local on = {}
    for _, r in ipairs(RULES) do
        local id = Enum and Enum.GameRule and Enum.GameRule[r[1]] or r[2]
        local ok, v = pcall(fn, id)
        v = ok and plain(v)
        if type(v) ~= "boolean" then return nil end
        on[r[1]] = v
    end
    if on.HardcoreRuleset then return "Hardcore" end
    if on.RPRuleset and on.PvPRuleset then return "RP-PvP" end
    if on.RPRuleset then return "RP" end
    if on.PvPRuleset then return "PvP" end
    return "PvE"
end

-- "PvE:Horde", or nil until both are known. Kept once known: neither changes
-- during a session.
local partition
function Store.Partition()
    if partition then return partition end
    local rs = Store.Ruleset()
    local faction = plain(UnitFactionGroup("player"))
    if rs and (faction == "Horde" or faction == "Alliance") then partition = rs .. ":" .. faction end
    return partition
end

--------------------------------------------------------------------------------
-- Reading.
--------------------------------------------------------------------------------

local function db() return GH.db end

local function tables(p, create)
    local d = db()
    if not d then return nil end
    if create then
        d.prices[p] = d.prices[p] or {}
        d.batches[p] = d.batches[p] or {}
        d.gen[p] = d.gen[p] or 0
    end
    return d.prices[p], d.batches[p]
end

-- copper, batch for one key of a partition, or nil.
function Store.Get(p, key)
    local prices, batches = tables(p)
    local v = prices and key and prices[key]
    if not v then return nil end
    local copper, slot = Store.Unpack(v)
    return copper, batches[slot]
end

-- The newest batch of a partition, or nil.
function Store.Newest(p)
    local _, batches = tables(p)
    local newest
    for _, b in pairs(batches or {}) do
        if not newest or b.t > newest.t then newest = b end
    end
    return newest
end

-- How many prices and batches a partition holds.
function Store.Count(p)
    local prices, batches = tables(p)
    local n, m = 0, 0
    for _ in pairs(prices or {}) do n = n + 1 end
    for _ in pairs(batches or {}) do m = m + 1 end
    return n, m
end

--------------------------------------------------------------------------------
-- The writer: one commit at a time per partition.
--------------------------------------------------------------------------------

local active = {}      -- partition -> the commit holding its writer
local waiting = {}     -- partition -> functions to run once it is free

function Store.Busy(p) return active[p] ~= nil end

-- Runs fn now if the partition's writer is free, else once it is.
function Store.WhenFree(p, fn)
    if not active[p] then return fn() end
    waiting[p] = waiting[p] or {}
    table.insert(waiting[p], fn)
end

local function freeSlot(batches)
    for slot = 1, SLOTS - 1 do
        if not batches[slot] then return slot end
    end
    return nil
end

local Commit = {}
Commit.__index = Commit

-- A commit of `staging` (key -> unit copper) as one batch { t, by, src }.
-- Returns it, or nil and why. Step it with :Step(ms) until it returns true.
function Store.Begin(p, staging, batch)
    if active[p] then return nil, "busy" end
    local prices, batches = tables(p, true)
    local slot = freeSlot(batches)
    if not slot then return nil, "no free batch slot" end
    local gen = db().gen[p] + 1
    -- (1) the batch record first, its generation not yet the partition's.
    local record = { t = batch.t, by = batch.by, src = batch.src, gen = gen, n = 0 }
    batches[slot] = record
    local c = setmetatable({ p = p, prices = prices, batches = batches, staging = staging, slot = slot,
        record = record, gen = gen, set = 0, kept = 0, added = 0 }, Commit)
    active[p] = c
    return c
end

-- Merges one price. The newer batch wins; the loser's count goes down, and
-- a batch with no price left is dropped.
function Commit:Merge(key, copper)
    local packed = Store.Pack(copper, self.slot)
    if not packed then return end
    local old = self.prices[key]
    if old then
        local _, oldSlot = Store.Unpack(old)
        local ob = self.batches[oldSlot]
        if ob and not Store.Beats(self.record, ob) then self.kept = self.kept + 1; return end
        if ob then
            ob.n = ob.n - 1
            if ob.n <= 0 and oldSlot ~= self.slot then self.batches[oldSlot] = nil end
        end
    else
        self.added = self.added + 1
    end
    self.prices[key] = packed
    self.record.n = self.record.n + 1
    self.set = self.set + 1
end

local CHECK = 64
-- (2) merges for up to `ms` milliseconds (all when nil). True once done.
function Commit:Step(ms)
    local t0 = ms and debugprofilestop()
    local staging, key = self.staging, self.cursor
    while true do
        for _ = 1, CHECK do
            local copper
            key, copper = next(staging, key)
            if key == nil then
                self.cursor, self.merged = nil, true
                return self:Finish()
            end
            self:Merge(key, copper)
        end
        if ms and debugprofilestop() - t0 >= ms then break end
    end
    self.cursor = key
    return false
end

-- (3) the generation, then the writer freed, then (unless quiet) published.
function Commit:Finish(quiet)
    if self.done then return true end
    if not self.merged then
        -- Called directly (PLAYER_LOGOUT): the rest merged at once, from the cursor.
        local key = self.cursor
        while true do
            local copper
            key, copper = next(self.staging, key)
            if key == nil then break end
            self:Merge(key, copper)
        end
        self.cursor, self.merged = nil, true
    end
    self.done = true
    if self.record.n <= 0 then self.batches[self.slot] = nil end
    db().gen[self.p] = self.gen
    active[self.p] = nil
    if not quiet and GH.Publish then GH.Publish(self.p) end
    local queue = waiting[self.p]
    waiting[self.p] = nil
    for _, fn in ipairs(queue or {}) do
        if active[self.p] then
            waiting[self.p] = waiting[self.p] or {}
            table.insert(waiting[self.p], fn)
        else
            fn()
        end
    end
    return true
end

-- Every commit still merging, finished now (PLAYER_LOGOUT: a /reload or a quit
-- writes the SavedVariables right after). Nothing is published.
function Store.FinishAll()
    for _, c in pairs(active) do c:Finish(true) end
end

GH._test = GH._test or {}
GH._test.resetStore = function() active, waiting, partition = {}, {}, nil end
