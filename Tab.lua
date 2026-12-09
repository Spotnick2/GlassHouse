-- Tab.lua: the Glass House tab in the auction house (docs/PLAN.md "The tab").
--
-- LibAHTab-1-0 adds it: a tab made with Blizzard's PanelTemplates_ functions
-- taints the bags, even in combat after leaving the auction house (its
-- README). It is embedded in Libs\LibAHTab at Auctionator/LibAHTab 2ddbec5
-- (revision 5, which knows Forever's WOW_PROJECT_CAMELOT; the repo has no
-- tags), and LibStub hands over a newer copy another addon loaded.
--
-- The tab holds the scan, with a large button and its bar, the last scan's
-- figures, and the way to the options page. The small button by the gold is
-- hidden while the tab shows: the same control twice on one screen.

GlassHouse = GlassHouse or {}
local GH = GlassHouse
local Store, Scan = GH.Store, GH.Scan

local Tab = {}
GH.Tab = Tab

local TAB_ID = "GlassHouse"
local frame, control
local rows = {}          -- the summary's rows, by key: { label, value } font strings
Tab.rows = rows
local shown = {}         -- what the summary was drawn from: { t, report, phase }

local LabelColor = { 1, 0.82, 0 }

-- The summary's rows: a key, its label.
local ROWS = {
    { "when", "Last full scan" },
    { "prices", "Prices saved" },
    { "auctions", "Auctions read" },
    { "items", "Items" },
    { "updated", "Prices updated" },
    { "took", "Took" },
    { "noLink", "Gear without a link" },
}

local function partitionName(p)
    local ruleset, faction = p:match("^(.-):(.*)$")
    return ruleset and (faction .. ", " .. ruleset) or p
end

-- When the newest scan of this market was, as the summary's first row says it.
local function whenText(p, newest)
    if not p then return "this character's ruleset isn't known yet" end
    -- The batch is written before its prices: its time isn't a finished scan yet.
    if Scan.Phase() == "saving" then return "saving now" end
    if not newest then return "never" end
    local when = GH.Ago(newest.t)
    if GetServerTime() - newest.t < 86400 then when = when .. date(" (%H:%M)", newest.t) end
    return when
end

