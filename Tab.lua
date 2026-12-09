-- Tab.lua: the Glass House tab in the auction house (docs/PLAN.md "The tab").
--
-- LibAHTab-1-0 adds it: a tab made with Blizzard's PanelTemplates_ functions
-- taints the bags, even in combat after leaving the auction house (its
-- README). It is embedded in Libs\LibAHTab at Auctionator/LibAHTab 2ddbec5
-- (revision 5, which knows Forever's WOW_PROJECT_CAMELOT; the repo has no
-- tags), and LibStub hands over a newer copy another addon loaded.
--
-- Layout (the owner's UX review, 2026-12-09):
--   Auction prices
--   [Scan auction house]  status (ready, the countdown, progress, the outcome)
--   Last scanned 3 h ago, at 01:01 · Horde, PvE
--   Keep the auction house open until the scan finishes.
--   ----------------------------------------------------------------
--   Saved prices                 | Item tooltip      [Configure tooltips]
--     Items and variants  35,801 | Example with your settings. ...
--     Contributing scans       5 |   (the example tooltip)
--   Your last scan               |
--     Auctions read ...          |
-- The button has its own place on the heading's row: in game the example once
-- failed to show, and a button anchored under it went with it (#28).
-- The last scan's time shows once, at the top. The small button by the gold is
-- hidden while the tab shows: the same control twice on one screen.

GlassHouse = GlassHouse or {}
local GH = GlassHouse
local Store, Scan = GH.Store, GH.Scan

local Tab = {}
GH.Tab = Tab

local TAB_ID = "GlassHouse"
local LEFT_W, RIGHT_X = 330, 390     -- the lower columns: the figures, then the tooltip
local frame, control, previewTip
local rows = {}          -- the figures' rows, by key: { label, value } font strings
Tab.rows = rows
local shown = {}         -- what the summary was drawn from: { t, report, phase }

-- The figures' rows, by section: a key, its label.
local SAVED = {
    { "prices", "Items and variants", "How many items, and weapon or armor variants (\"of the Bear\"), "
        .. "have a saved price for this market." },
    { "scans", "Contributing scans", "How many scans the saved prices come from: an item a newer scan "
        .. "didn't see keeps the price from the last scan that did." },
}
local LAST = {
    { "auctions", "Auctions read" },
    { "items", "Different items" },
    { "updated", "Prices updated" },
    { "took", "Duration" },
    { "noLink", "Gear without a link" },
}

local function partitionName(p)
    local ruleset, faction = p:match("^(.-):(.*)$")
    return ruleset and (faction .. ", " .. ruleset) or p
end

local function duration(secs)
    secs = math.floor(secs + 0.5)
    if secs < 60 then return secs .. " s" end
    return string.format("%d min %d s", math.floor(secs / 60), secs % 60)
end

-- When the newest scan of this market was: "3 h ago, at 01:01" (the clock
-- time within a day), "saving now", "never".
local function whenText(p, newest)
    if not p then return "unknown: this character's ruleset isn't known yet" end
    -- The batch is written before its prices: its time isn't a finished scan yet.
    if Scan.Phase() == "saving" then return "saving now" end
    if not newest then return "never" end
    local when = GH.Ago(newest.t)
    if GetServerTime() - newest.t < 86400 then when = when .. date(", at %H:%M", newest.t) end
    return when
end

-- The top line: the last scan's time and the market, once.
local function lastLine(p, newest)
    local when = whenText(p, newest)
    local market = p and (" · " .. partitionName(p)) or ""
    if when == "never" then return "No scan yet" .. market end
    if when == "saving now" then return "Saving the scan now" .. market end
    if not p then return "Last scanned: " .. when end
    return "Last scanned " .. when .. market
end

-- The figures: the saved prices for this character's market (how many items
-- and variants have one, and from how many scans: an item last seen in an
-- older scan keeps that scan's price), then the counts of this account's own
-- last scan when that scan is the newest batch (GlassHouseDB.scanReport
-- carries its batch's time). A scan finished by a reload during its save
-- writes no report, and a newer batch may come from elsewhere: the report
-- then describes an older scan, and its rows stay hidden (Codex on #27).
function Tab.Summary()
    local out = {}
    local p = Store.Partition()
    local newest = p and Store.Newest(p)
    out.when = whenText(p, newest)
    out.last = lastLine(p, newest)
    if not p then return out end
    local n, scans = Store.Count(p)
    out.prices = GH.Count(n)
    out.scans = GH.Count(scans)
    local r = GH.db and GH.db.scanReport
    if r and r.p == p and r.set and newest and r.batchT == newest.t then
        out.auctions = GH.Count(r.rows)
        out.items = GH.Count(r.items)
        out.updated = string.format("%s (%s new)", GH.Count(r.set), GH.Count(r.added or 0))
        out.took = duration(r.secs or 0)
        if (r.noLink or 0) > 0 then
            out.noLink = GH.Count(r.noLink)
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

-- Under the example, aligned with it: the way to the settings (the UX
-- re-review: the button belongs to the content it controls). The column rule
-- ends at the lower of the two columns' content, not at the frame's bottom.
-- Offsets from the frame's top; the example's height is in its own scale.
local PREVIEW_Y, BUTTON_GAP, BUTTON_H, ROW_H = -184, 10, 24, 14
local sep
local function layout()
    local depth = -PREVIEW_Y
    if previewTip and previewTip:IsShown() then
        depth = depth + previewTip:GetHeight() * previewTip:GetScale()
    end
    local button = Tab.optionsButton
    button:ClearAllPoints()
    button:SetPoint("TOPLEFT", frame, "TOPLEFT", RIGHT_X, -(depth + BUTTON_GAP))
    depth = depth + BUTTON_GAP + BUTTON_H
    for _, r in pairs(rows) do
        if r.label:IsShown() then depth = math.max(depth, -r.y + ROW_H) end
    end
    sep:ClearAllPoints()
    sep:SetPoint("TOPLEFT", frame, "TOPLEFT", RIGHT_X - 20, -134)
    sep:SetPoint("BOTTOMRIGHT", frame, "TOPLEFT", RIGHT_X - 19, -depth)
    Tab.ruleDepth = depth
end

-- The example: the column's width, and down to the frame's bottom edge, less
-- the button under it.
local function drawPreview()
    -- Made at the first draw, never with the tab at AUCTION_HOUSE_SHOW: a
    -- GameTooltip made there (under the tab or UIParent alike) reports itself
    -- shown and visible but isn't drawn until the auction house is reopened;
    -- one made at the tab's first show is (measured, #28, GlassHouseProbe run #1058).
    if not previewTip then
        previewTip = CreateFrame("GameTooltip", "GlassHouseTabPreview", frame, "GameTooltipTemplate")
        Tab.preview = previewTip
    end
    local holder = Tab.previewHolder
    local top, bottom = holder:GetTop(), frame:GetBottom()
    GH.Tooltip.Preview(previewTip, frame, holder, false, holder:GetWidth(),
        top and bottom and (top - bottom - 16 - BUTTON_GAP - BUTTON_H) or nil)
    layout()
end

local function drawSummary()
    shown.t, shown.report, shown.phase = source()
    local s = Tab.Summary()
    Tab.lastText:SetText(s.last)
    for key, r in pairs(rows) do
        local v = s[key]
        r.label:SetShown(v ~= nil)
        r.value:SetShown(v ~= nil)
        r.value:SetText(v or "")
    end
    Tab.lastHeader:SetShown(s.auctions ~= nil)
    layout()
end

-- From Scan.UpdateUI, four times a second while the auction house is open:
-- the summary is redrawn when a scan starts saving and once it's saved; in
-- between, only the last scan's age moves ("just now", then "15 min ago";
-- Codex on #27).
function Tab.Update()
    if not (frame and frame:IsVisible()) then return end
    local t, report, phase = source()
    if t ~= shown.t or report ~= shown.report or phase ~= shown.phase then return drawSummary() end
    local p = Store.Partition()
    Tab.lastText:SetText(lastLine(p, p and Store.Newest(p)))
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

-- A section's rows: labels at x, values right-aligned at the column's edge.
local function section(list, x, y, width)
    for _, row in ipairs(list) do
        local label = text(frame, "GameFontHighlight", x, y)
        label:SetText(row[2])
        label:SetTextColor(0.85, 0.85, 0.85)
        local value = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        value:SetPoint("TOPRIGHT", frame, "TOPLEFT", x + width, y)
        value:SetJustifyH("RIGHT")
        rows[row[1]] = { label = label, value = value, y = y }
        if row[3] then
            -- Its meaning on hover: a font string takes no mouse, a frame over it does.
            local hover = CreateFrame("Frame", nil, frame)
            hover:SetAllPoints(label)
            hover:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:AddLine(row[2], 1, 1, 1)
                GameTooltip:AddLine(row[3], nil, nil, nil, true)
                GameTooltip:Show()
            end)
            hover:SetScript("OnLeave", function() GameTooltip:Hide() end)
            rows[row[1]].hover = hover
        end
        y = y - 20
    end
    return y
end

local function rule(x1, y1, x2, y2)
    local t = frame:CreateTexture(nil, "ARTWORK")
    t:SetColorTexture(1, 0.82, 0, 0.25)
    t:SetPoint("TOPLEFT", frame, "TOPLEFT", x1, y1)
    t:SetPoint("BOTTOMRIGHT", frame, "TOPLEFT", x2, y2)
    return t
end

local function build()
    local ah = AuctionHouseFrame
    -- Under the title bar, above the bottom strip (the gold and the tabs).
    -- LibAHTab's CreateTab hides it until its tab is clicked.
    frame = CreateFrame("Frame", "GlassHouseTabFrame", ah)
    frame:SetPoint("TOPLEFT", ah, "TOPLEFT", 4, -60)
    frame:SetPoint("BOTTOMRIGHT", ah, "BOTTOMRIGHT", -4, 27)
    Tab.frame = frame

    -- The scan: the action, its status beside it (a stable place for every
    -- state), the last scan once, and the one instruction.
    text(frame, "GameFontNormalLarge", 20, -16):SetText("Auction prices")
    control = Scan.NewControl(frame, 180, 28, 360, 22, "Scan auction house")
    control:SetPoint("TOPLEFT", frame, "TOPLEFT", 20, -44)
    control.status:SetFontObject("GameFontHighlight")
    Tab.control = control
    Tab.lastText = text(frame, "GameFontHighlight", 20, -82, 720)
    local keep = GH.HintText(frame, "OVERLAY")
    keep:SetPoint("TOPLEFT", frame, "TOPLEFT", 20, -102)
    keep:SetText("Keep the auction house open until the scan finishes.")
    Tab.keepText = keep
    rule(20, -124, 20 + LEFT_W + 400, -125)

    -- Lower left: the figures.
    local y = -138
    text(frame, "GameFontNormal", 20, y):SetText("Saved prices")
    y = section(SAVED, 32, y - 22, LEFT_W - 12)
    Tab.lastHeader = text(frame, "GameFontNormal", 20, y - 10)
    Tab.lastHeader:SetText("Your last scan")
    section(LAST, 32, y - 32, LEFT_W - 12)
    -- The column rule (layout() sets its length).
    sep = frame:CreateTexture(nil, "ARTWORK")
    sep:SetColorTexture(1, 0.82, 0, 0.25)
    Tab.rule = sep

    -- Lower right: an example tooltip with the settings, then the way to them.
    text(frame, "GameFontNormal", RIGHT_X, -138):SetText("Item tooltip")
    local options = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    options:SetSize(170, BUTTON_H)
    options:SetText("Configure tooltips")
    options:SetScript("OnClick", function() GH.Options.Open() end)
    Tab.optionsButton = options
    local caption = GH.HintText(frame, "OVERLAY")
    caption:SetPoint("TOPLEFT", frame, "TOPLEFT", RIGHT_X, -162)
    caption:SetText("Example with your settings. Prices are illustrative.")
    Tab.caption = caption
    local holder = CreateFrame("Frame", nil, frame)
    holder:SetPoint("TOPLEFT", frame, "TOPLEFT", RIGHT_X, PREVIEW_Y)
    holder:SetPoint("RIGHT", frame, "RIGHT", -20, 0)
    holder:SetHeight(1)
    Tab.previewHolder = holder
    layout()

    frame:SetScript("OnShow", function()
        local small = Scan.SmallControl()
        if small then small:Hide() end
        drawSummary()
        drawPreview()
        Scan.UpdateUI()
    end)
    frame:SetScript("OnHide", function()
        local small = Scan.SmallControl()
        if small then small:Show() end
        if previewTip then previewTip:Hide() end   -- none before the first show
    end)
end

-- After a settings change, an open tab's example follows it.
function Tab.Refresh()
    if frame and frame:IsVisible() then drawPreview() end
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
