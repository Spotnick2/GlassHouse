-- Scan.lua: the full scan (docs/PLAN.md "Scan"; measured in docs/FOREVER-PROBE.md).
--
-- C_AuctionHouse.ReplicateItems(), then the first REPLICATE_ITEM_LIST_UPDATE
-- with rows: measured (run #939), it comes about 23 s after the call and
-- already holds every row (341 057); some 165 000 more follow with the count
-- unchanged, so the event is unregistered at the first. The rows go when the
-- auction house closes (run #935), so the read must finish while it is open:
-- about 40 s at 2 ms a frame (66 rows/ms). Closing it before then stops the
-- scan, and nothing in the prices changes. The commit that follows doesn't
-- need the rows and runs to the end, the auction house open or not.
--
-- The server answers about one full scan every 15 minutes (measured: an
-- unanswered call doesn't restart the wait, which lasts 12-23 minutes). No
-- API says when, so the time of our last answered scan is kept and the button
-- waits 15 minutes after it. Auctionator saves the time it asked, answered or
-- not, so its time is only a hint on the status line.

local ADDON = ...
GlassHouse = GlassHouse or {}
local GH = GlassHouse
local Store = GH.Store

local Scan = {}
GH.Scan = Scan

local THROTTLE_S = 15 * 60
local ANSWER_S = 90                        -- measured 23 s; a throttled call gets no answer at all
local BUDGET_MS, CHECK_ROWS = 2, 32        -- 2 ms a frame, the clock read every 32 rows
local WEAPON, ARMOR = 2, 4                 -- the classes whose links carry a variant's bonus ID
local ITEMS = 2 ^ 20

local S = { phase = "idle" }               -- idle, waiting, reading, saving
local auctioneer                           -- the NPC ID that opened the auction house; false: none read
local pending                              -- a cancelled call the server may still answer: { endAt }
local ahOpen = false
local classOf = {}                         -- itemID -> classID (false: unknown), per session

local events = CreateFrame("Frame")
local worker = CreateFrame("Frame")

local function say(msg) GH.Say(msg) end

local function refresh() if Scan.UpdateUI then Scan.UpdateUI() end end

--------------------------------------------------------------------------------
-- The throttle.
--------------------------------------------------------------------------------

-- Our newest answered full scan, as time().
function Scan.LastAnswered()
    return GH.db and GH.db.lastScan or 0
end

-- Seconds since Auctionator last asked for a full scan, when that's under 15
-- minutes: the server may not answer ours. Its saved time is written before
-- it calls ReplicateItems, answered or not, so it never blocks a scan.
function Scan.OtherAsked()
    local A = rawget(_G, "Auctionator")
    local st = type(A) == "table" and type(A.SavedState) == "table" and A.SavedState
    local t = st and tonumber(st.TimeOfLastReplicateScan)
    if not t then return nil end
    local ago = time() - t
    if ago >= 0 and ago < THROTTLE_S then return ago end
    return nil
end

-- Seconds before a cancelled call stops being listened for; 0 when none is.
function Scan.PendingIn()
    return pending and math.max(0, pending.endAt - GetTime()) or 0
end

-- Seconds before the button can start a scan: the throttle, or a cancelled
-- call still pending.
function Scan.WaitIn()
    return math.max(Scan.ReadyIn(), Scan.PendingIn())
end

-- 754 s as "12:34".
local function clock(secs)
    secs = math.max(0, math.ceil(secs))
    return string.format("%d:%02d", math.floor(secs / 60), secs % 60)
end
Scan.Clock = clock

-- Seconds until the next full scan should be answered; 0 when it should be now.
function Scan.ReadyIn()
    local last = Scan.LastAnswered()
    if last <= 0 then return 0 end
    return math.max(0, last + THROTTLE_S - time())
end

function Scan.Phase() return S.phase end
function Scan.IsOpen() return ahOpen end

--------------------------------------------------------------------------------
-- Which auction house (docs/PLAN.md "Which auction house"). The goblin houses
-- (Booty Bay, Gadgetzan, Everlook, Riverglades...) are one separate,
-- cross-faction market, Blackwater: its listings must never go into the
-- faction's prices. No API names the open house, so the auctioneer does: only
-- a listed faction-capital auctioneer counts, anything else (a goblin one, an
-- unclassified one, none read) refuses the scan.
--------------------------------------------------------------------------------

-- Wowhead Forever, 2026-12-08: every one is in a faction capital.
local FACTION_AUCTIONEERS = {
    [8673] = true, [9856] = true, [8724] = true,                    -- Orgrimmar
    [8672] = true, [8721] = true, [15675] = true, [15676] = true,   -- Undercity
    [15682] = true, [15683] = true, [15684] = true, [15686] = true,
    [8674] = true, [8722] = true,                                   -- Thunder Bluff
    [8670] = true, [8719] = true, [15659] = true,                   -- Stormwind
    [8671] = true, [8720] = true, [9859] = true,                    -- Ironforge
    [8723] = true, [15679] = true,                                  -- Darnassus
}

-- A creature GUID's NPC ID ("Creature-0-server-instance-zone-ID-spawn"), or nil.
function Scan.NpcID(guid)
    if type(guid) ~= "string" or (issecretvalue and issecretvalue(guid)) then return nil end
    local kind, id = guid:match("^(%a+)%-%d+%-%d+%-%d+%-%d+%-(%d+)%-")
    if kind ~= "Creature" then return nil end
    return tonumber(id)
end

-- The auctioneer the open auction house was opened at (false: none read), and
-- whether it's a faction house a scan may read.
function Scan.Auctioneer() return auctioneer end
function Scan.AtFactionHouse() return auctioneer and FACTION_AUCTIONEERS[auctioneer] == true or false end

local function houseRefusal()
    return string.format("Glass House scans at a faction auction house only, for now (auctioneer %s)",
        auctioneer and tostring(auctioneer) or "unknown")
end

--------------------------------------------------------------------------------
-- Reading the rows.
--------------------------------------------------------------------------------

local function classOfItem(itemID)
    local c = classOf[itemID]
    if c == nil then
        c = false
        local fn = C_Item and C_Item.GetItemInfoInstant
        if fn then
            local ok, _, _, _, _, _, classID = pcall(fn, itemID)
            if ok and type(classID) == "number" then c = classID end
        end
        classOf[itemID] = c
    end
    return c
end

-- The one bonus ID of a link whose bonus count is 1, read in place (no table:
-- this runs for every weapon and armor row). nil otherwise.
local ONE_BONUS = "item:%-?%d+" .. string.rep(":[^:|]*", 11) .. ":1:(%d+)"
function Scan.OneBonus(link)
    if type(link) ~= "string" then return nil end
    return tonumber(link:match(ONE_BONUS))
end

-- The first read keeps each item's quantity and auctions (Q * 2^20 + A, each
-- capped before it's packed so neither spills into the other). The second
-- keeps, per item, the cheapest auctions covering 15 % of Q (Store.RankAdd);
-- the market value comes from them when the item's price wins the merge
-- (docs/PLAN.md "Market stats").
local Q_UNIT, Q_MAX, A_MAX = 2 ^ 20, Store.Q_MAX, Store.A_MAX
local function tally(itemID, count)
    local s = S.supply[itemID]
    if not s then
        s = 0
        S.items = S.items + 1
    end
    local a = s % Q_UNIT
    local q = (s - a) / Q_UNIT + count
    if q > Q_MAX then q = Q_MAX end
    if a < A_MAX then a = a + 1 end
    S.supply[itemID] = q * Q_UNIT + a
end

-- A row's item and unit price when it counts, else nil (the same rule in
-- both reads; measured: a row's price doesn't change when read again).
local function priced(A, i)
    local _, _, count, _, _, _, _, _, _, buyout, _, _, _, _, _, _, itemID = A.GetReplicateItemInfo(i)
    if not itemID and S.pass == 1 then S.noItem = S.noItem + 1 end   -- reported: the quantity check (#23)
    if not (itemID and count and buyout and count > 0 and buyout > 0 and itemID < ITEMS) then return nil end
    local unit = math.ceil(buyout / count)
    if unit > Store.MAX_COPPER then return nil end   -- checked before it's counted, not at commit
    return itemID, unit, count
end

local function rankRow(A, i)
    local itemID, unit, count = priced(A, i)
    local s = itemID and S.supply[itemID]
    if not s then return end                 -- not counted, or not seen by the first read
    local q = (s - s % Q_UNIT) / Q_UNIT
    local heaps = S.heaps
    local h = heaps[itemID]
    if not h then
        h = {}
        heaps[itemID] = h
    end
    local before = #h
    S.sums[itemID] = Store.RankAdd(h, Store.PackSample(unit, count), Store.Target(q), S.sums[itemID] or 0)
    local after = #h
    if after ~= before then
        S.live = S.live + after - before
        if S.live > S.livePeak then S.livePeak = S.live end
        if after > S.heapMax then S.heapMax = after end
    end
end

-- A base key's stats number, from its heap, when its price wins the merge.
-- Its heap goes then: the scan's memory shrinks as the save runs.
local function statsFor(key, copper)
    if key >= ITEMS then return nil end
    local h, s = S.heaps[key], S.supply[key]
    S.heaps[key] = nil
    if not (h and s) then return nil end
    local a = s % Q_UNIT
    local q = (s - a) / Q_UNIT
    return Store.PackStats(Store.MarketValue(h, S.sums[key], Store.Target(q), copper), copper, q, a)
end

local function lower(staging, key, unit)
    local old = staging[key]
    if not old then
        staging[key] = unit
        S.keys = S.keys + 1
    elseif unit < old then
        staging[key] = unit
    end
end

-- One row: its unit price toward its item's key, and toward its variant's
-- key when a weapon or armor link carries one bonus ID. A row without a
-- positive count and buyout is skipped; a row without all its info still
-- counts when it has both (measured, run #939).
local function readRow(A, i, staging)
    local itemID, unit, count = priced(A, i)
    if not itemID then
        S.skipped = S.skipped + 1
        return
    end
    lower(staging, itemID, unit)
    tally(itemID, count)
    local cls = classOfItem(itemID)
    if cls == WEAPON or cls == ARMOR then
        local link = A.GetReplicateItemLink(i)
        if not link then
            S.noLink = S.noLink + 1      -- measured: 44 % of gear rows; their variant is unknown
            return
        end
        local bonus = Scan.OneBonus(link)
        local key = bonus and Store.Key(itemID, bonus)
        if key then lower(staging, key, unit) end
    end
end

local function stopWorker() worker:SetScript("OnUpdate", nil) end

local function finish(msg)
    stopWorker()
    events:UnregisterEvent("REPLICATE_ITEM_LIST_UPDATE")
    S = { phase = "idle", note = msg, noteAt = GetTime() }
    refresh()
end

-- Stopped before the commit: nothing in the prices changed. `note` is the
-- status line's short form of `msg`.
local function abort(msg, note)
    finish(note)
    say(msg)
end

-- One frame's work, measured: the longest is reported (the plan's budget + 5 ms).
local function timed(t0)
    local dt = debugprofilestop() - t0
    if dt > S.maxMs then S.maxMs = dt end
end

local function onSaved()
    local c = S.commit
    local secs = GetTime() - S.callAt
    local msg = string.format("Scan saved: %d prices (%d new) from %d auctions, in %d s.", c.set, c.added, S.n,
        math.floor(secs + 0.5))
    if S.noLink > 0 then
        msg = msg .. string.format(" %d gear auctions came without a link: they count for their item only.", S.noLink)
    end
    -- The plan's measurements (docs/PLAN.md "Verification"), kept for the next read of the saved file.
    msg = msg .. string.format(" Memory at the end of the reads: %.1f MB; longest frame %.1f ms.",
        S.peakKB / 1024, S.maxMs)
    if GH.db then
        -- KB without a collection (garbage included); the second read's time;
        -- the most ranked auctions held at once, and in one item.
        GH.db.scanReport = { t = time(), rows = S.n, keys = S.keys, read1KB = math.floor(S.read1KB + 0.5),
            peakKB = math.floor(S.peakKB + 0.5), maxMs = math.floor(S.maxMs * 10 + 0.5) / 10,
            secs = math.floor(secs + 0.5), rankSecs = math.floor(S.rankSecs + 0.5),
            ranked = S.livePeak, heapMax = S.heapMax, items = S.items, skipped = S.skipped,
            noItem = S.noItem, p = S.p, batchT = S.batchT, set = c.set, added = c.added, noLink = S.noLink }
    end
    finish(string.format("Saved %d prices", c.set))
    say(msg)
end

local function startSaving()
    stopWorker()
    S.phase = "saving"
    local batch = { t = GetServerTime(), by = UnitName("player") or "?", src = "me" }
    S.batchT = batch.t
    local c, why = Store.Begin(S.p, S.staging, batch, statsFor)
    if not c then return abort("The scan couldn't be saved (" .. tostring(why) .. "). Nothing changed.", "Not saved") end
    S.commit = c
    worker:SetScript("OnUpdate", function()
        local t0 = debugprofilestop()
        local doneSaving = c:Step(BUDGET_MS)
        timed(t0)
        if doneSaving then onSaved() else refresh() end
    end)
    refresh()
end

local function memoryKB()
    UpdateAddOnMemoryUsage()
    return GetAddOnMemoryUsage(ADDON) or 0
end

-- Both reads are the "reading" phase (Cancel and a closed auction house stop
-- either, and nothing changed). The second starts on the next frame, from row
-- 0; the save begins only after its last row.
local function readWork(t0)
    local A = C_AuctionHouse
    local i, n, staging, second = S.i, S.n, S.staging, S.pass == 2
    while i < n do
        local stop = math.min(n, i + CHECK_ROWS)
        if second then
            while i < stop do
                rankRow(A, i)
                i = i + 1
            end
        else
            while i < stop do
                readRow(A, i, staging)
                i = i + 1
            end
        end
        if debugprofilestop() - t0 >= BUDGET_MS then break end
    end
    S.i = i
    if i < n then return refresh() end
    if not second then
        S.read1KB = memoryKB()
        S.pass, S.i, S.rankAt = 2, 0, GetTime()
        return refresh()
    end
    -- Everything is live together here: the saved prices and stats, the
    -- staged prices, the counts and the ranked auctions.
    S.rankSecs = GetTime() - S.rankAt
    S.peakKB = memoryKB()
    startSaving()
end

-- The whole frame is timed, the reads' ends included: the memory reading and
-- the save's start count toward the longest frame (Codex on #23). A save the
-- store refused has already reset the scan: nothing left to time.
local function readSlice()
    local t0, scan = debugprofilestop(), S
    readWork(t0)
    if S == scan then timed(t0) end
end

--------------------------------------------------------------------------------
-- Starting and stopping.
--------------------------------------------------------------------------------

-- Starts a full scan. Returns true, or false and why not.
function Scan.Start()
    if S.phase ~= "idle" then return false, "a scan is already running." end
    if not ahOpen then return false, "open the auction house first." end
    if not Scan.AtFactionHouse() then return false, houseRefusal() .. "." end
    local p = Store.Partition()
    if not p then return false, "this character's ruleset isn't known yet: try again in a moment." end
    if Store.Busy(p) then return false, "the last prices are still being saved." end
    -- The event names no request: a new call before the cancelled one is
    -- answered or timed out couldn't tell their answers apart.
    if pending then
        return false, string.format("the cancelled scan may still be answered: try again in %d s.",
            math.ceil(Scan.PendingIn()))
    end
    local wait = Scan.ReadyIn()
    if wait > 0 then
        return false, string.format("the server allows a full scan about every 15 minutes: the next in %d min.",
            math.ceil(wait / 60))
    end
    local A = C_AuctionHouse
    if not (A and A.ReplicateItems) then return false, "this client has no full scan." end
    local token = {}
    S = { phase = "waiting", p = p, callAt = GetTime(), token = token }
    events:RegisterEvent("REPLICATE_ITEM_LIST_UPDATE")
    local ok, err = pcall(A.ReplicateItems)
    if not ok then
        finish(nil)
        return false, "the scan failed: " .. tostring(err)
    end
    C_Timer.After(ANSWER_S, function()
        if S.token == token and S.phase == "waiting" then
            abort("No answer from the server: it allows a full scan about every 15 minutes. Try again in a few minutes.",
                "No answer from the server")
        end
    end)
    refresh()
    return true
end

-- Cancels a scan still fetching (waiting or reading): nothing changes. The
-- save can't be cancelled (docs/PLAN.md "Scan": a commit always ends); it
-- takes a few seconds. Returns true, or false and why not.
function Scan.Cancel()
    if S.phase == "saving" then return false, "the prices are being saved: a few seconds." end
    if S.phase ~= "waiting" and S.phase ~= "reading" then return false, "no scan is running." end
    local wasWaiting, callAt = S.phase == "waiting", S.callAt
    abort("Scan cancelled. Nothing changed.", "Cancelled")
    if wasWaiting then
        -- The server may still answer this call (and start its 15 minutes):
        -- it stays pending until answered or until its own deadline, and no
        -- new scan starts meanwhile. The timer ends this call only.
        local req = { endAt = callAt + ANSWER_S }
        pending = req
        events:RegisterEvent("REPLICATE_ITEM_LIST_UPDATE")
        C_Timer.After(math.max(0, req.endAt - GetTime()), function()
            if pending == req then
                pending = nil
                events:UnregisterEvent("REPLICATE_ITEM_LIST_UPDATE")
                refresh()
            end
        end)
    end
    return true
end

local function onRows()
    local n = C_AuctionHouse.GetNumReplicateItems()
    if not (n and n > 0) then return end
    if pending then
        -- Cancelled while waiting, and the server answered anyway: its 15
        -- minutes run from now, so the countdown says so. Nothing is read.
        pending = nil
        events:UnregisterEvent("REPLICATE_ITEM_LIST_UPDATE")
        if GH.db then GH.db.lastScan = time() end
        refresh()
        return
    end
    if S.phase ~= "waiting" then return end
    events:UnregisterEvent("REPLICATE_ITEM_LIST_UPDATE")
    if GH.db then GH.db.lastScan = time() end
    S.phase, S.n, S.i, S.keys, S.skipped, S.noLink, S.staging = "reading", n, 0, 0, 0, 0, {}
    S.pass, S.supply, S.heaps, S.sums, S.maxMs, S.peakKB, S.read1KB = 1, {}, {}, {}, 0, 0, 0
    S.live, S.livePeak, S.heapMax, S.items, S.rankSecs, S.noItem = 0, 0, 0, 0, 0, 0
    worker:SetScript("OnUpdate", readSlice)
    refresh()
end

events:RegisterEvent("AUCTION_HOUSE_SHOW")
events:RegisterEvent("AUCTION_HOUSE_CLOSED")
events:SetScript("OnEvent", function(_, event)
    if event == "REPLICATE_ITEM_LIST_UPDATE" then
        onRows()
    elseif event == "AUCTION_HOUSE_SHOW" then
        ahOpen = true
        auctioneer = Scan.NpcID(UnitGUID("npc")) or false
        if Scan.ShowUI then Scan.ShowUI() end
        refresh()
    elseif event == "AUCTION_HOUSE_CLOSED" then
        ahOpen = false
        if S.phase == "waiting" or S.phase == "reading" then
            abort("Scan stopped: the auction house closed before every auction was read. Nothing changed.",
                "Stopped: the auction house closed")
        end
        if Scan.HideUI then Scan.HideUI() end
    end
end)

--------------------------------------------------------------------------------
-- The scan's controls: a button, its status line and a progress bar. One sits
-- in the window's bottom strip right of the gold (MoneyFrameBorder,
-- Blizzard_AuctionHouseFrame.xml): free on every tab, while the strip's right
-- end holds Cancel Auction and the Buyout buttons. The Glass House tab has a
-- large one (Tab.lua). Every control shows the same state.
--------------------------------------------------------------------------------

local ui                                   -- the small one by the gold
local controls = {}

-- The status line's text, whether the button can start a scan, and during a
-- scan its overall progress (0-1): waiting is the first 30 % (measured: an
-- answer in about 23 s, counted against 25), the two reads up to 90 % (half
-- each), saving the rest.
local WAIT_PART, READ_PART, TYPICAL_WAIT_S = 0.3, 0.6, 25
function Scan.Status()
    local p = S.phase
    if p == "waiting" then
        local waited = GetTime() - S.callAt
        return string.format("Waiting for the server... %d s", math.floor(waited)), false,
            WAIT_PART * math.min(1, waited / TYPICAL_WAIT_S)
    elseif p == "reading" then
        local done = S.i / S.n
        return string.format("Reading %d/2, %d%%: keep the auction house open", S.pass, math.floor(100 * done)),
            false, WAIT_PART + READ_PART * (S.pass - 1 + done) / 2
    elseif p == "saving" then
        local c = S.commit
        local done = math.min(1, (c.set + c.kept) / math.max(1, S.keys))
        return string.format("Saving %d%%", math.floor(100 * done)), false, WAIT_PART + READ_PART + (1 - WAIT_PART - READ_PART) * done
    end
    local wait, text = Scan.WaitIn()
    if not Scan.AtFactionHouse() then
        return houseRefusal(), false
    elseif pending then
        text = "Waiting out the cancelled scan: " .. clock(Scan.PendingIn())
    elseif wait > 0 then
        text = "Next scan available in " .. clock(wait)
    else
        text = "Ready for a full scan"
        local other = Scan.OtherAsked()
        if other then
            text = text .. string.format(" (Auctionator asked %d min ago: the server may not answer)",
                math.floor(other / 60))
        end
    end
    -- The last scan's outcome, for a minute.
    if S.note and GetTime() - S.noteAt < 60 then text = S.note .. ". " .. text end
    return text, wait <= 0
end

local function updateControl(c, text, can, progress)
    local p = S.phase
    if p == "waiting" or p == "reading" then
        c:SetText("Cancel")
        c:SetEnabled(true)
    elseif p == "saving" then
        c:SetText("Saving...")
        c:SetEnabled(false)
    else
        -- Grey while the server won't answer, with the time left on it.
        local wait = Scan.WaitIn()
        c:SetText(wait > 0 and clock(wait) or c.idleText)
        c:SetEnabled(can)
    end
    -- Green when a scan can start; grey while it can't; white during one.
    if p == "idle" and can then
        c.status:SetTextColor(0.45, 1, 0.45)
    elseif p == "idle" then
        c.status:SetTextColor(0.75, 0.75, 0.75)
    else
        c.status:SetTextColor(1, 1, 1)
    end
    if GameTooltip:GetOwner() == c and GameTooltip:IsShown() then Scan.ShowTooltip(c) end
    if progress then
        c.status:Hide()
        c.bar:SetValue(progress)
        c.bar.text:SetText(text)
        c.bar:Show()
    else
        c.bar:Hide()
        c.status:SetText(text)
        c.status:Show()
    end
end

function Scan.UpdateUI()
    if #controls == 0 then return end
    local text, can, progress = Scan.Status()
    for _, c in ipairs(controls) do updateControl(c, text, can, progress) end
    if GH.Tab then GH.Tab.Update() end
end

-- The button's tooltip: when the saved prices were scanned, when the next
-- scan can be, then what the button does. Refreshed with the button while
-- it's shown. The last scan is the newest saved one, not lastScan: an answer
-- whose rows were never saved (cancelled, or the auction house closed during
-- the read) starts the 15 minutes but changes no price (Codex on #17).
function Scan.ShowTooltip(owner)
    local tt = GameTooltip
    tt:SetOwner(owner, "ANCHOR_RIGHT")
    tt:AddLine("Glass House full scan")
    local p = Store.Partition()
    local b = p and Store.Newest(p)
    local when = "never"
    if S.phase == "saving" then
        when = "saving now"
    elseif b then
        when = GH.Ago(b.t)
        if GetServerTime() - b.t < 86400 then when = when .. date(" (%H:%M)", b.t) end
    end
    tt:AddDoubleLine("Last full scan", when, 1, 0.82, 0, 1, 1, 1)
    if S.phase == "idle" and not Scan.AtFactionHouse() then
        tt:AddLine(houseRefusal() .. ": the goblin houses are a separate market.", 1, 0.3, 0.3, true)
    elseif S.phase == "idle" then
        local wait = Scan.WaitIn()
        tt:AddDoubleLine("Next scan available", wait > 0 and ("in " .. clock(wait)) or "now", 1, 0.82, 0, 1, 1, 1)
        local other = Scan.OtherAsked()
        if other then
            tt:AddLine(string.format("Auctionator asked %d min ago: the server may not answer.",
                math.floor(other / 60)), 0.6, 0.6, 0.6, true)
        end
    end
    tt:AddLine("Every auction's price, in about a minute. Keep the auction house open until "
        .. "the reading is done. The server allows one about every 15 minutes.", 1, 1, 1, true)
    tt:AddLine("Cancel stops it while it fetches, and nothing changes.", 1, 1, 1, true)
    tt:Show()
end

local function onClick()
    local ok, why
    if S.phase == "idle" then
        ok, why = Scan.Start()
        if not ok then say("can't scan: " .. why) end
    else
        ok, why = Scan.Cancel()
        if not ok then say("can't cancel: " .. why) end
    end
end

-- A new control on `parent`: the button (w x h, saying `idleText` when a scan
-- can start), its status line right of it, and the bar (barW x barH) in the
-- status line's place during a scan. The caller places the button.
function Scan.NewControl(parent, w, h, barW, barH, idleText)
    local c = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    c:SetSize(w, h)
    c:SetMotionScriptsWhileDisabled(true)   -- its tooltip shows while it's grey too
    c.idleText = idleText
    c:SetText(idleText)
    c.status = c:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    c.status:SetPoint("LEFT", c, "RIGHT", 8, 0)
    local bar = CreateFrame("StatusBar", nil, c)
    bar:SetSize(barW, barH)
    bar:SetPoint("LEFT", c, "RIGHT", 8, 0)
    bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
    bar:SetStatusBarColor(0.5, 0.83, 1)
    bar:SetMinMaxValues(0, 1)
    local bg = bar:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints(bar)
    bg:SetColorTexture(0, 0, 0, 0.5)
    bar.text = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    bar.text:SetPoint("CENTER", bar, "CENTER", 0, 0)
    bar:Hide()
    c.bar = bar
    c:SetScript("OnClick", onClick)
    c:SetScript("OnEnter", Scan.ShowTooltip)
    c:SetScript("OnLeave", function() GameTooltip:Hide() end)
    controls[#controls + 1] = c
    return c
end

-- The small control by the gold (nil before the auction house first opened).
function Scan.SmallControl() return ui end

function Scan.ShowUI()
    if not ui then
        local parent = rawget(_G, "AuctionHouseFrame")
        if not parent then return end
        ui = Scan.NewControl(parent, 100, 22, 260, 16, "Full scan")
        local gold = parent.MoneyFrameBorder
        if gold then
            ui:SetPoint("LEFT", gold, "RIGHT", 8, 0)
        else
            ui:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", 172, 4)
        end
        -- Above the window's own frames (its tabs, insets), so nothing covers the status.
        ui:SetFrameLevel(parent:GetFrameLevel() + 20)
    end
    if ui.ticker then ui.ticker:Cancel() end
    ui.ticker = C_Timer.NewTicker(0.25, Scan.UpdateUI)
end

function Scan.HideUI()
    if ui and ui.ticker then ui.ticker:Cancel(); ui.ticker = nil end
end

GH._test = GH._test or {}
GH._test.scanState = function() return S end
GH._test.resetScan = function()
    S, classOf, ahOpen, pending, auctioneer = { phase = "idle" }, {}, false, nil, nil
    stopWorker()
end
