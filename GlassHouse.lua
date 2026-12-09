-- GlassHouse.lua: the bootstrap. It loads last (GlassHouse.toc).
--
-- The design is docs/PLAN.md; the API for other addons is docs/API.md.

local ADDON = ...
GlassHouse = GlassHouse or {}
local GH = GlassHouse
local Store, Scan = GH.Store, GH.Scan

GH.NAME = "Glass House"
GH.VERSION = C_AddOns.GetAddOnMetadata(ADDON, "Version") or "?"

local function say(msg)
    print("|cff7fd4ffGlass|r House: " .. msg)
end
GH.Say = say

-- GlassHouseDB is account-wide. Its shape is docs/PLAN.md "Data model"; once
-- released it is a contract: add fields, never repurpose them.
--   prices[partition][key]  = unitCopper * 65536 + slot
--   batches[partition][slot] = { t, by, src, gen, n }
--   stats[partition][itemKey] = ratio * 2^43 + quantity * 2^20 + auctions
--   gen[partition]          = the partition's generation
--   lastScan                = time() of our last answered full scan
--   scanReport              = the last scan's measurements (peakKB, maxMs, rows, keys)
--   settings                = { tooltip }
local function initDB()
    if type(GlassHouseDB) ~= "table" then GlassHouseDB = {} end
    local d = GlassHouseDB
    d.version = d.version or 1
    d.prices = type(d.prices) == "table" and d.prices or {}
    d.batches = type(d.batches) == "table" and d.batches or {}
    d.stats = type(d.stats) == "table" and d.stats or {}
    d.gen = type(d.gen) == "table" and d.gen or {}
    d.settings = type(d.settings) == "table" and d.settings or {}
    if d.settings.tooltip == nil then d.settings.tooltip = true end
    GH.db = d
end

local function help()
    say("version " .. GH.VERSION .. ".")
    say("/gh scan: a full scan (the auction house open; or its Full scan button).")
    say("/gh status: the prices held and the next full scan.")
    say("/gh price <item link or itemID>: one item's price.")
    say("/gh tooltip: prices on tooltips on or off.")
end

local function status()
    local p = Store.Partition()
    if not p then return say("this character's ruleset isn't known yet.") end
    local n, batches = Store.Count(p)
    local newest = Store.Newest(p)
    local wait = Scan.ReadyIn()
    local next = wait > 0 and string.format("in %d min", math.ceil(wait / 60)) or "ready"
    -- At an auction house that isn't a faction one, no scan is available here (Codex on #22).
    if Scan.IsOpen() and not Scan.AtFactionHouse() then next = "not at this auction house" end
    say(string.format("%s: %d prices from %d scan%s%s. Next scan available: %s.", p, n, batches, batches == 1 and "" or "s",
        newest and (", the newest " .. GH.Ago(newest.t)) or "", next))
    if Scan.IsOpen() then
        local npc = Scan.Auctioneer()
        say(string.format("auction house: auctioneer %s, %s.", npc and tostring(npc) or "unknown",
            Scan.AtFactionHouse() and "a faction house" or "not a faction house: full scans only at a faction one"))
    end
    -- The addon's memory, garbage included (the plan's target: about 3 MB at rest).
    UpdateAddOnMemoryUsage()
    say(string.format("memory: %.1f MB.", GetAddOnMemoryUsage(ADDON) / 1024))
end

local function price(arg)
    local item = tonumber(arg) or (arg ~= "" and arg) or nil
    if not item then return say("/gh price <item link or itemID>") end
    local copper, seenAt, exact, source = GH.API.GetPrice(item)
    if not copper then
        -- A name isn't looked up: only a link or an itemID (the owner typed "Linen Cloth").
        if not tonumber(arg) and not arg:find("item:", 1, true) then
            return say("/gh price takes an item link (shift-click the item) or an itemID, such as /gh price 2589.")
        end
        return say("no price for " .. arg .. ".")
    end
    say(string.format("%s: %s, seen %s%s (%s)", arg, GH.Money(copper), GH.Ago(seenAt),
        exact and "" or ", the cheapest variant", source))
    local market, q, a, marketAt = GH.API.GetMarket(item)
    if q then
        -- A variant's price can be older than its item's figures (Codex on #23): their age then.
        local when = marketAt ~= seenAt and string.format(" (the item's, seen %s)", GH.Ago(marketAt)) or ""
        say(string.format("  market value %s; %d with a buyout in %d auction%s%s.",
            market and GH.Money(market) or "over 163x the lowest", q, a, a == 1 and "" or "s", when))
    end
end

SLASH_GLASSHOUSE1 = "/gh"
SLASH_GLASSHOUSE2 = "/glasshouse"
SlashCmdList.GLASSHOUSE = function(msg)
    msg = (msg or ""):match("^%s*(.-)%s*$")
    local cmd, rest = msg:match("^(%S*)%s*(.-)$")
    cmd = cmd:lower()
    if cmd == "version" then
        say("version " .. GH.VERSION)
    elseif cmd == "scan" then
        local ok, why = Scan.Start()
        if ok then say("full scan started: keep the auction house open.") else say("can't scan: " .. why) end
    elseif cmd == "status" then
        status()
    elseif cmd == "price" then
        price(rest)
    elseif cmd == "tooltip" then
        GH.db.settings.tooltip = not GH.db.settings.tooltip
        say("prices on tooltips " .. (GH.db.settings.tooltip and "on." or "off."))
    else
        help()
    end
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("PLAYER_LOGOUT")
frame:SetScript("OnEvent", function(self, event, name)
    if event == "ADDON_LOADED" and name == ADDON then
        self:UnregisterEvent("ADDON_LOADED")
        initDB()
    elseif event == "PLAYER_LOGIN" then
        GH.Tooltip.Initialize()
    elseif event == "PLAYER_LOGOUT" then
        -- A commit still merging is finished before the SavedVariables are written.
        Store.FinishAll()
    end
end)

GH._test = GH._test or {}
GH._test.initDB = initDB
