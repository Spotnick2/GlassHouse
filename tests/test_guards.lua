-- The auction house guards (#15, docs/PLAN.md "Guards"): the Post cover below
-- the vendor price, acknowledged per item, quantity and price, the figures
-- line that stays; the warning on Blizzard's buy dialog and buyout popup over
-- ratio x the market; each guard's switch; hooks only, never a replacement.
dofile("tests/wow_stubs.lua")
dofile("tests/harness.lua")

local CLOTH, SWORD, SILK, ORE = 2589, 15211, 4306, 2770
WoW.items[CLOTH] = { class = 7, stack = 20, sell = 120 }
WoW.items[SWORD] = { class = 2, stack = 1, sell = 5000 }
WoW.items[SILK] = { class = 7, stack = 20, sell = 0 }      -- can't be sold to a vendor
WoW.items[ORE] = { class = 7, stack = 20, sell = 50 }      -- no market value

-- Blizzard's frames, as much as the guards read (Blizzard_AuctionHouseUI/Shared,
-- build 71346): the two sell frames' getters (SellFrame.lua:411, 439;
-- CommoditiesSellFrame.lua:73; ItemSellFrame.lua:443, bid then buyout, per
-- item), their PostButton (SellFrame.xml:259, frameLevel 350) and
-- UpdatePostButtonState (SellFrame.lua:465); the commodity frame's SetItem
-- (:153); BuyDialog:SetItemID (BuyDialog.lua:241) before its Show
-- (Frame.lua:844-846); StartItemBuyout (Frame.lua:859) then the BUYOUT_AUCTION
-- popup with data { auctionID, buyout }; the item list's GetSelectedEntry
-- (ItemList.lua:229).
local ah = WoW.auctionHouse()
local function location(itemID, link)
    return { itemID = itemID, link = link, IsValid = function() return true end }
end
C_Item.GetItemID = function(loc) return loc.itemID end
C_Item.GetItemLink = function(loc) return loc.link end

local function sellFrame(key, commodity)
    local sf = CreateFrame("Frame", nil, ah)
    sf.PostButton = CreateFrame("Button", nil, sf)
    sf.PostButton:SetSize(194, 22)
    sf.PostButton:SetFrameLevel(350)
    sf.state = { qty = 1 }
    function sf:GetItem() return self.state.item end
    function sf:GetQuantity() return self.state.qty end
    if commodity then
        function sf:GetUnitPrice() return self.state.unit end
    else
        function sf:GetPrice() return self.state.bid, self.state.buyout end
    end
    function sf:UpdatePostButtonState() self.updates = (self.updates or 0) + 1 end
    function sf:SetItem(loc) self.state.item = loc end
    sf:Hide()
    ah[key] = sf
    return sf
end
local itemSell, commSell = sellFrame("ItemSellFrame", false), sellFrame("CommoditiesSellFrame", true)

local dialog = CreateFrame("Frame", nil, ah)
dialog:SetFrameStrata("DIALOG")
function dialog:SetItemID(itemID, quantity, unitPrice, totalPrice) self.itemID = itemID end
dialog:Hide()
ah.BuyDialog = dialog
function ah:StartCommoditiesPurchase(itemID, quantity, unitPrice, totalPrice)
    self.BuyDialog:SetItemID(itemID, quantity, unitPrice, totalPrice)
    self.BuyDialog:Show()
end

local popup = CreateFrame("Frame", nil, UIParent)
popup:SetFrameStrata("DIALOG")
popup:Hide()
function StaticPopup_FindVisible(which)
    if which == popup.which and popup:IsShown() then return popup end
end
function ah:StartItemBuyout(auctionID, buyout)
    popup.which, popup.data = "BUYOUT_AUCTION", { auctionID = auctionID, buyout = buyout }
    popup:Show()
end
ah.ItemBuyFrame = CreateFrame("Frame", nil, ah)
ah.ItemBuyFrame.ItemList = { GetSelectedEntry = function() return WoW.selectedRow end }
WoW.auctions = {}
C_AuctionHouse.GetAuctionInfoByID = function(id) return WoW.auctions[id] end

local GH = loadAddon()
local Guards, Store = GH.Guards, GH.Store

