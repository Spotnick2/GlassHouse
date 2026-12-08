-- Every widget method the addon calls must exist on this client.
--
-- The stub answers any method call, so a call to a method Forever lacks would
-- otherwise pass silently. This exercises the addon, then Kit.checkMethods
-- checks each recorded "Type:Method" pair against the pinned build's widget
-- methods. It fails, never skips, when the data is missing or nothing was
-- recorded.
dofile("tests/wow_stubs.lua")
dofile("tests/harness.lua")

AuctionHouseFrame = CreateFrame("Frame", "AuctionHouseFrame", UIParent)
AuctionHouseFrame.MoneyFrameBorder = CreateFrame("Frame", nil, AuctionHouseFrame)
WoW.items[2589] = { class = 7, stack = 20 }
WoW.ah.rows = { { id = 2589, count = 20, buyout = 2000, link = WoW.link(2589) } }

loadAddon()
WoW.fireAllRegistered()
WoW.tick()
for _, cmd in ipairs({ "", "version", "help", "status", "price 2589", "tooltip", "tooltip" }) do
    newChat()
    SlashCmdList.GLASSHOUSE(cmd)
    check(#newChat() >= 1, "/gh " .. cmd .. " answers in chat")
end

-- A full scan through the button, then a tooltip with its price.
WoW.fire("AUCTION_HOUSE_SHOW")
local button
for _, w in ipairs(WoW.frames) do
    if w._type == "Button" and w._parent == AuctionHouseFrame then button = w end
end
check(button, "the Full scan button is on the auction house")
eq(select(2, button:GetPoint(1)), AuctionHouseFrame.MoneyFrameBorder, "  right of the gold")
button._scripts.OnEnter(button)
button._scripts.OnLeave(button)
eq(button:GetText(), "Full scan", "the button reads Full scan")
button._scripts.OnClick(button)
eq(button:GetText(), "Cancel", "  then Cancel while it fetches")
check(button.bar:IsShown() and not button.status:IsShown(), "  with the progress bar in the status line's place")
check(button:GetFrameLevel() > AuctionHouseFrame:GetFrameLevel(), "  above the auction house's own frames")
WoW.ah.live = true
WoW.fire("REPLICATE_ITEM_LIST_UPDATE")
for _ = 1, 10 do WoW.tick() end
WoW.advance(2)
local tip = CreateFrame("GameTooltip", nil, UIParent)
WoW.shift = true
for _, fn in ipairs(WoW.tooltipPostCalls[Enum.TooltipDataType.Item]) do fn(tip, { id = 2589 }) end
WoW.shift = false
check(tip:NumLines() >= 2, "the tooltip got its price and its stack")
WoW.fire("AUCTION_HOUSE_CLOSED")

-- Right after: grey, the countdown on the button, the last scan in its tooltip.
WoW.fire("AUCTION_HOUSE_SHOW")
GlassHouse.Scan.UpdateUI()
local left = GlassHouse.Scan.WaitIn()
check(left > 14 * 60 and button:GetText() == GlassHouse.Scan.Clock(left), "after a scan the button shows the countdown")
check(not button:IsEnabled(), "  greyed out")
button._scripts.OnEnter(button)
local function tipHas(left, right)
    for i, l in ipairs(GameTooltip._lines or {}) do
        if l == left and (right == nil or (GameTooltip._linesRight[i] or ""):find(right, 1, true)) then return true end
    end
    return false
end
check(GameTooltip:GetOwner() == button and tipHas("Last full scan", "just now"), "  its tooltip says when the last scan was")
check(tipHas("Next scan available", "in " .. GlassHouse.Scan.Clock(left)), "  and when the next can be")
WoW.advance(61)
GameTooltip:Show()
GlassHouse.Scan.UpdateUI()
local later = GlassHouse.Scan.Clock(left - 61)
check(tipHas("Next scan available", "in " .. later) and button:GetText() == later, "  both count down while shown")
button._scripts.OnLeave(button)
WoW.epoch = WoW.epoch + 15 * 60
GlassHouse.Scan.UpdateUI()
check(button:GetText() == "Full scan" and button:IsEnabled(), "15 minutes later it's Full scan again")

-- A late answer to a cancelled wait starts the 15 minutes but saves nothing:
-- the tooltip keeps the last saved scan (Codex on #17).
WoW.ah.live = false
button._scripts.OnClick(button)
WoW.advance(5)
button._scripts.OnClick(button)                 -- Cancel
WoW.ah.live = true
WoW.fire("REPLICATE_ITEM_LIST_UPDATE")
check(GlassHouse.Scan.ReadyIn() > 14 * 60, "a late answer starts the 15 minutes")
button._scripts.OnEnter(button)
check(tipHas("Last full scan", "min ago") and not tipHas("Last full scan", "just now"), "  but the tooltip keeps the last saved scan")
button._scripts.OnLeave(button)
WoW.advance(91)
WoW.fire("AUCTION_HOUSE_CLOSED")

local recorded = Kit.checkMethods({ allow = {} })
-- What loading plus the exercise records today, rounded down: the exercise
-- can't quietly shrink. It grows with each milestone's windows.
check(recorded >= 15, "the exercise reached the addon (" .. recorded .. " recorded)")
done("test_methods")