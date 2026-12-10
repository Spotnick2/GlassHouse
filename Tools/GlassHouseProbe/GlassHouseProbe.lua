-- GlassHouseProbe: Glass House's milestone-1 measurements (#1, docs/PLAN.md).
-- A ForeverProbe module (/fp house): lines go to the /fp console and this
-- module's saved log, never to chat.
--
--   /fp steps house scan     the full scan: rows, timing, suffix links, memory, the cooldown,
--                            what survives the auction house closing, a saved packed table and
--                            the 37-bit boundary across a /reload
--   /fp steps house market   is an auction posted on another server / faction in this scan?
--   /fp steps house whisper  does a whisper from another ruleset / faction arrive?
--   /fp steps house guild    the guild's server fields, and a cross-server invite
--   /fp steps house preview  #28: each Glass House preview tooltip's state after it's drawn,
--                            and a frame later (the tab's example didn't show at first)
--   /fp steps house guards   #15: the Post cover and a post through it, the buy warnings
--                            (Blizzard's and Auctionator's), the merchant line and notice, the
--                            buyback page's timing
--
-- Other players' names and messages are never saved: owners and senders are kept as
-- shapes, except a whisper that carries the test word, which is the owner's own.

local ADDON, NS = ...
local MAX_LOG = 4000
local FILE_T = debugprofilestop and debugprofilestop() or 0   -- before the SavedVariables load

local Probe = ForeverProbe:Module("GlassHouseProbe", { api = 1, cmd = "house" })
local function say(msg) Probe:Say(msg) end

local function global(name) return rawget(_G, name) end
local function secret(v)
    local f = global("issecretvalue")
    return f and f(v) and true or false
end
local function plain(v) if secret(v) then return nil end return v end
local function num(v) v = plain(v); return type(v) == "number" and v or nil end

local DB   -- GlassHouseProbeDB, bound at our ADDON_LOADED

--------------------------------------------------------------------------------
-- Who and where: the ruleset (porting guide, "Grouping"), the faction, and the
-- GUID's server field as a measurement only (Glass House never keys by it).
--------------------------------------------------------------------------------

local RULES = { { "HardcoreRuleset", 10 }, { "RPRuleset", 214 }, { "PvPRuleset", 213 } }

local function ruleset()
    local CG = global("C_GameRules")
    local fn = type(CG) == "table" and CG.IsGameRuleActive
    if type(fn) ~= "function" then return nil, "no C_GameRules.IsGameRuleActive" end
    local Enum_ = global("Enum")
    local on = {}
    for _, r in ipairs(RULES) do
        local id = type(Enum_) == "table" and type(Enum_.GameRule) == "table" and Enum_.GameRule[r[1]] or r[2]
        local ok, v = pcall(fn, id)
        if not ok or secret(v) or type(v) ~= "boolean" then return nil, r[1] .. " unreadable" end
        on[r[1]] = v
    end
    if on.HardcoreRuleset then return "Hardcore" end
    if on.RPRuleset and on.PvPRuleset then return "RP-PvP" end
    if on.RPRuleset then return "RP" end
    if on.PvPRuleset then return "PvP" end
    return "PvE"
end

local function serverField(guid)
    guid = plain(guid)
    return type(guid) == "string" and guid:match("^Player%-(%d+)%-") or nil
end

local function whoAmI()
    local rs, why = ruleset()
    local faction = plain(UnitFactionGroup("player"))
    return {
        name = plain(UnitName("player")),
        ruleset = rs or ("unknown: " .. tostring(why)),
        faction = faction,
        server = serverField(UnitGUID("player")),
    }
end

local function whoLine(w)
    return string.format("%s, %s %s, server field %s", tostring(w.name), tostring(w.ruleset),
        tostring(w.faction), tostring(w.server))
end