-- Prices: cloth 10s lowest and market, the sword 30s; the ore without stats.
local T = GetServerTime()
local c = assert(Store.Begin("PvE:Horde", { [CLOTH] = 1000, [SWORD] = 3000, [ORE] = 400 },
    { t = T - 3 * 3600, by = "Karuzo Morphisto", src = "me" },
    function(key, copper) if key ~= ORE then return Store.PackStats(copper, copper, 100, 10) end end))
c:Step(nil)
eq(GH.API.GetMarket(CLOTH), 1000, "the cloth's market value is 10s")

-- At Orgrimmar's auctioneer: a faction house, the 5 % cut.
WoW.npcAt(8673)
WoW.fire("AUCTION_HOUSE_SHOW")
check(WoW.hooked[itemSell].UpdatePostButtonState == 1 and WoW.hooked[commSell].UpdatePostButtonState == 1,
    "the sell frames' Post state is post-hooked (hooksecurefunc), once")
check(WoW.hooked[commSell].SetItem == 1 and WoW.hooked[ah].StartItemBuyout == 1 and WoW.hooked[dialog].SetItemID == 1,
    "  and the commodity SetItem, StartItemBuyout and BuyDialog:SetItemID")
WoW.fire("AUCTION_HOUSE_CLOSED")
WoW.fire("AUCTION_HOUSE_SHOW")
eq(WoW.hooked[itemSell].UpdatePostButtonState, 1, "  a second auction house window hooks nothing again")

--------------------------------------------------------------------------------
-- Posting below the vendor price.
--------------------------------------------------------------------------------

local post = Guards.post
local function coverShown() return post.cover ~= nil and post.cover:IsShown() end
local function lineShown() return post.line ~= nil and post.line:IsShown() end
-- A change on the sell frame, as Blizzard's UpdatePostState makes one (false: cleared).
local function set(sf, fields)
    for k, v in pairs(fields) do
        if v == false then sf.state[k] = nil else sf.state[k] = v end
    end
    sf:UpdatePostButtonState()
end

commSell:Show()
set(commSell, {})
check(not coverShown() and not lineShown(), "no item on the sell frame: nothing")
-- A vendor pays 1s 20c; 1s 26c a unit sells for 1s 19c after the 5 % cut.
set(commSell, { item = location(CLOTH, WoW.link(CLOTH)), qty = 20, unit = 126 })
check(coverShown(), "posting cloth at 1s 26c: a vendor pays 1s 20c, more than 1s 19c after the cut: the cover")
eq(post.cover:GetText(), "|cffff4d4dBelow vendor|r", "  it reads Below vendor, in red")
eq(select(2, post.cover:GetPoint(1)), commSell.PostButton, "  over the Post button")
check(post.cover:GetFrameLevel() == 351 and post.cover:GetFrameStrata() == commSell.PostButton:GetFrameStrata(),
    "  in its strata, one level above it (under Blizzard's overlays at 1000 and 1500)")
eq(post.cover:GetParent(), UIParent, "  a frame of ours, parented to UIParent")
check(lineShown() and post.line.text:GetText() == "A vendor pays " .. GH.Money(120) .. "; this sells for "
    .. GH.Money(119) .. " after the cut", "  the figures under it")
eq(select(2, post.line:GetPoint(1)), commSell.PostButton, "  anchored to the Post button")
check(not post.line:IsMouseEnabled(), "  the line takes no clicks")
set(commSell, { unit = 127 })
check(not coverShown() and not lineShown(), "at 1s 27c (1s 20c after the cut, the vendor's price): no cover")
set(commSell, { unit = 126 })
check(coverShown(), "back to 1s 26c: the cover again")

