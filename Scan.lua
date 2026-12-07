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
-- API says when, so the time of the last answered scan is kept, ours and
-- Auctionator's, and the button waits 15 minutes after the newer.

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
local ahOpen = false
local classOf = {}                         -- itemID -> classID (false: unknown), per session

local events = CreateFrame("Frame")
local worker = CreateFrame("Frame")

local function say(msg) GH.Say(msg) end

local function refresh() if Scan.UpdateUI then Scan.UpdateUI() end end

--------------------------------------------------------------------------------
-- The throttle.
--------------------------------------------------------------------------------

-- The newest answered full scan, ours or Auctionator's (its saved time), as time().
function Scan.LastAnswered()
    local mine = GH.db and GH.db.lastScan or 0
    local A = rawget(_G, "Auctionator")
    local st = type(A) == "table" and type(A.SavedState) == "table" and A.SavedState
    local theirs = st and tonumber(st.TimeOfLastReplicateScan) or 0
    return math.max(mine, theirs)
end

-- Seconds until the next full scan should be answered; 0 when it should be now.
function Scan.ReadyIn()
    local last = Scan.LastAnswered()
    if last <= 0 then return 0 end
    return math.max(0, last + THROTTLE_S - time())
end

function Scan.Phase() return S.phase end
function Scan.IsOpen() return ahOpen end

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
    local _, _, count, _, _, _, _, _, _, buyout, _, _, _, _, _, _, itemID = A.GetReplicateItemInfo(i)
    if not (itemID and count and buyout and count > 0 and buyout > 0 and itemID < ITEMS) then
        S.skipped = S.skipped + 1
        return
    end
    local unit = math.ceil(buyout / count)
    lower(staging, itemID, unit)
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

local function onSaved()
    local c = S.commit
    local secs = GetTime() - S.callAt
    local msg = string.format("Scan saved: %d prices (%d new) from %d auctions, in %d s.", c.set, c.added, S.n,
        math.floor(secs + 0.5))
    if S.noLink > 0 then
        msg = msg .. string.format(" %d gear auctions came without a link: they count for their item only.", S.noLink)
    end
    finish(string.format("Saved %d prices", c.set))
    say(msg)
end

local function startSaving()
    stopWorker()
    S.phase = "saving"
    local c, why = Store.Begin(S.p, S.staging, { t = GetServerTime(), by = UnitName("player") or "?", src = "me" })
    if not c then return abort("The scan couldn't be saved (" .. tostring(why) .. "). Nothing changed.", "Not saved") end
    S.commit = c
    worker:SetScript("OnUpdate", function()
        if c:Step(BUDGET_MS) then onSaved() else refresh() end
    end)
    refresh()
end

local function readSlice()
    local A = C_AuctionHouse
    local t0 = debugprofilestop()
    local i, n, staging = S.i, S.n, S.staging
    while i < n do
        local stop = math.min(n, i + CHECK_ROWS)
        while i < stop do
            readRow(A, i, staging)
            i = i + 1
        end
        if debugprofilestop() - t0 >= BUDGET_MS then break end
    end
    S.i = i
    if i >= n then startSaving() else refresh() end
end

--------------------------------------------------------------------------------
-- Starting and stopping.
--------------------------------------------------------------------------------

-- Starts a full scan. Returns true, or false and why not.
function Scan.Start()
    if S.phase ~= "idle" then return false, "a scan is already running." end
    if not ahOpen then return false, "open the auction house first." end
    local p = Store.Partition()
    if not p then return false, "this character's ruleset isn't known yet: try again in a moment." end
    if Store.Busy(p) then return false, "the last prices are still being saved." end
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

local function onRows()
    if S.phase ~= "waiting" then return end
    local n = C_AuctionHouse.GetNumReplicateItems()
    if not (n and n > 0) then return end
    events:UnregisterEvent("REPLICATE_ITEM_LIST_UPDATE")
    if GH.db then GH.db.lastScan = time() end
    S.phase, S.n, S.i, S.keys, S.skipped, S.noLink, S.staging = "reading", n, 0, 0, 0, 0, {}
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
-- The button and its status line, in the window's bottom strip right of the
-- gold (MoneyFrameBorder, Blizzard_AuctionHouseFrame.xml): free on every tab,
-- while the strip's right end holds Cancel Auction and the Buyout buttons.
--------------------------------------------------------------------------------

local ui

-- The status line's text, and whether the button can start a scan.
function Scan.Status()
    local p = S.phase
    if p == "waiting" then
        return string.format("Waiting for the server... %d s", math.floor(GetTime() - S.callAt)), false
    elseif p == "reading" then
        return string.format("Reading %d%%: keep the auction house open", math.floor(100 * S.i / S.n)), false
    elseif p == "saving" then
        local c = S.commit
        local total = math.max(1, S.keys)
        return string.format("Saving %d%%", math.floor(100 * math.min(1, (c.set + c.kept) / total))), false
    end
    local wait = Scan.ReadyIn()
    local text = wait > 0 and string.format("Next full scan in %d min", math.ceil(wait / 60)) or "Ready for a full scan"
    -- The last scan's outcome, for a minute.
    if S.note and GetTime() - S.noteAt < 60 then text = S.note .. ". " .. text end
    return text, wait <= 0
end

function Scan.UpdateUI()
    if not ui then return end
    local text, can = Scan.Status()
    ui.status:SetText(text)
    ui:SetEnabled(can)
end

function Scan.ShowUI()
    if not ui then
        local parent = rawget(_G, "AuctionHouseFrame")
        if not parent then return end
        ui = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
        ui:SetSize(100, 22)
        local gold = parent.MoneyFrameBorder
        if gold then
            ui:SetPoint("LEFT", gold, "RIGHT", 8, 0)
        else
            ui:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", 172, 4)
        end
        ui:SetText("Full scan")
        ui.status = ui:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        ui.status:SetPoint("LEFT", ui, "RIGHT", 8, 0)
        ui:SetScript("OnClick", function()
            local ok, why = Scan.Start()
            if not ok then say("can't scan: " .. why) end
        end)
        ui:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine("Glass House full scan")
            GameTooltip:AddLine("Every auction's price, in about a minute. Keep the auction house open until "
                .. "the reading is done. The server allows one about every 15 minutes.", 1, 1, 1, true)
            GameTooltip:Show()
        end)
        ui:SetScript("OnLeave", function() GameTooltip:Hide() end)
    end
    if ui.ticker then ui.ticker:Cancel() end
    ui.ticker = C_Timer.NewTicker(1, Scan.UpdateUI)
end

function Scan.HideUI()
    if ui and ui.ticker then ui.ticker:Cancel(); ui.ticker = nil end
end

GH._test = GH._test or {}
GH._test.scanState = function() return S end
GH._test.resetScan = function() S, classOf, ahOpen = { phase = "idle" }, {}, false; stopWorker() end