--------------------------------------------------------------------------------
-- Memory (MailProbe's #82 reading): this module's KB and the whole Lua heap,
-- as is, then after a full collection. Readings are taken at phase boundaries,
-- never inside a timed slice.
--------------------------------------------------------------------------------

local function memRead()
    local update, usage = global("UpdateAddOnMemoryUsage"), global("GetAddOnMemoryUsage")
    if type(update) ~= "function" or type(usage) ~= "function" then error("no addon memory API") end
    update()
    local ok, kb = pcall(usage, ADDON)
    return { kb = ok and num(kb) or nil, total = num(collectgarbage("count")), at = GetTime() }
end

local function kb(v) return type(v) == "number" and string.format("%.0f KB", v) or "?" end

-- Read, collect, read again; saved under DB.mem[label] for the record.
local function memPair(label)
    local before = memRead()
    collectgarbage("collect")
    local after = memRead()
    local line = string.format("M %s: probe %s as is, %s held; all Lua %s as is, %s held", label,
        kb(before.kb), kb(after.kb), kb(before.total), kb(after.total))
    say(line)
    if DB then
        DB.mem = DB.mem or {}
        DB.mem[#DB.mem + 1] = { label = label, asis = before.kb, held = after.kb, totalAsis = before.total,
            totalHeld = after.total, at = time() }
    end
    return before, after, line
end

--------------------------------------------------------------------------------
-- The pure part: item links, keys, packing. No client API (tests call them).
--------------------------------------------------------------------------------

-- The bonus IDs of an item link: "item:<id>:" then 11 fields, then the count of
-- bonus IDs, then the IDs (the field order Auctionator's Forever fallback
-- rebuilds, DBKeyFromLink.lua). Returns a list (maybe empty), or nil for no link.
local function bonusIDs(link)
    if type(link) ~= "string" then return nil end
    local s = link:match("item:([%-%d:]*)")
    if not s then return nil end
    local f, i = {}, 0
    for v in (s .. ":"):gmatch("([^:]*):") do i = i + 1; f[i] = v end
    local n = tonumber(f[13] or "") or 0
    local ids = {}
    for k = 1, n do
        local v = tonumber(f[13 + k] or "")
        if v then ids[#ids + 1] = v end
    end
    return ids
end

-- The packed price: copper in the high 37 bits, a batch slot in the low 16.
local MAX_COPPER = 2 ^ 37 - 1
local function pack(copper, slot)
    if type(copper) ~= "number" or copper < 0 or copper > MAX_COPPER or copper % 1 ~= 0 then return nil end
    return copper * 65536 + slot
end
local function unpack_(v) local slot = v % 65536; return (v - slot) / 65536, slot end

-- A suffix key: itemID + 2^20 * code, 0 for the base item.
local function key(itemID, code) return itemID + 1048576 * (code or 0) end

local function percentile(list, p)
    if #list == 0 then return nil end
    local s = {}
    for i, v in ipairs(list) do s[i] = v end
    table.sort(s)
    return s[math.max(1, math.ceil(#s * p))]
end

--------------------------------------------------------------------------------
-- The auction house and the scan.
--------------------------------------------------------------------------------

local BUDGET_MS, CHECK_ROWS = 2, 32         -- docs/PLAN.md "Scan": 2 ms a frame, the clock read every 32 rows
local MARK_COPPER = 7777                    -- the market test's buyout ends in 77s 77c
local WEAPON, ARMOR = 2, 4

local ah = { open = false }
local S = { phase = "idle" }                -- the scan in progress
local classOf = {}                          -- itemID -> classID, GetItemInfoInstant cached

local events = CreateFrame("Frame")
local reader = CreateFrame("Frame")

local function AH() return global("C_AuctionHouse") end

local function itemClass(itemID)
    local c = classOf[itemID]
    if c ~= nil then return c or nil end
    local CI = global("C_Item")
    local fn = type(CI) == "table" and CI.GetItemInfoInstant
    local cls = false
    if type(fn) == "function" then
        local ok, _, _, _, _, _, classID = pcall(fn, itemID)
        if ok and num(classID) then cls = classID end
    end
    classOf[itemID] = cls
    return cls or nil
end

local function newScan(mode)
    S = {
        mode = mode, phase = "idle", events = 0,
        rows = 0, i = 0, frameMs = {}, min = {}, notAllSample = {},
        noItem = 0, noBuyout = 0, notAll = {}, owners = 0, byClass = {},
        linkRows = 0, linkNil = 0, suffixRows = 0, bonusLists = {}, bonusCount = {}, bonusIDs = {},
        samples = {}, codes = {}, nextCode = 0, marks = {},
    }
end
newScan("scan")

-- ReplicateItems, then REPLICATE_ITEM_LIST_UPDATE. Every event is counted with
-- its time since the call, so a second call (the cooldown test) shows too.
-- The full scan is throttled (no API says until when; Auctionator keeps its own
-- 15 minutes). When the last one was: Auctionator's saved time, and ours.
local THROTTLE_S, HELD_AFTER_S = 15 * 60, 20
local function minutesAgo(t) return type(t) == "number" and string.format("%.1f min ago", (time() - t) / 60) or "never" end
local function lastScans()
    local A = global("Auctionator")
    local st = type(A) == "table" and type(A.SavedState) == "table" and A.SavedState or nil
    local atr = st and num(st.TimeOfLastReplicateScan)
    local mine = DB and DB.lastReplicate
    local newest = math.max(atr or 0, mine or 0)
    return string.format("last full scan: Auctionator %s, this probe %s", minutesAgo(atr), minutesAgo(mine)),
        newest > 0 and time() - newest < THROTTLE_S
end

-- Saved results: one table per run, written as each phase ends.
local function result(fields)
    if not DB then return end
    DB.result = DB.result or {}
    for k, v in pairs(fields) do DB.result[k] = v end
end

local function heldRows()
    local A = AH()
    return A and type(A.GetNumReplicateItems) == "function" and num(A.GetNumReplicateItems()) or 0
end

local function replicate()
    local A = AH()
    if type(A) ~= "table" or type(A.ReplicateItems) ~= "function" then error("no C_AuctionHouse.ReplicateItems") end
    S.calls = (S.calls or 0) + 1
    S.callT = debugprofilestop()
    S.callAt = GetTime()
    S.heldBefore = heldRows()
    -- Stale until an answer with rows comes: a throttled call may get none (run #937),
    -- and the rows held before it may be gone with a closed window (Codex on #11).
    S.phase, S.stale = "waiting", "unanswered"
    local line, throttled = lastScans()
    local ok, err = pcall(A.ReplicateItems)
    if not ok then S.phase = "failed"; error(err, 0) end
    DB.lastReplicate = time()
    say(string.format("SCAN ReplicateItems called (call %d, the auction house %s, %d rows already held; %s%s)",
        S.calls, ah.open and "open" or "closed", S.heldBefore, line, throttled and ", likely throttled" or ""))
    return "called", S.heldBefore .. " rows held", line
end

-- The answer, or after 20 s with no answer (throttled), the rows the client
-- already holds from an earlier scan (Auctionator's, or ours).
local function waitAnswer()
    if S.phase == "ready" then return true, "answered" end
    if S.phase == "failed" then return false, "failed: see /fp" end
    local waited = GetTime() - (S.callAt or GetTime())
    if S.phase == "answered" then return false, string.format("%d s, answered with 0 rows so far", waited) end
    if waited >= HELD_AFTER_S and (S.heldBefore or 0) > 0 then
        S.n, S.phase, S.usedHeld = S.heldBefore, "ready", true
        say(string.format("SCAN no answer in %d s (throttled?): reading the %d rows already held", HELD_AFTER_S, S.n))
        return true, "no answer; " .. S.n .. " rows already held"
    end
    return false, string.format("%d s, no answer yet (%d rows held)", waited, S.heldBefore or 0)
end

-- Measured (run #935): one ReplicateItems is followed by ~177 000 of these over
-- ~170 s, not one. So they are counted, the first three and every 10 000th
-- logged, and the results kept in DB.result (the log keeps only 4000 lines).
-- Run #937: a throttled call got no event at all, and the read step then found
-- no rows. The count is read at every event (a cheap call), the first event
-- with rows is recorded apart from the first, and the read waits for rows.
local function onReplicate()
    local ms = S.callT and (debugprofilestop() - S.callT) or nil
    S.events = S.events + 1
    S.lastEventAt, S.lastEventMs = GetTime(), ms
    local n = heldRows()
    S.n = n
    local ours = S.phase == "waiting"
    if ours then
        S.phase = "answered"
        S.firstMs, S.rowsAtFirst = ms, n
        result({ firstEventMs = ms, rowsAtFirst = n })
    end
    if n > 0 then
        if not S.rowsEvent then
            S.rowsEvent, S.rowsMs, S.nMin, S.nMax = S.events, ms, n, n
            result({ rowsEvent = S.events, rowsMs = ms, rows = n })
        end
        if n < S.nMin then S.nMin = n end
        if n > S.nMax then S.nMax = n end
    end
    if S.phase == "answered" and n > 0 then S.phase, S.stale = "ready", nil end
    if S.events <= 3 or S.events % 10000 == 0 or S.events == S.rowsEvent then
        say(string.format("SCAN REPLICATE_ITEM_LIST_UPDATE #%d after %s ms: %d rows%s", S.events,
            ms and string.format("%.0f", ms) or "?", n, ours and " (the first after our call)" or ""))
    end
end

-- The return shapes of GetReplicateItemInfo for the first rows (positions and
-- types, never other players' names).
local function rowShapes(count)
    local A, out = AH(), {}
    for i = 0, math.min(count, (S.n or 0)) - 1 do
        local t = Probe.Pack(A.GetReplicateItemInfo(i))
        local parts = {}
        for p = 1, t.n do parts[p] = p .. "=" .. Probe.Shape(t[p]) end
        out[#out + 1] = "row " .. i .. " (" .. t.n .. " values): " .. table.concat(parts, " ")
    end
    return out
end

-- One row of the reading pass (the addon's own work, docs/PLAN.md "Scan").
local function readRow(A, i)
    local _, _, count, _, _, _, _, _, _, buyout, _, _, _, owner, ownerFull, _, itemID, hasAll =
        A.GetReplicateItemInfo(i)
    S.rows = S.rows + 1
    itemID, count, buyout = num(itemID), num(count), num(buyout)
    if plain(owner) or plain(ownerFull) then S.owners = S.owners + 1 end
    if not itemID then S.noItem = S.noItem + 1; return end
    local priced = count and count > 0 and buyout and buyout > 0
    if hasAll == false then
        S.notAll[#S.notAll + 1] = i
        if priced then
            S.notAllPriced = (S.notAllPriced or 0) + 1
            -- A sample, to see whether the price changes once the row is complete.
            if #S.notAllSample < 2000 then S.notAllSample[#S.notAllSample + 1] = { i, count, buyout, itemID } end
        end
    end
    if not priced then S.noBuyout = S.noBuyout + 1; return end
    local unit = math.ceil(buyout / count)
    -- Every one, uncapped (run #661: real auctions at ..77s 77c filled a cap of 50).
    if count == 1 and buyout % 10000 == MARK_COPPER then S.marks[#S.marks + 1] = itemID .. ":" .. buyout end
    if S.mode ~= "scan" then return end
    local old = S.min[itemID]
    if not old or unit < old then S.min[itemID] = unit end
    local cls = itemClass(itemID)
    S.byClass[cls or "?"] = (S.byClass[cls or "?"] or 0) + 1
    if cls == WEAPON or cls == ARMOR then
        S.linkRows = S.linkRows + 1
        local ids = bonusIDs(plain(A.GetReplicateItemLink(i)))
        if not ids then S.linkNil = S.linkNil + 1; return end
        if #ids > 0 then
            S.suffixRows = S.suffixRows + 1
            local list = table.concat(ids, ",")
            local code = S.codes[list]
            if not code then S.nextCode = S.nextCode + 1; code = S.nextCode; S.codes[list] = code end
            local k = key(itemID, code)
            local o = S.min[k]
            if not o or unit < o then S.min[k] = unit end
        end
        S.bonusCount[#ids] = (S.bonusCount[#ids] or 0) + 1
    end
end

-- The audit pass: every row's link, to check that only weapons and armor carry
-- bonus IDs (so the scan reads links for those classes only).
local function auditRow(A, i)
    local itemID = num(select(17, A.GetReplicateItemInfo(i)))
    S.audited = (S.audited or 0) + 1
    if not itemID then return end
    local ids = bonusIDs(plain(A.GetReplicateItemLink(i)))
    if not ids then S.auditNil = (S.auditNil or 0) + 1; return end
    if #ids == 0 then return end
    local cls = itemClass(itemID)
    local tag = (cls == WEAPON or cls == ARMOR) and "gear" or ("class " .. tostring(cls))
    S.auditBonus = S.auditBonus or {}
    S.auditBonus[tag] = (S.auditBonus[tag] or 0) + 1
    for _, id in ipairs(ids) do S.bonusIDs[id] = (S.bonusIDs[id] or 0) + 1 end
    if #S.samples < 40 then
        local link = plain(A.GetReplicateItemLink(i))
        S.samples[#S.samples + 1] = tag .. " " .. tostring(link and link:match("item:[%-%d:]*"))
    end
end

local function summary()
    local base, suffix = 0, 0
    for k in pairs(S.min) do if k < 1048576 then base = base + 1 else suffix = suffix + 1 end end
    S.baseKeys, S.suffixKeys = base, suffix
    return base, suffix
end

local function stopReading() reader:SetScript("OnUpdate", nil) end

-- A pass over rows 0..n-1, rowFn per row, 2 ms a frame, the clock checked every
-- 32 rows; frame times kept for p95 / max.
local function pass(name, rowFn, onDone)
    local A = AH()
    if not (S.n and S.n > 0) then error("no rows to read (scan first)") end
    S[name] = { i = 0, frameMs = {}, t0 = GetTime() }
    local P = S[name]
    S.phase = name
    reader:SetScript("OnUpdate", function()
        if S.phase ~= name then return stopReading() end
        local t0 = debugprofilestop()
        local i, n = P.i, S.n
        while i < n do
            local stop = math.min(n, i + CHECK_ROWS)
            while i < stop do rowFn(A, i); i = i + 1 end
            if debugprofilestop() - t0 >= BUDGET_MS then break end
        end
        P.i = i
        P.frameMs[#P.frameMs + 1] = debugprofilestop() - t0
        if i >= n then
            stopReading()
            local work = 0
            for _, ms in ipairs(P.frameMs) do work = work + ms end
            P.workMs, P.frames, P.wallS = work, #P.frameMs, GetTime() - P.t0
            P.p95, P.max = percentile(P.frameMs, 0.95), percentile(P.frameMs, 1)
            S.phase = name .. " done"
            P.rowsPerMs = n / math.max(work, 0.001)
            say(string.format("SCAN %s: %d rows in %d frames, %.0f ms of work (%.1f rows/ms), %.1f s wall; "
                .. "frame p95 %.2f ms, max %.2f ms", name, n, P.frames, work, P.rowsPerMs, P.wallS,
                P.p95 or -1, P.max or -1))
            result({ [name] = { rows = n, frames = P.frames, workMs = work, rowsPerMs = P.rowsPerMs, wallS = P.wallS,
                p95 = P.p95, max = P.max, eventsSoFar = S.events } })
            P.frameMs = nil
            if onDone then onDone() end
        end
    end)
end

local function readDone()
    local base, suffix = summary()
    local cls = {}
    for c, n in pairs(S.byClass) do cls[#cls + 1] = tostring(c) .. "=" .. n end
    table.sort(cls)
    local bc = {}
    for n, c in pairs(S.bonusCount) do bc[#bc + 1] = n .. " ids: " .. c end
    table.sort(bc)
    say(string.format("SCAN rows %d: no item %d, no buyout %d, not all info %d, owner readable %d", S.rows, S.noItem,
        S.noBuyout, #S.notAll, S.owners))
    say(string.format("SCAN keys: %d base, %d suffix; weapon/armor rows %d (link nil %d, with bonus IDs %d); "
        .. "classes %s; bonus counts %s", base, suffix, S.linkRows, S.linkNil, S.suffixRows, table.concat(cls, " "),
        table.concat(bc, ", ")))
    local distinct = 0
    for _ in pairs(S.codes) do distinct = distinct + 1 end
    result({ counts = { rows = S.rows, noItem = S.noItem, noBuyout = S.noBuyout, notAll = #S.notAll,
        notAllPriced = S.notAllPriced or 0, owners = S.owners, baseKeys = base, suffixKeys = suffix,
        gearRows = S.linkRows, linkNil = S.linkNil, suffixRows = S.suffixRows, bonusLists = distinct,
        classes = table.concat(cls, " "), bonusCounts = table.concat(bc, ", ") } })
end

-- After the event storm: the rows that came without all their info, counted
-- again, and the sampled ones' count and buyout compared with what was read.
local QUIET_S, STORM_CAP_S = 5, 300
local function stormOver()
    if S.phase == "storm done" then return true end
    local quiet = GetTime() - (S.lastEventAt or 0)
    local since = GetTime() - (S.callAt or GetTime())
    if quiet >= QUIET_S or since >= STORM_CAP_S then
        S.phase = "storm done"
        result({ storm = { events = S.events, lastEventMs = S.lastEventMs, endedQuiet = quiet >= QUIET_S } })
        say(string.format("SCAN events: %d in all, the last %s ms after the call%s", S.events,
            S.lastEventMs and string.format("%.0f", S.lastEventMs) or "?", quiet >= QUIET_S and "" or " (still coming)"))
        return true, string.format("%d events, the last after %.0f s", S.events, (S.lastEventMs or 0) / 1000)
    end
    return false, string.format("%d events so far, %.0f s since the call", S.events, since)
end

local function recount()
    local A, still, changed, gone = AH(), 0, 0, 0
    for _, i in ipairs(S.notAll) do
        if select(18, A.GetReplicateItemInfo(i)) == false then still = still + 1 end
    end
    for _, r in ipairs(S.notAllSample) do
        local _, _, count, _, _, _, _, _, _, buyout, _, _, _, _, _, _, itemID = A.GetReplicateItemInfo(r[1])
        if num(itemID) ~= r[4] then gone = gone + 1
        elseif num(count) ~= r[2] or num(buyout) ~= r[3] then changed = changed + 1 end
    end
    result({ recount = { notAll = #S.notAll, still = still, sampled = #S.notAllSample, priceChanged = changed,
        rowMoved = gone } })
    local line = string.format("not all info: %d at reading, %d still after the events; of %d sampled with a price, "
        .. "%d changed count or buyout, %d rows now another item", #S.notAll, still, #S.notAllSample, changed, gone)
    say("SCAN " .. line)
    return line
end

-- The packed table docs/PLAN.md chose, built from the staged minima: measured
-- as the difference it makes beside the staging, then alone, once everything
-- else the scan kept is released (compare with "before the scan").
local function buildPacked()
    memPair("before packing")
    local packed, n, over = {}, 0, 0
    for k, unit in pairs(S.min) do
        local v = pack(unit, 1)
        if v then packed[k] = v; n = n + 1 else over = over + 1 end
    end
    S.packed, S.packedKeys, S.overflow = packed, n, over
    local _, withStaging = memPair("packed table + staging (" .. n .. " keys)")
    S.min, S.notAll, S.notAllSample, S.codes, S.bonusIDs, S.samples, S.read, S.audit = {}, {}, {}, {}, {}, {}, nil, nil
    classOf = {}
    local _, alone = memPair("packed table alone")
    result({ packed = { keys = n, over = over, withStaging = withStaging.kb, alone = alone.kb } })
    return n, over, withStaging.kb, alone.kb
end

local testTips = {}   -- #28 round 4 (Codex): two candidate fixes, built at their own times
local function lazyTipHook()
    local tab = global("GlassHouseTabFrame")
    if not tab or testTips.hooked then return end
    testTips.hooked = true
    tab:HookScript("OnHide", function()
        if testTips.root then testTips.root:Hide() end
        if testTips.lazy then testTips.lazy:Hide() end
    end)
    tab:HookScript("OnShow", function(self)
        if testTips.lazy then return end
        testTips.lazy = CreateFrame("GameTooltip", "GHProbeTipLazy", self, "GameTooltipTemplate")
        if DB then DB.previewBuild = DB.previewBuild or {}; DB.previewBuild.lazyAt = GetTime() end
    end)
end

events:SetScript("OnEvent", function(_, event, ...)
    if event == "AUCTION_HOUSE_SHOW" then
        ah.open = true
        if not testTips.root then
            local frame = global("AuctionHouseFrame")
            testTips.root = CreateFrame("GameTooltip", "GHProbeTipRoot", UIParent, "GameTooltipTemplate")
            if DB then
                DB.previewBuild = { rootAt = GetTime(), ahExists = frame and true or false,
                    ahShown = frame and frame:IsShown() or false, tabExists = global("GlassHouseTabFrame") and true or false }
            end
            lazyTipHook()
            C_Timer.After(0, lazyTipHook)   -- if this handler ran before Glass House's
        end
    elseif event == "AUCTION_HOUSE_CLOSED" then
        ah.open = false
        S.stale = true   -- the rows are gone: only a new Scan brings them back (Codex on #11)
        -- Measured (run #935): the rows go with the window. A pass cut short is
        -- stopped and marked, never taken as complete (Codex on #9).
        if S.phase == "read" or S.phase == "audit" then
            S.interrupted = S.phase
            local P = S[S.phase]
            stopReading()
            S.phase = "interrupted"
            result({ interrupted = { pass = S.interrupted, at = P and P.i, of = S.n } })
            say(string.format("SCAN the auction house closed during the %s pass, at row %s of %s: stopped, inconclusive",
                S.interrupted, tostring(P and P.i), tostring(S.n)))
        end
    elseif event == "REPLICATE_ITEM_LIST_UPDATE" then
        onReplicate()
    else   -- the client's throttled-message system and the AH's errors: does a full scan go through them?
        local args = Probe.Pack(...)
        local parts = {}
        for i = 1, args.n do parts[i] = Probe.Show(args[i]) end
        local since = S.callAt and string.format(" %.1f s after our call", GetTime() - S.callAt) or ""
        S.throttle = S.throttle or {}
        S.throttle[event] = (S.throttle[event] or 0) + 1
        say(string.format("THROTTLE %s(%s)%s", event, table.concat(parts, ", "), since))
    end
end)

local THROTTLE_EVENTS = { "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED", "AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED",
    "AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED", "AUCTION_HOUSE_THROTTLED_MESSAGE_SENT",
    "AUCTION_HOUSE_THROTTLED_SYSTEM_READY", "AUCTION_HOUSE_SHOW_ERROR", "AUCTION_HOUSE_SHOW_NOTIFICATION" }

--------------------------------------------------------------------------------
-- Saved prices and the boundary (F4): written before a /reload, read after it.
--------------------------------------------------------------------------------

-- The packed maximum, MAX_COPPER * 65536 + 65535, is 2^53 - 1 itself; the
-- second value is an ordinary large price with an odd slot.
local BOUNDARY = { max53 = 2 ^ 53 - 1, mid = 98765432109 * 65536 + 4321 }

-- A key no item has (suffix code 4000), holding a value computed here, so the
-- prices table itself is checked against the code after a restart (Codex on #9).
local SENTINEL_KEY = key(123, 4000)

local function savePrices()
    if not S.packed then error("no packed table (run the scan first)") end
    local k, v = next(S.packed)
    DB.prices, DB.pricesKeys, DB.pricesAt = S.packed, S.packedKeys, time()
    DB.prices[SENTINEL_KEY] = BOUNDARY.mid
    DB.sample = k and { key = k, value = v } or nil
    DB.boundary = { max53 = BOUNDARY.max53, mid = BOUNDARY.mid }
    S.packed = nil
    say(string.format("SAVE %d packed prices, a sentinel and the boundary values go to disk at the exit", DB.pricesKeys))
    return DB.pricesKeys
end

-- After a full exit and relaunch: the values computed in code, a real entry,
-- and the entry count, all read back by a fresh client.
local function checkPersisted()
    local b, p = DB.boundary, DB.prices
    if type(b) ~= "table" or type(p) ~= "table" then return false, "nothing saved came back" end
    local okA, okB = b.max53 == BOUNDARY.max53, b.mid == BOUNDARY.mid
    local okS = p[SENTINEL_KEY] == BOUNDARY.mid
    local smp = DB.sample
    local okE = type(smp) == "table" and p[smp.key] == smp.value
    local n = 0
    for _ in pairs(p) do n = n + 1 end
    local okN = n == (DB.pricesKeys or -1) + 1
    local c, slot = unpack_(type(p[SENTINEL_KEY]) == "number" and p[SENTINEL_KEY] or 0)
    local function w(ok) return ok and "exact" or "CHANGED" end
    return okA and okB and okS and okE and okN, string.format("2^53-1 %s; packed price %s; in the prices table: "
        .. "sentinel %s (copper %.0f, slot %d), entry %s, %d entries for %s saved", w(okA), w(okB), w(okS), c, slot,
        w(okE), n - 1, tostring(DB.pricesKeys))
end

local function loadLine()
    local L = DB.loadsLog and DB.loadsLog[#DB.loadsLog]
    if not L then return "no load recorded" end
    return string.format("load %d: SavedVariables read in %.1f ms with %s prices", L.n, L.ms, tostring(L.keys))
end

--------------------------------------------------------------------------------
-- Commands
--------------------------------------------------------------------------------

Probe:Command("state", function()
    say("WHO " .. whoLine(whoAmI()))
    say("AH " .. (ah.open and "open" or "closed") .. ", scan phase " .. tostring(S.phase) .. ", rows " .. tostring(S.n))
    say(loadLine())
    memPair("now")
end, "who and where, the scan's phase, memory now")

Probe:Command("forget", function()
    DB.prices, DB.pricesKeys, DB.pricesAt, DB.boundary = nil, nil, nil, nil
    say("saved prices forgotten (the file shrinks at the next /reload)")
end, "drop the saved packed prices")

Probe:Command("clear", function() Probe:ClearLog(); say("log cleared") end, "empty the saved log")

--------------------------------------------------------------------------------
-- Procedures
--------------------------------------------------------------------------------

local function waitFor(phase, label)
    return function()
        if S.phase == phase then return true end
        if S.phase == "interrupted" then return true, "interrupted: the auction house closed" end
        if S.phase == "failed" then return false, "failed: see /fp" end
        return false, label .. " (" .. tostring(S.phase) .. ")"
    end
end

Probe:Steps("scan", {
    title = "#1: the full scan and its memory",
    rev = 4,
    { text = "Stand next to an auctioneer, with the auction house closed. This measures Glass House's scan: "
        .. "the rows, the time, the links, and the memory (the game may hitch at each reading).\n"
        .. "A full scan is throttled: best 15 minutes after the last one (Auctionator's too).",
        auto = true, run = function()
            newScan("scan")
            DB.mem, DB.result = {}, { at = time() }
            -- Prices saved by an earlier run are loaded now: measured, then dropped
            -- so the baseline below is empty.
            if DB.prices then
                local n = DB.pricesKeys or 0
                local _, held = memPair("at the start, " .. n .. " saved prices loaded")
                DB.prices, DB.pricesKeys = nil, nil
                local _, empty = memPair("those prices dropped")
                result({ loaded = { keys = n, load = DB.loadsLog and DB.loadsLog[#DB.loadsLog],
                    heldKB = held.kb, emptyKB = empty.kb } })
            end
            local w = whoAmI()
            say("WHO " .. whoLine(w))
            local line = lastScans()
            say("SCAN " .. line)
            return whoLine(w), line
        end },
    { text = "Open the auction house.", event = "AUCTION_HOUSE_SHOW" },
    { text = "Reading memory before the scan.", auto = true, run = function()
            return select(3, memPair("before the scan"))
        end },
    { text = "Press Scan: one full ReplicateItems.", button = "Scan", run = replicate },
    { text = "Waiting for the server's answer. If it's throttled (a full scan less than 15 minutes ago), the "
        .. "probe reads the rows the game already holds after 20 s instead.", timeout = 180,
        wait = waitAnswer,
        check = function() return (S.n or 0) > 0, tostring(S.n) .. " rows" end },
    { text = "Reading every row, 2 ms a frame, as Glass House will.", auto = true, run = function()
            S.shapes = rowShapes(3)
            for _, l in ipairs(S.shapes) do say("SCAN " .. l) end
            pass("read", readRow, readDone)
            return "reading " .. tostring(S.n) .. " rows"
        end },
    { text = "Reading... (the game keeps running; nothing to do).", timeout = 600,
        wait = waitFor("read done", "reading"),
        check = function()
            local P = S.read
            return P and P.i == S.n, P and string.format("%d rows, p95 %.2f ms, max %.2f ms", P.i, P.p95 or -1,
                P.max or -1)
        end },
    { text = "Memory with the scan staged.", auto = true, run = function()
            return select(3, memPair("scan staged (" .. tostring(S.baseKeys) .. " base + " .. tostring(S.suffixKeys)
                .. " suffix keys)"))
        end },
    { text = "Checking every row's link: which items carry bonus IDs.", auto = true, run = function()
            pass("audit", auditRow, function()
                local parts = {}
                for tag, n in pairs(S.auditBonus or {}) do parts[#parts + 1] = tag .. "=" .. n end
                table.sort(parts)
                local ids = {}
                for id, n in pairs(S.bonusIDs) do ids[#ids + 1] = id .. "x" .. n end
                table.sort(ids)
                say("SCAN rows with bonus IDs by class: " .. table.concat(parts, " ") .. "; links nil " ..
                    tostring(S.auditNil or 0))
                say("SCAN distinct bonus IDs (" .. #ids .. "): " .. table.concat(ids, " ", 1, math.min(#ids, 120)))
                for _, s in ipairs(S.samples) do say("SCAN link " .. s) end
                result({ audit = { byClass = table.concat(parts, " "), linkNil = S.auditNil or 0, distinctIDs = #ids,
                    ids = table.concat(ids, " ", 1, math.min(#ids, 200)), samples = S.samples } })
            end)
            return "checking"
        end },
    { text = "Checking links...", timeout = 900, wait = waitFor("audit done", "checking"),
        check = function()
            local other = 0
            for tag, n in pairs(S.auditBonus or {}) do if tag ~= "gear" then other = other + n end end
            return other == 0, other .. " non-gear rows with bonus IDs"
        end },
    { text = "Waiting for the scan's events to stop (5 s without one; 5 minutes at most). Keep the auction house open.",
        timeout = STORM_CAP_S + 60, wait = stormOver },
    { text = "Counting again the rows that came without all their info.", auto = true, run = recount },
    { text = "Building the packed price table (one number per item) and reading memory.", auto = true, run = function()
            local n, over, withS, alone = buildPacked()
            return string.format("%d keys (%d over 37 bits); %s with staging, %s alone", n, over, kb(withS), kb(alone))
        end },
    { text = "Close the auction house.", event = "AUCTION_HOUSE_CLOSED" },
    { text = "With the auction house closed: are the rows still there?", auto = true, run = function()
            local A = AH()
            local n = A and num(A.GetNumReplicateItems())
            local first = (n and n > 0) and Probe.Pack(A.GetReplicateItemInfo(0)) or { n = 0 }
            local line = string.format("after close: %s rows; row 0 itemID %s", tostring(n), Probe.Show(first[17]))
            say("SCAN " .. line)
            return line
        end },
    { text = "Saving the packed table, a sentinel and two boundary numbers, for the restart.", auto = true,
        run = savePrices },
    { text = "Exit the game fully (not /reload) and start it again, on this character: the saved prices are "
        .. "written, then read by a fresh client.", reload = "exit" },
    { text = "After the restart: load time, memory with the prices loaded, and the saved numbers read back.",
        auto = true, run = function()
            local _, _, line = memPair("after the restart, " .. tostring(DB.pricesKeys) .. " prices loaded")
            return loadLine() .. "; " .. line
        end,
        check = checkPersisted },
    { text = "Forgetting the saved prices, for an empty comparison.", auto = true, run = function()
            DB.prices, DB.pricesKeys, DB.sample = nil, nil, nil
            return "forgotten"
        end },
    { text = "Type /reload once more: the same, empty.", reload = true },
    { text = "After the empty /reload.", auto = true, run = function()
            local _, _, line = memPair("after /reload, empty")
            return loadLine() .. "; " .. line
        end },
})

-- The market test (F1): an auction posted by another character, found here?
-- Every auction of quantity 1 at ..77s 77c, as "itemID:buyout", saved whole in
-- DB.market.marks; Glass House's session looks the posted items up there. Saved only
-- when the read has gone through every row: a partial list could pass a missing
-- auction off as another market's (Codex on #11).
local function saveMarks()
    DB.market.marks, DB.market.rows, DB.market.complete = S.marks, S.n, true
end

local function marksLine()
    return string.format("%d auctions at ..77s 77c in %d rows", #S.marks, S.n or 0)
end

Probe:Steps("market", {
    title = "#1: does this auction house show another server's or faction's auction?",
    rev = 7,
    { text = "This character watches. Note who it is.\nThis needs a fresh full scan, and a full scan is throttled: "
        .. "the Scan step must come 15 minutes after the last one (Auctionator's too, so leave its autoscan off).",
        auto = true, run = function()
            newScan("market")
            local w = whoAmI()
            DB.market = { at = time(), watcher = whoLine(w), complete = false }
            say("MARKET watcher " .. whoLine(w))
            local line = lastScans()
            say("MARKET " .. line)
            return whoLine(w), line
        end },
    { text = "From each of your other characters (the other realm, the other faction), post ONE auction, quantity 1, "
        .. "ending in 77 silver 77 copper. Each character a DIFFERENT item at a DIFFERENT gold amount (1g 77s 77c, "
        .. "2g 77s 77c, ...): the scan shows no owner, so the item and price together are all that tell them apart. "
        .. "Auctions still listed count.\n"
        .. "In the Note, one line per character: name, realm, faction, item, full price. Then come back here and press Next." },
    { text = "On this character, open the auction house.", event = "AUCTION_HOUSE_SHOW" },
    { text = "Press Scan (15 minutes after the last full scan).", button = "Scan", run = replicate },
    { text = "Waiting for the server's answer. Rows held from an earlier scan don't count here: they predate your "
        .. "auction. No answer in 3 minutes means throttled: Stop, wait, and start again.", timeout = 180,
        wait = waitFor("ready", "waiting") },
    { text = "Looking for auctions at ..77s 77c.", auto = true, run = function()
            -- Each read (a retry through Back and Run included) starts from nothing: a fresh
            -- list, and nothing saved until it completes (Codex on #11).
            S.marks = {}
            DB.market.marks, DB.market.rows, DB.market.complete = nil, nil, false
            -- A retry after the auction house closed would walk rows that are gone and
            -- save an empty list as complete: it needs a new Scan (Codex on #11).
            if S.stale then
                S.interrupted, S.phase = "read", "interrupted"
                return S.stale == "unanswered" and "no answer with rows to the Scan. Go Back to the Scan step"
                    or "no rows: the auction house closed since the scan. Go Back to the Scan step"
            end
            S.interrupted = nil
            pass("read", readRow, function() saveMarks(); say("MARKET " .. marksLine() .. ", all saved") end)
            return "reading"
        end },
    { text = "Reading... Keep the auction house open: a read cut short proves nothing.", timeout = 600,
        wait = waitFor("read done", "reading"),
        check = function()
            if S.interrupted then return false, "inconclusive: the auction house closed during the read, nothing saved" end
            if not DB.market.complete then
                return false, string.format("inconclusive: the read stopped at row %s of %s, nothing saved",
                    tostring(S.read and S.read.i), tostring(S.n))
            end
            return true, marksLine() .. ", all saved"
        end,
        -- Left before the read ended (Done, Back, Stop): the read stops there, so it can't
        -- save after the check has said "nothing saved" (Codex on #11).
        leave = function()
            if S.phase == "read" then stopReading(); S.phase = "read left" end
        end },
    { text = "If the step above passed, every auction at ..77s 77c is saved, and Glass House's session looks your "
        .. "items up there after a /reload. If it failed, nothing was saved: run the procedure again. "
        .. "Nothing to answer here." },
})

-- The whisper test (F1): from another ruleset or faction, does it arrive?
local WHISPER_WORD = "ghtest"
local whisper = { armed = false }
local whisperFrame = CreateFrame("Frame")
whisperFrame:SetScript("OnEvent", function(_, _, text, sender, ...)
    if not whisper.armed then return end
    text, sender = plain(text), plain(sender)
    if type(text) ~= "string" or not text:lower():find(WHISPER_WORD, 1, true) then return end
    local guid = plain(select(10, ...))
    whisper.got = { sender = sender, server = serverField(guid), at = GetTime() }
    say(string.format("WHISPER %s arrived from %s (server field %s)", WHISPER_WORD, tostring(sender),
        tostring(whisper.got.server)))
end)

Probe:Steps("whisper", {
    title = "#1: does a whisper from another ruleset or faction arrive?",
    { text = "This character listens for the word " .. WHISPER_WORD .. ".", auto = true, run = function()
            whisper.got = nil
            whisper.armed = true
            Probe:RegisterEvents(whisperFrame, { "CHAT_MSG_WHISPER" })
            local w = whoAmI()
            say("WHISPER listener " .. whoLine(w))
            return whoLine(w)
        end },
    { text = "From your character on ANOTHER ruleset (or the other faction), whisper this character: "
        .. WHISPER_WORD .. "\nType in the Note which character sent it (ruleset, faction). The step ends when it "
        .. "arrives, or after 5 minutes.", timeout = 300,
        wait = function() if whisper.got then return true end return false, "listening" end,
        leave = function()
            whisper.armed = false
            whisperFrame:UnregisterAllEvents()
        end },
    { text = "Did the sender see an error (such as 'No player named ... is currently playing')?", ask = true },
})

-- The guild test (F1): the roster's server fields (counts only), and an invite.
Probe:Steps("guild", {
    title = "#1: is a guild confined to one server?",
    { text = "Counting this guild's members per server field (no names kept).", auto = true, run = function()
            local total = num(GetNumGuildMembers())
            if not total or total == 0 then return "not in a guild, or the roster isn't loaded" end
            local counts, read = {}, 0
            for i = 1, total do
                local guid = select(17, GetGuildRosterInfo(i))
                local f = serverField(guid)
                if f then counts[f] = (counts[f] or 0) + 1; read = read + 1 end
            end
            local parts = {}
            for f, n in pairs(counts) do parts[#parts + 1] = f .. "=" .. n end
            table.sort(parts)
            local line = string.format("%d members, %d read; server fields %s; me %s", total, read,
                table.concat(parts, " "), tostring(serverField(UnitGUID("player"))))
            say("GUILD " .. line)
            return line
        end },
    { text = "Invite your character on your OTHER PvE server to this guild (/ginvite Name). "
        .. "Type in the Note what the game said.\nDid the invite reach that character?", ask = true },
    { text = "Now invite a character of the other faction, the same way. Did the invite reach it?", ask = true },
})

--------------------------------------------------------------------------------
-- #28: the tab's example tooltip didn't show until the options page had been
-- opened once (a second draw). Each GlassHouse.Tooltip.Preview call is
-- recorded: the limits it was given, what its anchor and owner measured, and
-- the tooltip's state right after and a frame later. Saved in DB.preview.
--------------------------------------------------------------------------------

local function tipState(tip)
    local ok, s = pcall(function()
        return {
            shown = tip:IsShown(), visible = tip:IsVisible(), scale = num(tip:GetScale()),
            w = num(tip:GetWidth()), h = num(tip:GetHeight()), points = num(tip:GetNumPoints()),
            alpha = num(tip:GetEffectiveAlpha()), left = num(tip:GetLeft()), top = num(tip:GetTop()),
            lines = num(tip:NumLines()), strata = plain(tip:GetFrameStrata()), level = num(tip:GetFrameLevel()),
            escale = num(tip:GetEffectiveScale()),
            -- Each part on its own pcall: a FontString has no GetEffectiveAlpha (run #1055).
            text1 = (function()
                local fs = global((tip:GetName() or "") .. "TextLeft1")
                if not fs then return "none" end
                local function try(f) local ok, v = pcall(f); return ok and tostring(plain(v)) or "?" end
                return string.format("%s visible=%s alpha=%s w=%s", try(function() return fs:GetText() end),
                    try(function() return fs:IsVisible() end), try(function() return fs:GetAlpha() end),
                    try(function() return fs:GetStringWidth() end))
            end)(),
            nine = (function()
                local n = tip.NineSlice
                if not n then return "none" end
                local function try(f) local ok, v = pcall(f); return ok and tostring(plain(v)) or "?" end
                return string.format("shown=%s visible=%s alpha=%s level=%s", try(function() return n:IsShown() end),
                    try(function() return n:IsVisible() end), try(function() return n:GetEffectiveAlpha() end),
                    try(function() return n:GetFrameLevel() end))
            end)(),
            parent = (function() local p = tip:GetParent(); return p and (p:GetName() or "unnamed") or "nil" end)(),
        }
    end)
    return ok and s or { err = tostring(s) }
end
local function stateLine(s)
    if s.err then return "error " .. s.err end
    return string.format("shown=%s visible=%s scale=%s size=%sx%s points=%s alpha=%s at=%s,%s lines=%s %s/%s",
        tostring(s.shown), tostring(s.visible), tostring(s.scale), tostring(s.w), tostring(s.h),
        tostring(s.points), tostring(s.alpha), tostring(s.left), tostring(s.top), tostring(s.lines),
        tostring(s.strata), tostring(s.level))
end

local previewHooked = false
local function hookPreview()
    if previewHooked then return true end
    local GH = global("GlassHouse")
    if not (type(GH) == "table" and type(GH.Tooltip) == "table" and type(GH.Tooltip.Preview) == "function") then
        return false
    end
    hooksecurefunc(GH.Tooltip, "Preview", function(tip, owner, anchor, shift, maxW, maxH)
        if not DB then return end
        local rec = {
            name = tip:GetName(), t = GetTime(), shift = shift and true or false,
            maxW = num(maxW), maxH = num(maxH),
            anchorTop = num(anchor and anchor:GetTop()), anchorW = num(anchor and anchor:GetWidth()),
            ownerBottom = num(owner and owner:GetBottom()), ownerVisible = owner and owner:IsVisible() or false,
            after = tipState(tip),
        }
        DB.preview = DB.preview or {}
        table.insert(DB.preview, rec)
        while #DB.preview > 40 do table.remove(DB.preview, 1) end
        say(string.format("PREVIEW %s maxW=%s maxH=%s anchorTop=%s ownerBottom=%s | after: %s", tostring(rec.name),
            tostring(rec.maxW), tostring(rec.maxH), tostring(rec.anchorTop), tostring(rec.ownerBottom),
            stateLine(rec.after)))
        C_Timer.After(0, function()
            rec.nextFrame = tipState(tip)
            say("PREVIEW " .. tostring(rec.name) .. " | a frame later: " .. stateLine(rec.nextFrame))
        end)
        -- Round 2: the first draw was shown and visible a frame later, yet unseen.
        -- Sample it for 3 s, note the frames around it, and catch whoever hides it.
        local function lvl(f)
            if not f then return "nil" end
            local ok, s = pcall(function()
                return string.format("%s/%s shown=%s", plain(f:GetFrameStrata()), tostring(f:GetFrameLevel()),
                    tostring(f:IsShown()))
            end)
            return ok and s or "?"
        end
        rec.frames = { owner = lvl(owner), parent = lvl(tip:GetParent()), ah = lvl(global("AuctionHouseFrame")),
            tipOwner = (pcall(tip.GetOwner, tip) and tip:GetOwner() == owner) and "owner" or "other" }
        rec.later = {}
        for _, d in ipairs({ 0.1, 0.5, 1, 2, 3 }) do
            C_Timer.After(d, function()
                local s = tipState(tip)
                s.at = d
                table.insert(rec.later, s)
            end)
        end
        if not tip.ghProbeHooked then
            tip.ghProbeHooked = true
            hooksecurefunc(tip, "Hide", function(self)
                DB.previewHides = DB.previewHides or {}
                table.insert(DB.previewHides, { name = self:GetName(), t = GetTime(), how = "Hide()",
                    stack = debugstack(2, 12, 0) })
                while #DB.previewHides > 40 do table.remove(DB.previewHides, 1) end
            end)
            tip:HookScript("OnHide", function(self)
                DB.previewHides = DB.previewHides or {}
                table.insert(DB.previewHides, { name = self:GetName(), t = GetTime(), how = "OnHide",
                    ownerShown = owner and owner:IsShown() or false, stack = debugstack(2, 12, 0) })
                while #DB.previewHides > 40 do table.remove(DB.previewHides, 1) end
            end)
        end
    end)
    previewHooked = true
    return true
end

local function tabRecords()
    local n = 0
    for _, r in ipairs(DB and DB.preview or {}) do
        if r.name == "GlassHouseTabPreview" and r.nextFrame then n = n + 1 end
    end
    return n
end

-- Shows one test tooltip (or the tab's own, with nil) where the tab's example
-- goes, with the same Preview arguments as Tab.lua's drawPreview.
local function showTest(which)
    local GH, tab, orig = global("GlassHouse"), global("GlassHouseTabFrame"), global("GlassHouseTabPreview")
    if not (GH and GH.Tab and GH.Tab.previewHolder and tab and orig) then return "no Glass House tab" end
    if not tab:IsVisible() then return "the tab isn't open" end
    orig:Hide()
    for _, t in pairs({ testTips.root, testTips.lazy }) do t:Hide() end
    if not which then GH.Tab.Refresh(); return "the tab's own example" end
    local tip = testTips[which]
    if not tip then return "no " .. which .. " tooltip was made" end
    local holder = GH.Tab.previewHolder
    local top, bottom = holder:GetTop(), tab:GetBottom()
    GH.Tooltip.Preview(tip, tab, holder, false, holder:GetWidth(), top and bottom and (top - bottom - 16) or nil)
    DB.previewTests = DB.previewTests or {}
    DB.previewTests[which] = tipState(tip)
    return which .. ": " .. stateLine(DB.previewTests[which])
end

Probe:Steps("preview", {
    title = "#28: why the tab's example tooltip doesn't show at first",
    { text = "Type /reload, so the auction house tab is built fresh.", reload = true },
    { text = "Watching Glass House's previews.", auto = true, run = function()
            DB.preview = {}
            DB.previewHides = {}
            return hookPreview() and "watching" or "Glass House isn't loaded"
        end },
    { text = "Open the auction house and click the Glass House tab. Don't open the options yet.",
        screenshot = "tab-first", wait = function()
            if tabRecords() >= 1 then return true end
            return false, "waiting for the tab"
        end },
    { text = "Does the example tooltip show on the tab?", ask = true },
    -- Round 4 (Codex): the two candidate fixes, one at a time, at the same spot.
    { text = "Showing a test example made under the whole screen (UIParent) when the auction house opened.",
        auto = true, screenshot = "root-tip", run = function() return showTest("root") end },
    { text = "Is an example tooltip visible on the tab now?", ask = true },
    { text = "Showing a test example made when the tab was first shown.",
        auto = true, screenshot = "lazy-tip", run = function() return showTest("lazy") end },
    { text = "Is an example tooltip visible on the tab now?", ask = true },
    { text = "Putting the tab's own example back.", auto = true, run = function() return showTest(nil) end },
})

Probe:Steps("preview3", {
    title = "#28 round 3: redraws in the first session (answered: none helps)",
    { text = "Type /reload, so the auction house tab is built fresh.", reload = true },
    { text = "Watching Glass House's previews.", auto = true, run = function()
            DB.preview = {}
            DB.previewHides = {}
            return hookPreview() and "watching" or "Glass House isn't loaded"
        end },
    { text = "Open the auction house and click the Glass House tab. Don't open the options yet.",
        wait = function()
            if tabRecords() >= 1 then return true end
            return false, "waiting for the tab"
        end },
    { text = "Does the example tooltip show on the tab?", ask = true },
    -- Round 3 (the owner: reopening the auction house brings it back). Tests in
    -- the first session, each one only if the previous didn't bring it back.
    { text = "Redrawing the example in place.", auto = true, screenshot = "redraw", run = function()
            local GH = global("GlassHouse")
            if not (GH and GH.Tab and GH.Tab.Refresh) then return "no GlassHouse.Tab" end
            GH.Tab.Refresh()
            return "redrawn"
        end },
    { text = "Does the example tooltip show now (redrawn in place)?", ask = true },
    { text = "Hiding the example, then drawing it again a frame later.", auto = true, run = function()
            local GH, tip = global("GlassHouse"), global("GlassHouseTabPreview")
            if not (GH and GH.Tab and tip) then return "no tab" end
            tip:Hide()
            C_Timer.After(0, GH.Tab.Refresh)
            return "hidden, redraw next frame"
        end },
    { text = "Does the example tooltip show now (hidden and redrawn)?", ask = true },
    { text = "Click the Buy tab, then the Glass House tab again.", screenshot = "tab-again", wait = function()
            if tabRecords() >= 4 then return true end
            return false, "waiting for the Glass House tab"
        end },
    { text = "Does the example tooltip show now (after another tab)?", ask = true },
})

--------------------------------------------------------------------------------
-- #28 round 3: the UX re-review's changes on the live client. Half-height gaps
-- between the tooltip's groups (a blank line in a small font, given back on
-- OnTooltipCleared / OnHide): does a real gear tooltip stay comfortable, and
-- does the small font ever stay on another tooltip's line? Every Glass House
-- line is turned on for the run and the owner's settings put back at the end.
--------------------------------------------------------------------------------

local function gameTooltipLines()
    local out, n = {}, 0
    local ok, count = pcall(GameTooltip.NumLines, GameTooltip)
    count = ok and num(count) or 0
    for i = 1, math.max(count, 30) do
        local fs = global("GameTooltipTextLeft" .. i)
        if fs then
            local okF, font = pcall(fs.GetFontObject, fs)
            local okT, text = pcall(fs.GetText, fs)
            out[i] = { text = okT and plain(text) or nil, gap = okF and font ~= nil and font == global("GlassHouseTooltipGap") }
            n = i
        end
    end
    return out, n, count
end
local function hasOurLine(lines)
    for _, l in pairs(lines) do
        if type(l.text) == "string" and l.text:find("Lowest buyout", 1, true) then return true end
    end
    return false
end

-- The run's settings override lives in memory only (Codex P3 on #29): the
-- owner's own lines table is swapped out, never edited, and swapped back by
-- the last step, or at logout (before the SavedVariables are written) if the
-- run was stopped. A second run keeps the first one's original, so it can
-- never take an override for the owner's choices.
local polishOriginal
local function polishSettings()
    local GH = global("GlassHouse")
    return GH, GH and GH.db and GH.db.settings
end
local function polishOverride()
    local GH, s = polishSettings()
    if not (s and s.lines) then return false end
    if not polishOriginal then polishOriginal = s.lines end
    s.lines = { lowest = true, market = true, quantity = true, craft = true, vendor = true, stack = "always" }
    if GH.Tab and GH.Tab.Refresh then GH.Tab.Refresh() end
    return true
end
local function polishRestore()
    local GH, s = polishSettings()
    if not (s and polishOriginal) then return false end
    s.lines = polishOriginal
    polishOriginal = nil
    if GH.Tab and GH.Tab.Refresh then GH.Tab.Refresh() end
    return true
end
local logout = CreateFrame("Frame")
Probe:RegisterEvents(logout, { "PLAYER_LOGOUT" })
logout:SetScript("OnEvent", polishRestore)

Probe:Steps("polish", {
    title = "#28 round 3: half gaps, the button under the example, a real gear tooltip",
    { text = "Type /reload, so the auction house tab is built fresh.", reload = true },
    { text = "Watching Glass House's previews.", auto = true, run = function()
            DB.preview = {}
            return hookPreview() and "watching" or "Glass House isn't loaded"
        end },
    { text = "Open the auction house and click the Glass House tab.", screenshot = "tab", wait = function()
            if tabRecords() >= 1 then return true end
            return false, "waiting for the tab"
        end },
    { text = "Does the example show, with Configure tooltips just under it and the gold rule ending near it?", ask = true },
    { text = "Turning every Glass House tooltip line on for this run (yours come back at the end, or at logout).",
        auto = true, run = function() return polishOverride() and "all on (in memory only)" or "no settings" end },
    { text = "Hover a piece of gear in your bags that Glass House has a price for (any green with a price).",
        screenshot = "gear", wait = function()
            if not GameTooltip:IsVisible() then return false, "waiting for a tooltip" end
            local lines, _, count = gameTooltipLines()
            if not hasOurLine(lines) then return false, "that one has no Glass House price" end
            local gaps = 0
            for i = 1, count do if lines[i] and lines[i].gap then gaps = gaps + 1 end end
            DB.polishGear = { lines = count, gaps = gaps, height = num(GameTooltip:GetHeight()) }
            return true, string.format("%d lines, %d small gaps, %s high", count, gaps, tostring(DB.polishGear.height))
        end },
    { text = "Is that tooltip's height comfortable, with the gaps visible but small?", ask = true },
    { text = "Now hover something Glass House has no price for (a quest item, your hearthstone).",
        screenshot = "other", wait = function()
            if not GameTooltip:IsVisible() then return false, "waiting for a tooltip" end
            local lines, n = gameTooltipLines()
            if hasOurLine(lines) then return false, "that one has a Glass House price" end
            local small = {}
            for i = 1, n do if lines[i] and lines[i].gap then small[#small + 1] = i end end
            DB.polishOther = { small = small, scanned = n }
            return true, #small == 0 and string.format("no line in the small font (%d checked)", n)
                or ("lines still small: " .. table.concat(small, ", "))
        end },
    { text = "Do all of its lines look normal size?", ask = true },
    { text = "Putting your tooltip settings back.", auto = true,
        run = function() return polishRestore() and "restored" or "nothing to put back" end },
})

--------------------------------------------------------------------------------
-- #15: the guards on the live client. The Post cover over the real Post button
-- and a post through it; the buy warnings on Blizzard's and Auctionator's
-- confirmations; the merchant tooltip line and the notice; and when the
-- buyback page reads settled after MERCHANT_UPDATE (at the event, on the next
-- frame, at BAG_UPDATE_DELAYED: Codex round 2). The overpay ratio is lowered to
-- 0.5x in memory for the run, so an ordinary purchase warns; a /reload or the
-- last step puts it back (it's never saved).
--------------------------------------------------------------------------------

local function guards()
    local GH = global("GlassHouse")
    return GH and GH.Guards
end

local ratioOriginal
local function ratioOverride()
    local G = guards()
    if not G then return false end
    if not ratioOriginal then ratioOriginal = G.Ratio end
    G.Ratio = function() return 0.5 end
    return true
end
local function ratioRestore()
    local G = guards()
    if not (G and ratioOriginal) then return false end
    G.Ratio = ratioOriginal
    ratioOriginal = nil
    return true
end

-- The buyback page at a moment: its count and its newest entry.
local function pageNow()
    local okN, n = pcall(global("GetNumBuybackItems"))
    n = okN and num(n) or nil
    local newest
    if n and n > 0 then
        local okL, link = pcall(global("GetBuybackItemLink"), n)
        newest = okL and plain(link) or nil
    end
    return { n = n, newest = newest }
end

local guardWatch = CreateFrame("Frame")
local nextFrame = CreateFrame("Frame")
nextFrame:Hide()
local waiting
nextFrame:SetScript("OnUpdate", function(self)
    self:Hide()
    if waiting then waiting.nextFrame = pageNow(); waiting = nil end
end)
guardWatch:SetScript("OnEvent", function(_, event)
    if not (DB and DB.guards) then return end
    local g = DB.guards
    if event == "AUCTION_HOUSE_AUCTION_CREATED" then g.posted = true; return end
    if event == "COMMODITY_PURCHASE_SUCCEEDED" then g.bought = true; return end
    g.timing = g.timing or {}
    local rec = { event = event, at = pageNow(), t = GetTime() }
    if event ~= "BAG_UPDATE_DELAYED" then
        -- A second event before the next frame leaves the first without one: coalesced.
        waiting = rec
        nextFrame:Show()
    end
    g.timing[#g.timing + 1] = rec
    while #g.timing > 80 do table.remove(g.timing, 1) end
end)
Probe:RegisterEvents(guardWatch, { "AUCTION_HOUSE_AUCTION_CREATED", "COMMODITY_PURCHASE_SUCCEEDED", "MERCHANT_SHOW",
    "MERCHANT_UPDATE", "BAG_UPDATE_DELAYED" })

local function warningText(G)
    local w = G and G.buy and G.buy.warning
    if not (w and w:IsVisible()) then return nil end
    local _, target = w:GetPoint(1)
    return plain(w.text:GetText()), target
end
local function tipLine(find)
    if not GameTooltip:IsVisible() then return nil end
    for i = 1, 40 do
        local fs = global("GameTooltipTextLeft" .. i)
        local ok, text = pcall(function() return fs and fs:GetText() end)
        text = ok and plain(text) or nil
        if type(text) == "string" and text:find(find, 1, true) then return text end
    end
end

Probe:Steps("guards", {
    title = "#15: the guards (posting, buying, vendor sales)",
    { text = "Type /reload, so Glass House and this probe start fresh.", reload = true },
    { text = "Recording, and lowering the overpay ratio to 0.5x for this run (in memory only).", auto = true,
        run = function()
            DB.guards = {}
            return ratioOverride() and "ready" or "Glass House isn't loaded"
        end },
    { text = "At a faction auction house, Sell tab: put in ONE Linen Cloth (or another cheap trade good a vendor "
        .. "buys) and set its price to 1c. Don't post yet.", screenshot = "cover", wait = function()
            local G = guards()
            local c = G and G.post.cover
            if not (c and c:IsVisible()) then return false, "waiting for the Below vendor button" end
            local v = G.post.values or {}
            DB.guards.cover = { vendor = v.vendor, unit = v.unit, after = v.after }
            return true, "the cover is up"
        end },
    { text = "Is a red Below vendor button over Post, with the figures under it?", ask = true },
    { text = "Click Below vendor, then change the price to 2c.", wait = function()
            local G = guards()
            if G.post.ack then DB.guards.acked = true end
            if DB.guards.acked and not G.post.ack and G.post.cover:IsVisible() then return true, "asked again" end
            return false, DB.guards.acked and "now change the price" or "waiting for the click"
        end },
    { text = "Click Below vendor, then Post: the cloth posts at 2c (cancel it after, if you like).", wait = function()
            if DB.guards.posted then return true, "posted" end
            return false, "waiting for the post"
        end },
    { text = "Did it post normally, with no error?", ask = true },
    { text = "Buy tab: search Linen Cloth (or another cheap commodity), select it, set the quantity to 1 and "
        .. "click Buy. Don't confirm yet.", screenshot = "commodity", wait = function()
            local text = warningText(guards())
            if not text then return false, "waiting for the red line on the buy dialog" end
            DB.guards.commodity = text
            return true, text
        end },
    { text = "Is the red line under the buy dialog? Click Buy Now to buy that one (a few copper).", wait = function()
            if DB.guards.bought then return true, "bought" end
            return false, "waiting for the purchase"
        end },
    { text = "Now a plain white or grey piece of gear (no \"of the ...\"): select one of its auctions and click Buyout. "
        .. "Then Cancel.", screenshot = "buyout", wait = function()
            local text = warningText(guards())
            if not text then return false, "waiting for the red line on the buyout popup" end
            DB.guards.item = text
            return true, text
        end },
    { text = "Was the red line under the buyout popup?", ask = true },
    { text = "If Auctionator is on: its Shopping tab, search Linen Cloth, click its result, then Buy; at its "
        .. "confirmation, Cancel.", screenshot = "atr-commodity", wait = function()
            if not global("AuctionatorBuyCommodityFrame") then return true, "Auctionator isn't loaded: skipped" end
            local G = guards()
            local text, target = warningText(G)
            if text and G.atr.commodity and target == G.atr.commodity.dialog then
                DB.guards.atrCommodity = text
                return true, text
            end
            return false, "waiting for the red line on Auctionator's confirmation"
        end },
    { text = "If Auctionator is on: search a plain piece of gear, click one of its auctions to buy, then Cancel.",
        screenshot = "atr-item", wait = function()
            if not global("AuctionatorBuyItemFrame") then return true, "Auctionator isn't loaded: skipped" end
            local G = guards()
            local text, target = warningText(G)
            if text and G.atr.item and target == G.atr.item.dialog then
                DB.guards.atrItem = text
                return true, text
            end
            return false, "waiting for the red line on Auctionator's item dialog"
        end },
    { text = "Were Auctionator's red lines in place (or skipped without it)?", ask = true },
    { text = "Close the auction house. In combat (a mob or a target dummy), use an item from your bags "
        .. "(a potion, a usable trinket).", ask = true },
    { text = "Go to a merchant and hover a stack of cloth (or anything the AH pays more for).",
        screenshot = "tooltip", wait = function()
            local line = tipLine("Worth more on the AH")
            if not line then return false, "waiting for a tooltip with the Worth more line" end
            DB.guards.tip = line
            return true, line
        end },
    { text = "Sell that stack (right-click).", screenshot = "notice", wait = function()
            local n = guards().sale.notice
            if not (n and n:IsVisible()) then return false, "waiting for the notice" end
            DB.guards.notice = plain(n.text:GetText())
            return true, "the notice is up"
        end },
    { text = "Sell two more stacks the AH pays more for, one right after the other (or let a junk seller sell "
        .. "several at once).", wait = function()
            local sold = #guards().sale.sold
            if sold >= 3 then return true, sold .. " listed" end
            return false, sold .. " listed so far"
        end },
    { text = "Open the merchant's Buyback tab and buy back the first stack you sold.", wait = function()
            local p = pageNow()
            DB.guards.pageMax = math.max(DB.guards.pageMax or 0, p.n or 0)
            if p.n and p.n < DB.guards.pageMax then return true, "bought back" end
            return false, "waiting for the buyback"
        end },
    { text = "Does the notice still list the same sales, nothing new after the buyback?", ask = true },
    { text = "Close the merchant. Putting the ratio back.", auto = true,
        run = function() return ratioRestore() and "restored" or "nothing to put back" end },
})

--------------------------------------------------------------------------------
-- Boot
--------------------------------------------------------------------------------

local boot = CreateFrame("Frame")
Probe:RegisterEvents(boot, { "ADDON_LOADED" })
boot:SetScript("OnEvent", function(_, _, name)
    if name ~= ADDON then return end
    local ms = debugprofilestop() - FILE_T   -- this module's SavedVariables were read in between
    Probe:Ready()
    if type(GlassHouseProbeDB) ~= "table" then GlassHouseProbeDB = {} end
    DB = GlassHouseProbeDB
    if type(DB.log) ~= "table" then DB.log = {} end
    Probe:UseLog(DB.log, MAX_LOG)
    DB.loads = (DB.loads or 0) + 1
    DB.loadsLog = DB.loadsLog or {}
    DB.loadsLog[#DB.loadsLog + 1] = { n = DB.loads, ms = ms, keys = DB.pricesKeys or 0, at = time() }
    while #DB.loadsLog > 20 do table.remove(DB.loadsLog, 1) end
    local list = { "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "REPLICATE_ITEM_LIST_UPDATE" }
    for _, e in ipairs(THROTTLE_EVENTS) do list[#list + 1] = e end
    Probe:RegisterEvents(events, list)
    hookPreview()   -- GlassHouse loads first (its name sorts first); the step tries again
    say(string.format("loaded (%d loads; SavedVariables in %.1f ms, %s prices). /fp house for the commands",
        DB.loads, ms, tostring(DB.pricesKeys or 0)))
end)

NS._test = {
    Probe = Probe, bonusIDs = bonusIDs, pack = pack, unpack = unpack_, key = key, percentile = percentile,
    ruleset = ruleset, serverField = serverField, scan = function() return S end, ah = ah,
    BOUNDARY = BOUNDARY, checkPersisted = checkPersisted, SENTINEL_KEY = SENTINEL_KEY, whisper = whisper,
    polishOverride = polishOverride, polishRestore = polishRestore, ratioOverride = ratioOverride,
    ratioRestore = ratioRestore,
}