-- A click acknowledges these values; any change asks again.
post.cover._scripts.OnClick(post.cover)
check(not coverShown() and lineShown(), "a click hides the cover; the figures stay (gamepad clicks Post directly)")
set(commSell, {})
check(not coverShown() and lineShown(), "  the same values re-checked: still acknowledged, the figures still there")
set(commSell, { qty = 19 })
check(coverShown(), "  another quantity: asked again")
post.cover._scripts.OnClick(post.cover)
set(commSell, { unit = 125 })
check(coverShown(), "  another price: asked again")
post.cover._scripts.OnClick(post.cover)
commSell:SetItem(location(CLOTH, WoW.link(CLOTH, { 12718 })))
check(coverShown(), "  another item (the commodity SetItem hook): asked again")
post.cover._scripts.OnClick(post.cover)
WoW.fire("AUCTION_HOUSE_AUCTION_CREATED", 9001)
check(coverShown(), "  posted (AUCTION_HOUSE_AUCTION_CREATED): the next post asks again")
post.cover._scripts.OnClick(post.cover)
WoW.fire("AUCTION_MULTISELL_START", 3)
check(coverShown(), "  a multisell started: asked again")
post.cover._scripts.OnClick(post.cover)
commSell:Hide()
WoW.tick(0.2)
check(not coverShown() and not lineShown(), "the sell frame hidden: the poll hides both")
commSell:Show()
WoW.tick(0.2)
check(coverShown(), "  shown again with the same values: asked again")

-- Hovering the cover explains it.
post.cover._scripts.OnEnter(post.cover)
check(table.concat(GameTooltip._lines or {}, " "):find("Click to acknowledge, then Post", 1, true), "hovering the cover explains it")
post.cover._scripts.OnLeave(post.cover)

-- A vendor that won't buy it, or no price yet: nothing.
set(commSell, { item = location(SILK, WoW.link(SILK)), unit = 1 })
check(not coverShown(), "an item a vendor won't buy (sell price 0): no cover")
set(commSell, { item = location(CLOTH, WoW.link(CLOTH)), unit = 0 })
check(not coverShown(), "no unit price yet: no cover")
set(commSell, { item = false, unit = 100 })
commSell:Hide()

-- An item: the bid when there is one (a 1s bid under a 50s buyout can sell for 1s).
itemSell:Show()
set(itemSell, { item = location(SWORD, WoW.link(SWORD)), qty = 1, bid = 100, buyout = 500000 })
check(coverShown() and post.line.text:GetText():find(GH.Money(5000), 1, true), "an item with a bid under the vendor's 50s: the cover")
eq(select(2, post.cover:GetPoint(1)), itemSell.PostButton, "  over the item sell frame's Post")
set(itemSell, { bid = false })
check(not coverShown(), "  without the bid, its 50g buyout: no cover")
set(itemSell, { buyout = 5200 })
check(coverShown(), "  a 52s buyout, 49s 40c after the cut: the cover")

