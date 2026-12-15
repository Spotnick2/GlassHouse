-- The Glass House tab in the auction house (docs/PLAN.md "The tab"): made
-- once through LibAHTab at the first auction house window, its frame hidden
-- until its tab is clicked, the scan control (the only one: none by the gold
-- since #36) refreshed while the auction house is open, the last scan's
-- figures, Blizzard's tabs hiding it again, and the way to the options page.
dofile("tests/wow_stubs.lua")
dofile("tests/harness.lua")

local ah = WoW.auctionHouse()
local CLOTH, SWORD = 2589, 15211
WoW.items[CLOTH] = { class = 7, stack = 20 }
WoW.items[SWORD] = { class = 2, stack = 1 }

local GH = loadAddon()
local Scan, Tab = GH.Scan, GH.Tab
local LibAHTab = LibStub("LibAHTab-1-0")

check(LibAHTab ~= nil, "LibAHTab-1-0 loads from Libs")
check(not LibAHTab:DoesIDExist("GlassHouse") and Tab.frame == nil, "no tab before the auction house opens")

WoW.fire("AUCTION_HOUSE_SHOW")
check(LibAHTab:DoesIDExist("GlassHouse"), "the first auction house window adds the tab")
local tabButton = LibAHTab:GetButton("GlassHouse")
eq(tabButton:GetText(), "Glass House", "  named Glass House")
check(not Tab.frame:IsShown(), "  its frame hidden until the tab is clicked")
eq(Tab.frame:GetParent(), ah, "  and parented to the auction house window")
check(Scan.SmallControl == nil, "no scan button by the gold (#36): it covered other addons' views")
for _, f in ipairs(WoW.frames) do
    if f ~= Tab.control and f.GetText and f.GetParent and f:GetParent() == ah
        and (f:GetText() == "Full scan" or f:GetText() == "Scan auction house") then
        check(false, "  a scan button parented to the auction house window itself")
    end
end

WoW.fire("AUCTION_HOUSE_CLOSED")
WoW.fire("AUCTION_HOUSE_SHOW")
check(LibAHTab:DoesIDExist("GlassHouse") and Tab.frame, "opening it again keeps the one tab (no error)")
-- A GameTooltip made during the first AUCTION_HOUSE_SHOW isn't drawn in that
-- session (measured, #28): the example is made at the tab's first show.
check(Tab.preview == nil and rawget(_G, "GlassHouseTabPreview") == nil, "no example tooltip before the tab is first shown")

-- Clicking the tab: LibAHTab clears Blizzard's display mode and shows our frame.
tabButton._scripts.OnClick(tabButton)
check(Tab.frame:IsVisible(), "clicking the tab shows its frame")
eq(ah.title, "Glass House", "  the window's title says Glass House")
check(tabButton._selected, "  its tab is selected")
eq(Tab.control:GetText(), "Scan auction house", "the tab's large button reads Scan auction house")
local r, g = Tab.control.status:GetTextColor()
check(Tab.control.status:GetText():find("Ready", 1, true) and g > 0.9 and r < 0.6, "  its status beside it: ready, in green")

-- The summary: before any scan.
local s = Tab.Summary()
eq(s.when, "never", "before any scan the last full scan is never")
eq(s.last, "No scan yet · Horde, PvE", "  the top line says so, with the market")
check(s.prices == "0" and s.scans == "0", "  no prices for this market")
eq(s.auctions, nil, "  no scan figures yet")
check(not Tab.rows.auctions.label:IsShown() and not Tab.rows.auctions.value:IsShown(), "  their rows hidden")
check(not Tab.lastHeader:IsShown(), "  and their heading")
eq(Tab.lastText:GetText(), "No scan yet · Horde, PvE", "  the drawn top line")
check(Tab.rows.when == nil, "the last scan's time shows once, at the top: no row repeats it")

-- The example tooltip: with the saved settings, without Shift, and the way to them.
local function tipText(tip)
    local out = {}
    for i = 1, tip:NumLines() do
        local l, rr = (tip._lines or {})[i] or "", (tip._linesRight or {})[i]
        out[#out + 1] = rr and (l .. " = " .. rr) or l
    end
    return table.concat(out, " | ")
end
check(Tab.preview:IsShown() and tipText(Tab.preview):find("Lowest buyout · each = " .. GH.Money(123400), 1, true),
    "the tab shows an example tooltip")
check(not tipText(Tab.preview):find("Stack of", 1, true), "  without Shift: the stack line (With Shift) not there")
eq(Tab.optionsButton:GetText(), "Configure tooltips", "  and a Configure tooltips button")
check(Tab.preview:GetNumPoints() > 0, "  the example is anchored once drawn (SetOwner drops earlier points, WowTestKit #145)")
eq(select(2, Tab.preview:GetPoint(1)), Tab.previewHolder, "  on its place in the right column")
eq(select(2, Tab.optionsButton:GetPoint(1)), Tab.frame, "  the button anchored to the tab, never to the example")
-- Under the example, aligned with it (the UX re-review); the column rule ends
-- at the lower of the two columns' content.
Tab.preview:SetHeight(200)
Tab.Refresh()
Tab.preview:SetHeight(200)   -- Preview may lay the tooltip out again; the size the layout reads
Tab.Refresh()
local h = Tab.preview:GetHeight() * Tab.preview:GetScale()
local _, _, _, bx, by = Tab.optionsButton:GetPoint(1)
check(bx == 390 and by == -(184 + h + 10), "  the button just under the example, at its left edge")
eq(Tab.ruleDepth, 184 + h + 10 + 24, "  the column rule down to the button's bottom")
eq(select(5, Tab.rule:GetPoint(2)), -Tab.ruleDepth, "  drawn to there")
Tab.preview:SetHeight(10)
Tab.rows.noLink.label:Show()
Tab.Refresh()
Tab.preview:SetHeight(10)
Tab.Refresh()
eq(Tab.ruleDepth, -Tab.rows.noLink.y + 14, "  or to the left column's last row when that's lower")
Tab.rows.noLink.label:Hide()
eq(Tab.rows.scans.label:GetText(), "Contributing scans", "the scans row reads Contributing scans")
for _, fs in ipairs({ Tab.caption, Tab.keepText }) do
    local r = fs:GetTextColor()
    check(fs._fontTemplate == "GameFontHighlightSmall" and r == GH.HINT_GREY,
        "  '" .. fs:GetText() .. "' in the hint grey (the UX re-review)")
end
GameTooltip:Hide()
Tab.rows.scans.hover._scripts.OnEnter(Tab.rows.scans.hover)
check(GameTooltip:IsShown() and table.concat(GameTooltip._lines or {}, " "):find("keeps the price from the last scan", 1, true),
    "  its meaning on hover")
Tab.rows.scans.hover._scripts.OnLeave(Tab.rows.scans.hover)
Tab.preview:SetFrameStrata("TOOLTIP")       -- GameTooltipTemplate's own strata
Tab.Refresh()
eq(Tab.preview:GetFrameStrata(), Tab.frame:GetFrameStrata(), "  the example in the tab's strata, under the Settings window")
-- /gh line and /gh tooltip before the options page was ever built (Codex on #29).
check(GH.Options.controls == nil, "the options page not built yet")
SlashCmdList.GLASSHOUSE("line market on")
check(tipText(Tab.preview):find("Market value", 1, true), "  /gh line redraws the tab's example")
SlashCmdList.GLASSHOUSE("tooltip")
check(tipText(Tab.preview):find("Prices on tooltips are off.", 1, true), "  and /gh tooltip")
SlashCmdList.GLASSHOUSE("tooltip")
SlashCmdList.GLASSHOUSE("line market off")
check(not tipText(Tab.preview):find("Market value", 1, true), "  back off")
-- A switch on the options page, opened from the tab, redraws the tab's example.
GH.Options.panel:Show()
local quantity
for _, w in ipairs(WoW.frames) do
    if w.label and w.label.GetText and w.label:GetText() == "Available quantity" then quantity = w end
end
quantity:SetChecked(true)
quantity._scripts.OnClick(quantity)
check(tipText(Tab.preview):find("Available = 212 items · 14 auctions", 1, true), "  so does a switch on the options page")
quantity:SetChecked(false)
quantity._scripts.OnClick(quantity)
GH.Options.panel:Hide()

-- A scan from the tab's button: its control follows it, then the summary.
WoW.ah.rows = {
    { id = CLOTH, count = 20, buyout = 2000, link = WoW.link(CLOTH) },
    { id = CLOTH, count = 3, buyout = 271, link = WoW.link(CLOTH) },
    { id = SWORD, count = 1, buyout = 50000, link = WoW.link(SWORD, { 12718 }) },
    { id = SWORD, count = 1, buyout = 30000, link = nil },
}
Tab.control._scripts.OnClick(Tab.control)
eq(Scan.Phase(), "waiting", "the tab's button starts a scan")
Scan.UpdateUI()
eq(Tab.control:GetText(), "Cancel", "  it reads Cancel")
check(Tab.control.bar:IsShown(), "  its bar shows")
-- The ticker moves the wait's seconds with no other call (it went with the
-- small control before #36: the tab's status needs it alone).
WoW.advance(3)
check(Tab.control.bar.text:GetText():find("Waiting for the server... 3 s", 1, true),
    "  the open auction house's ticker moves the wait: " .. tostring(Tab.control.bar.text:GetText()))
WoW.ah.live = true
WoW.fire("REPLICATE_ITEM_LIST_UPDATE")
local guard = 0
while Scan.Phase() ~= "saving" and guard < 50 do WoW.tick(); guard = guard + 1 end
eq(Scan.Phase(), "saving", "the scan reaches its save")
Scan.UpdateUI()
eq(Tab.lastText:GetText(), "Saving the scan now · Horde, PvE", "  meanwhile the top line reads saving, not its batch's time")
for _ = 1, 20 do WoW.tick() end
eq(Scan.Phase(), "idle", "read and saved")
Scan.UpdateUI()
check(not Tab.control:IsEnabled() and Tab.control:GetText() == Scan.Clock(Scan.WaitIn()),
    "  then the tab's button counts down, greyed")

s = Tab.Summary()
eq(s.when, "just now, at " .. date("%H:%M", GetServerTime()), "the summary: the last full scan, just now, its clock time")
eq(s.last, "Last scanned just now, at " .. date("%H:%M", GetServerTime()) .. " · Horde, PvE", "  the top line")
check(s.prices ~= "0" and s.scans == "1", "  the prices saved, from one scan: " .. s.prices)
eq(s.auctions, "4", "  the auctions read")
eq(s.updated, "3 (3 new)", "  the prices updated")
eq(s.noLink, "1", "  the gear without a link")
check(s.took:find(" s$"), "  how long it took")

-- What the frame shows: the drawn rows follow the summary once a scan is saved.
local function shown(key)
    local r = Tab.rows[key]
    return r.label:IsVisible() and r.value:IsVisible() and r.value:GetText()
end
eq(shown("auctions"), "4", "the tab shows the auctions read after the scan")
eq(shown("noLink"), s.noLink, "  and the gear row, since some came without a link")
check(Tab.lastHeader:IsVisible(), "  under its heading")
-- Large counts with the client's separator.
GH.db.scanReport.rows = 35801
eq(Tab.Summary().auctions, "35,801", "large counts with the client's thousands separator")
GH.db.scanReport.rows = 4

-- The age moves while the tab stays open (Codex on #27).
WoW.epoch = WoW.epoch + 15 * 60
Scan.UpdateUI()
check(Tab.lastText:GetText():find("^Last scanned 15 min ago, at"), "the last scan's age moves while the tab stays open: "
    .. Tab.lastText:GetText())
eq(shown("auctions"), "4", "  its figures stay")

-- Another market's report isn't shown as this one's.
GH.db.scanReport.p = "PvE:Alliance"
s = Tab.Summary()
eq(s.auctions, nil, "a report from the other faction's market isn't shown here")
GH.db.scanReport.p = "PvE:Horde"

-- The options button opens the options page, which leaves the auction house open.
Tab.optionsButton._scripts.OnClick(Tab.optionsButton)
eq(WoW.openedCategory, "Glass House", "Options opens the Glass House settings page")
check(ah:IsShown(), "  with the auction house still open")

-- Blizzard's own tab: SetDisplayMode, which LibAHTab hooks to hide our frame.
ah:SetDisplayMode({ "BrowseResultsFrame" })
check(not Tab.frame:IsShown(), "Blizzard's own tab hides ours")
check(not tabButton._selected, "  our tab is deselected")

-- A reload during the next scan's save (Codex on #27): the logout finishes
-- its prices but writes no report, so the last report is the older scan's.
-- The new batch is the last full scan; the older scan's figures don't show.
WoW.fire("AUCTION_HOUSE_SHOW")
WoW.epoch = WoW.epoch + 16 * 60
local before = GH.db.scanReport
WoW.ah.rows = {}
for i = 1, 3000 do WoW.ah.rows[i] = { id = 70000 + i, count = 4, buyout = 8 } end
Scan.Start()
WoW.ah.live = true
WoW.fire("REPLICATE_ITEM_LIST_UPDATE")
guard = 0
while Scan.Phase() == "reading" and guard < 200 do WoW.tick(); guard = guard + 1 end
WoW.profileStep = 1
WoW.tick()
eq(Scan.Phase(), "saving", "a big save under way")
WoW.fire("PLAYER_LOGOUT")
WoW.profileStep = 0.01
GH._test.resetScan()                  -- the reload: a fresh scan state, the saved data kept
eq(GH.db.scanReport, before, "  the logout wrote no new report")
s = Tab.Summary()
eq(s.when, "just now, at " .. date("%H:%M", GetServerTime()), "  the last full scan is the new batch")
eq(s.scans, "2", "  both scans' prices count")
eq(s.auctions, nil, "  the older scan's figures aren't shown as the new one's")
eq(s.updated, nil, "  nor its prices updated")

-- Every widget method the tab and LibAHTab called exists on Forever's build (dump 71309).
local recorded = Kit.checkMethods({ allow = {} })
check(recorded > 20, "the tab's method calls were recorded and checked: " .. tostring(recorded))

done("test_tab")
