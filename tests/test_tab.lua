-- The Glass House tab in the auction house (docs/PLAN.md "The tab"): made
-- once through LibAHTab at the first auction house window, its frame hidden
-- until its tab is clicked, the large scan control in step with the small
-- one, the last scan's figures, the small control hidden while the tab shows,
-- Blizzard's tabs hiding it again, and the way to the options page.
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
local small = Scan.SmallControl()
check(small and small:IsShown(), "the small button by the gold stays")

WoW.fire("AUCTION_HOUSE_CLOSED")
WoW.fire("AUCTION_HOUSE_SHOW")
check(LibAHTab:DoesIDExist("GlassHouse") and Tab.frame, "opening it again keeps the one tab (no error)")

-- Clicking the tab: LibAHTab clears Blizzard's display mode and shows our frame.
tabButton._scripts.OnClick(tabButton)
check(Tab.frame:IsVisible(), "clicking the tab shows its frame")
eq(ah.title, "Glass House", "  the window's title says Glass House")
check(tabButton._selected, "  its tab is selected")
check(not small:IsShown(), "  the small button is hidden while the tab shows")
eq(Tab.control:GetText(), "Full scan", "the tab's large button reads Full scan")

-- The summary: before any scan.
local s = Tab.Summary()
eq(s.when, "never", "before any scan the last full scan is never")
check(s.prices:find("0, from 0 scans (Horde, PvE)", 1, true), "  no prices, for this market: " .. tostring(s.prices))
eq(s.auctions, nil, "  no scan figures yet")
check(not Tab.rows.auctions.label:IsShown() and not Tab.rows.auctions.value:IsShown(), "  their rows hidden")
eq(Tab.rows.when.value:GetText(), "never", "  the drawn row says never")

-- A scan from the tab's button: both controls follow it, then the summary.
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
eq(small:GetText(), "Cancel", "  and so does the small one")
check(Tab.control.bar:IsShown(), "  its bar shows")
WoW.ah.live = true
WoW.fire("REPLICATE_ITEM_LIST_UPDATE")
local guard = 0
while Scan.Phase() ~= "saving" and guard < 50 do WoW.tick(); guard = guard + 1 end
eq(Scan.Phase(), "saving", "the scan reaches its save")
Scan.UpdateUI()
eq(Tab.rows.when.value:GetText(), "saving now", "  meanwhile the last full scan reads saving now, not its batch's time")
for _ = 1, 20 do WoW.tick() end
eq(Scan.Phase(), "idle", "read and saved")
Scan.UpdateUI()
check(not Tab.control:IsEnabled() and Tab.control:GetText() == Scan.Clock(Scan.WaitIn()),
    "  then the tab's button counts down, greyed")

s = Tab.Summary()
eq(s.when, "just now (" .. date("%H:%M", GetServerTime()) .. ")", "the summary: the last full scan, just now")
check(s.prices:find("from 1 scan (Horde, PvE)", 1, true), "  the prices saved, from one scan: " .. s.prices)
eq(s.auctions, "4", "  the auctions read")
eq(s.updated, "3 (3 new)", "  the prices updated")
eq(s.noLink, "1: they count for their item only", "  the gear without a link")
check(s.took:find(" s$"), "  how long it took")

-- What the frame shows: the drawn rows follow the summary once a scan is saved.
local function shown(key)
    local r = Tab.rows[key]
    return r.label:IsVisible() and r.value:IsVisible() and r.value:GetText()
end
eq(shown("auctions"), "4", "the tab shows the auctions read after the scan")
eq(shown("noLink"), s.noLink, "  and the gear row, since some came without a link")

-- The age moves while the tab stays open (Codex on #27).
WoW.epoch = WoW.epoch + 15 * 60
Scan.UpdateUI()
check(Tab.rows.when.value:GetText():find("^15 min ago"), "the last scan's age moves while the tab stays open: "
    .. Tab.rows.when.value:GetText())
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
check(small:IsShown(), "  and the small button shows again")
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
eq(s.when, "just now (" .. date("%H:%M", GetServerTime()) .. ")", "  the last full scan is the new batch")
check(s.prices:find("from 2 scans", 1, true), "  both scans' prices count: " .. s.prices)
eq(s.auctions, nil, "  the older scan's figures aren't shown as the new one's")
eq(s.updated, nil, "  nor its prices updated")

-- Every widget method the tab and LibAHTab called exists on Forever's build (dump 71309).
local recorded = Kit.checkMethods({ allow = {} })
check(recorded > 20, "the tab's method calls were recorded and checked: " .. tostring(recorded))

done("test_tab")