-- The last scan's figures: the saved prices and the newest batch for this
-- character's market; the counts of this account's own last scan when that
-- scan is the newest batch (GlassHouseDB.scanReport carries its batch's time).
-- A scan finished by a reload during its save writes no report, and a newer
-- batch may come from elsewhere: the report then describes an older scan, and
-- its rows stay hidden (Codex on #27).
function Tab.Summary()
    local out = {}
    local p = Store.Partition()
    local newest = p and Store.Newest(p)
    out.when = whenText(p, newest)
    if not p then return out end
    local n, scans = Store.Count(p)
    out.prices = string.format("%d, from %d scan%s (%s)", n, scans, scans == 1 and "" or "s", partitionName(p))
    local r = GH.db and GH.db.scanReport
    if r and r.p == p and r.set and newest and r.batchT == newest.t then
        out.auctions = tostring(r.rows)
        out.items = tostring(r.items)
        out.updated = string.format("%d (%d new)", r.set, r.added or 0)
        out.took = string.format("%d s", r.secs or 0)
        if (r.noLink or 0) > 0 then
            out.noLink = string.format("%d: they count for their item only", r.noLink)
        end
    end
    return out
end

-- What the summary is drawn from: the newest batch, this account's last scan
-- report and the scan's phase (a batch is saved before its report).
local function source()
    local p = Store.Partition()
    local newest = p and Store.Newest(p)
    return newest and newest.t or false, GH.db and GH.db.scanReport or false, Scan.Phase()
end

local function drawSummary()
    shown.t, shown.report, shown.phase = source()
    local s = Tab.Summary()
    for _, row in ipairs(ROWS) do
        local key = row[1]
        local v = s[key]
        rows[key].label:SetShown(v ~= nil)
        rows[key].value:SetShown(v ~= nil)
        rows[key].value:SetText(v or "")
    end
end

-- From Scan.UpdateUI, four times a second while the auction house is open:
-- the summary is redrawn when a scan starts saving and once it's saved; in
-- between, only its age moves ("just now", then "15 min ago"; Codex on #27).
function Tab.Update()
    if not (frame and frame:IsVisible()) then return end
    local t, report, phase = source()
    if t ~= shown.t or report ~= shown.report or phase ~= shown.phase then return drawSummary() end
    local p = Store.Partition()
    rows.when.value:SetText(whenText(p, p and Store.Newest(p)))
end

local function text(parent, font, x, y, width)
    local fs = parent:CreateFontString(nil, "OVERLAY", font)
    fs:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
    if width then
        fs:SetWidth(width)
        fs:SetJustifyH("LEFT")
    end
    return fs
end

local function build()
    local ah = AuctionHouseFrame
    -- Under the title bar, above the bottom strip (the gold and the tabs).
    -- LibAHTab's CreateTab hides it until its tab is clicked.
    frame = CreateFrame("Frame", "GlassHouseTabFrame", ah)
    frame:SetPoint("TOPLEFT", ah, "TOPLEFT", 4, -60)
    frame:SetPoint("BOTTOMRIGHT", ah, "BOTTOMRIGHT", -4, 27)
    Tab.frame = frame

    local y = -16
    text(frame, "GameFontNormalLarge", 20, y):SetText("Full scan")
    y = y - 26
    text(frame, "GameFontHighlight", 20, y, 640):SetText(
        "Every auction's price at once, in about a minute. Keep the auction house open until the "
        .. "reading is done. The server allows one full scan about every 15 minutes.")
    y = y - 44
    control = Scan.NewControl(frame, 160, 30, 420, 22, "Full scan")
    control:SetPoint("TOPLEFT", frame, "TOPLEFT", 20, y)
    control.status:SetFontObject("GameFontHighlight")
    Tab.control = control

    y = y - 54
    text(frame, "GameFontNormalLarge", 20, y):SetText("Last scan")
    y = y - 28
    for _, row in ipairs(ROWS) do
        local label = text(frame, "GameFontNormal", 20, y)
        label:SetText(row[2])
        label:SetTextColor(LabelColor[1], LabelColor[2], LabelColor[3])
        local value = text(frame, "GameFontHighlight", 200, y, 460)
        rows[row[1]] = { label = label, value = value }
        y = y - 20
    end

    y = y - 20
    text(frame, "GameFontNormalLarge", 20, y):SetText("Tooltips")
    y = y - 30
    local options = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    options:SetSize(160, 24)
    options:SetPoint("TOPLEFT", frame, "TOPLEFT", 20, y)
    options:SetText("Options")
    options:SetScript("OnClick", function() GH.Options.Open() end)
    Tab.optionsButton = options
    local hint = text(frame, "GameFontHighlightSmall", 190, y - 6, 470)
    hint:SetText("Which prices show on item tooltips, with a preview.")

    frame:SetScript("OnShow", function()
        local small = Scan.SmallControl()
        if small then small:Hide() end
        drawSummary()
        Scan.UpdateUI()
    end)
    frame:SetScript("OnHide", function()
        local small = Scan.SmallControl()
        if small then small:Show() end
    end)
end

-- Once, at the first auction house window: the tab and its frame.
function Tab.Create()
    if frame or not rawget(_G, "AuctionHouseFrame") then return end
    local lib = LibStub("LibAHTab-1-0", true)
    if not lib or lib:DoesIDExist(TAB_ID) then return end
    build()
    lib:CreateTab(TAB_ID, frame, "Glass House", "Glass House")
end

local events = CreateFrame("Frame")
events:RegisterEvent("AUCTION_HOUSE_SHOW")
events:SetScript("OnEvent", function() Tab.Create() end)