-- An item posts its bid and its buyout: a change to the buyout alone asks
-- again, though the bid is the threshold (Codex on #32).
set(itemSell, { bid = 1000, buyout = 10000 })
check(coverShown(), "a 10s bid, 1g buyout, against a 50s vendor: the cover")
post.cover._scripts.OnClick(post.cover)
set(itemSell, { buyout = 2000 })
check(coverShown(), "  acknowledged, then the buyout lowered to 20s, the bid kept: asked again")
post.cover._scripts.OnClick(post.cover)
set(itemSell, { bid = false, buyout = 5200 })

-- Elsewhere than a faction house the cut is 15 %: 56s sells for 47s 60c.
set(itemSell, { buyout = 5600 })
check(not coverShown(), "56s at a faction house (53s 20c after 5 %): no cover")
WoW.fire("AUCTION_HOUSE_CLOSED")
WoW.npcAt(2622)         -- Booty Bay's auctioneer: not a faction house
WoW.fire("AUCTION_HOUSE_SHOW")
eq(Guards.Cut(), 0.15, "at a goblin house the cut is 15 %")
itemSell:Show()
set(itemSell, { item = location(SWORD, WoW.link(SWORD)), qty = 1, buyout = 5600 })
check(coverShown(), "  56s there: 47s 60c after the cut, the cover")
WoW.fire("AUCTION_HOUSE_CLOSED")
check(not coverShown() and not lineShown() and post.ack == nil, "the auction house closed: all hidden, nothing acknowledged")

-- The switch.
WoW.npcAt(8673)
WoW.fire("AUCTION_HOUSE_SHOW")
itemSell:Show()
set(itemSell, { item = location(SWORD, WoW.link(SWORD)), qty = 1, buyout = 5200 })
check(coverShown(), "the vendor guard on: the cover")
SlashCmdList.GLASSHOUSE("guard vendor off")
check(not coverShown() and not lineShown(), "  /gh guard vendor off: gone at once")
set(itemSell, {})
check(not coverShown(), "  and stays off")
SlashCmdList.GLASSHOUSE("guard vendor on")
check(coverShown(), "  on again: back")
set(itemSell, { item = false })
itemSell:Hide()

-- Nothing of Blizzard's is replaced: the Post button has no script of ours,
-- and the hooked methods still run Blizzard's.
check(not (itemSell.PostButton._scripts and itemSell.PostButton._scripts.OnClick), "Blizzard's Post button has no script of ours")
local before = itemSell.updates
itemSell:UpdatePostButtonState()
eq(itemSell.updates, before + 1, "  the hooked method still runs Blizzard's first")

--------------------------------------------------------------------------------
-- Buying over the market value.
--------------------------------------------------------------------------------

local buy = Guards.buy
local function warned() return buy.warning ~= nil and buy.warning:IsShown() end
local function warning() return buy.warning.text:GetText() end
-- Blizzard's Buy: SetItemID, then the dialog shows; the poll sees it within a frame or two.
local function purchase(...)
    ah:StartCommoditiesPurchase(...)
    WoW.tick(0.2)
end

-- A commodity: the dialog's preview, then each quote.
purchase(CLOTH, 10, 2500, 25000)
check(warned(), "buying cloth at 25s each, over 2x its 10s market: the warning")
eq(warning(), "Over 2x the market: " .. GH.Money(2500) .. " each, market " .. GH.Money(1000) .. " (3 h ago)",
    "  with the price, the market and its age")
eq(select(2, buy.warning:GetPoint(1)), dialog, "  under the buy dialog")
check(buy.warning:GetFrameStrata() == "DIALOG" and buy.warning:GetFrameLevel() > dialog:GetFrameLevel(),
    "  in its strata, above it")
check(not buy.warning:IsMouseEnabled(), "  taking no clicks: Blizzard's Buy Now confirms")
WoW.fire("COMMODITY_PRICE_UPDATED", 1500, 15000)
check(not warned(), "the quote falls to 15s each: the warning goes")
WoW.fire("COMMODITY_PRICE_UPDATED", 2100, 21000)
check(warned() and warning():find(GH.Money(2100), 1, true), "  rises to 21s: back, with the quote")
dialog:Hide()
WoW.tick(0.2)
check(not warned() and buy.commodity == nil, "the dialog closed: gone, the purchase forgotten")
WoW.fire("COMMODITY_PRICE_UPDATED", 9000, 90000)
check(not warned(), "  a quote after it: nothing")
purchase(CLOTH, 10, 2000, 20000)
check(not warned(), "exactly 2x the market: no warning")
dialog:Hide()
WoW.tick(0.2)
purchase(ORE, 5, 50000, 250000)
check(not warned(), "an item with no market value: no warning")
dialog:Hide()
WoW.tick(0.2)

-- The ratio.
SlashCmdList.GLASSHOUSE("guard ratio 3")
purchase(CLOTH, 10, 2500, 25000)
check(not warned(), "at 3x, 25s for a 10s market: no warning")
WoW.fire("COMMODITY_PRICE_UPDATED", 3100, 31000)
check(warned() and warning():find("Over 3x the market", 1, true), "  31s: Over 3x")
SlashCmdList.GLASSHOUSE("guard ratio 1.5")
check(warned() and warning():find("Over 1.5x the market", 1, true), "  1.5x: says 1.5x")
SlashCmdList.GLASSHOUSE("guard ratio 2")
SlashCmdList.GLASSHOUSE("guard overpay off")
check(not warned(), "/gh guard overpay off: gone at once")
SlashCmdList.GLASSHOUSE("guard overpay on")
check(warned(), "  on again: back")
dialog:Hide()
WoW.tick(0.2)

-- An item's buyout: the popup for our auction, the quantity from the selected row.
WoW.auctions[77] = { itemKey = { itemID = SWORD }, itemLink = WoW.link(SWORD) }
WoW.selectedRow = { auctionID = 77, quantity = 1 }
ah:StartItemBuyout(77, 9000)
check(warned(), "a 90s buyout of a sword whose market is 30s: the warning")
eq(select(2, buy.warning:GetPoint(1)), popup, "  under Blizzard's buyout popup")
popup:Hide()
WoW.tick(0.2)
check(not warned(), "  the popup closed: gone")
WoW.selectedRow = { auctionID = 77, quantity = 3 }
ah:StartItemBuyout(77, 9000)
check(not warned(), "three in the auction, 30s each: no warning")
popup:Hide()
WoW.selectedRow = { auctionID = 76, quantity = 1 }
ah:StartItemBuyout(77, 9000)
check(not warned(), "the selected row is another auction (the Bids tab): no warning")
popup:Hide()
WoW.selectedRow = { auctionID = 77, quantity = 1 }
WoW.auctions[77].itemLink = WoW.link(SWORD, { 12718 })
ah:StartItemBuyout(77, 9000)
check(not warned(), "a variant (\"of the Bear\"): no warning, the market mixes them")
popup:Hide()
WoW.auctions[77].itemLink = nil
ah:StartItemBuyout(77, 9000)
check(not warned(), "a weapon without a link: no warning")
popup:Hide()
WoW.auctions[78] = { itemKey = { itemID = CLOTH } }
WoW.selectedRow = { auctionID = 78, quantity = 1 }
ah:StartItemBuyout(78, 5000)
check(warned(), "cloth without a link (not armor or a weapon): priced by its item")
popup:Hide()
WoW.tick(0.2)
ah:StartItemBuyout(79, 9000)
check(not warned(), "an auction GetAuctionInfoByID doesn't know: no warning")
popup:Hide()
WoW.selectedRow = { auctionID = 78, quantity = 1 }
ah:StartItemBuyout(78, 5000)
popup.data = { auctionID = 12 }
WoW.tick(0.2)
check(not warned(), "the visible popup is for another auction: no warning")
popup:Hide()

-- Auctionator's own confirmations (359, Source_ModernAH): its buy frames are
-- globals made in its AH frame's OnShow, late while the window is scaled under
-- 0.5 (Core/Mixin.lua:60-80, 115-130); its commodity dialogs' SetDetails
-- (Commodity/Mixins/Dialogs.lua:34, 61) show them; its item dialog's
-- ReceiveEvent keeps the auction and shows once the item loads (Item/Mixins/Dialog.lua:14-33).
check(not Guards.hooked.atrCommodity and not Guards.hooked.atrItem, "no Auctionator frames yet: nothing hooked, no error")
local function atrDialog(parent)
    local d = CreateFrame("Frame", nil, parent)
    d:SetFrameStrata("DIALOG")
    d:Hide()
    return d
end
local atrComm = CreateFrame("Frame", "AuctionatorBuyCommodityFrame", UIParent)
atrComm.FinalConfirmationDialog = atrDialog(atrComm)
atrComm.QuantityCheckConfirmationDialog = atrDialog(atrComm)
for _, d in ipairs({ atrComm.FinalConfirmationDialog, atrComm.QuantityCheckConfirmationDialog }) do
    function d:SetDetails(details) self.itemID, self.quantity = details.itemID, details.quantity; self:Show() end
end
local atrItem = CreateFrame("Frame", "AuctionatorBuyItemFrame", UIParent)
atrItem.BuyDialog = atrDialog(atrItem)
function atrItem.BuyDialog:ReceiveEvent(_, rowData) self.price, self.auctionID = rowData.price, rowData.auctionID end
WoW.tick(0.2)
check(Guards.hooked.atrCommodity and Guards.hooked.atrItem, "made after the AH opened: hooked at the next check")
eq(WoW.hooked[atrComm.FinalConfirmationDialog].SetDetails, 1, "  both commodity dialogs' SetDetails, once")
eq(WoW.hooked[atrComm.QuantityCheckConfirmationDialog].SetDetails, 1, "  (the quantity check one too)")
eq(WoW.hooked[atrItem.BuyDialog].ReceiveEvent, 1, "  the item dialog's ReceiveEvent, once")
WoW.tick(0.2)
eq(WoW.hooked[atrItem.BuyDialog].ReceiveEvent, 1, "  never twice")

local final = atrComm.FinalConfirmationDialog
final:SetDetails({ itemID = CLOTH, quantity = 10, total = 25000, unitPrice = 2600, prefix = "" })
check(warned() and warning():find(GH.Money(2500) .. " each", 1, true), "Auctionator's final confirmation, 25s each: the warning, total / quantity")
eq(select(2, buy.warning:GetPoint(1)), final, "  under its dialog")
check(not buy.warning:IsMouseEnabled(), "  taking no clicks: Auctionator's button confirms")
final:Hide()
WoW.tick(0.2)
check(not warned() and Guards.atr.commodity == nil, "  its dialog closed: gone")
local qcheck = atrComm.QuantityCheckConfirmationDialog
qcheck:SetDetails({ itemID = CLOTH, quantity = 4, total = 4000, unitPrice = 1000, prefix = "" })
check(not warned(), "the quantity check dialog at 10s each: no warning")
qcheck:Hide()
qcheck:SetDetails({ itemID = CLOTH, quantity = 4, total = 12000, unitPrice = 3000, prefix = "" })
check(warned() and select(2, buy.warning:GetPoint(1)) == qcheck, "  at 30s each: the warning under it")
qcheck:Hide()
WoW.tick(0.2)

local idlg = atrItem.BuyDialog
idlg:ReceiveEvent("buy show item confirmation", { auctionID = 501, price = 9000, itemLink = WoW.link(SWORD) })
check(not warned(), "Auctionator's item dialog before it shows (the item loading): nothing yet")
idlg:Show()
WoW.tick(0.2)
check(warned() and warning():find(GH.Money(9000) .. " each", 1, true), "  shown: 90s for a 30s sword, the warning")
eq(select(2, buy.warning:GetPoint(1)), idlg, "  under its dialog")
idlg:Hide()
WoW.tick(0.2)
check(not warned() and Guards.atr.item == nil, "  closed: gone")
idlg:ReceiveEvent("buy show item confirmation", { auctionID = 502, price = 9000, itemLink = WoW.link(SWORD, { 12718 }) })
idlg:Show()
WoW.tick(0.2)
check(not warned(), "a variant in Auctionator: no warning")
idlg:Hide()
WoW.tick(0.2)
idlg:ReceiveEvent("buy show item confirmation", { auctionID = 503, price = 9000, itemLink = WoW.link(SWORD) })
idlg:Show()
idlg.auctionID = 504                       -- the dialog moved on to another auction
WoW.tick(0.2)
check(not warned(), "the dialog holds another auction than the one received: no warning")
idlg:Hide()
WoW.tick(0.2)
idlg:ReceiveEvent("buy show item confirmation", { auctionID = 505, price = 6000, itemLink = WoW.link(SWORD) })
idlg:Show()
WoW.tick(0.2)
check(not warned(), "  60s, exactly 2x: no warning (the price is never divided)")
idlg:Hide()
WoW.tick(0.2)
final:SetDetails({ itemID = CLOTH, quantity = 10, total = 25000 })
SlashCmdList.GLASSHOUSE("guard overpay off")
check(not warned(), "the overpay guard off: none in Auctionator either")
SlashCmdList.GLASSHOUSE("guard overpay on")
final:Hide()
WoW.tick(0.2)

-- Not at a faction house: another market.
WoW.fire("AUCTION_HOUSE_CLOSED")
WoW.npcAt(2622)
WoW.fire("AUCTION_HOUSE_SHOW")
purchase(CLOTH, 10, 2500, 25000)
check(not warned(), "at a goblin house: no warning (its prices are another market)")
final:SetDetails({ itemID = CLOTH, quantity = 10, total = 25000 })
idlg:ReceiveEvent("buy show item confirmation", { auctionID = 506, price = 9000, itemLink = WoW.link(SWORD) })
check(not warned(), "  nor in Auctionator's dialogs")
check(Guards.atr.commodity and Guards.atr.item, "  their purchases pending")
WoW.fire("AUCTION_HOUSE_CLOSED")
check(buy.commodity == nil and buy.item == nil and not warned(), "closed: everything forgotten")
check(Guards.atr.commodity == nil and Guards.atr.item == nil, "  Auctionator's pending purchases too")

-- Every widget method the guards called exists on Forever's build.
local recorded = Kit.checkMethods({ allow = {} })
check(recorded > 10, "the guards' method calls were recorded and checked: " .. tostring(recorded))

done("test_guards")
