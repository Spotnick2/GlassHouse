-- The vendor-sale guard (#15, docs/PLAN.md "Selling to a vendor below the
-- auction value", agreed with Codex): the tooltip line at a merchant, on its
-- own switch; the buyback page diffed on the frame after MERCHANT_UPDATE; the
-- notice of the sales worth more on the AH.
dofile("tests/wow_stubs.lua")
dofile("tests/harness.lua")

local CLOTH, SILK, SWORD, ORE = 2589, 4306, 15211, 2770
WoW.items[CLOTH] = { class = 7, stack = 20, sell = 13 }      -- 13c a vendor; 10s on the AH
WoW.items[SILK] = { class = 7, stack = 20, sell = 150 }      -- 1s 50c; 2s on the AH: under 1s more
WoW.items[SWORD] = { class = 2, stack = 1, sell = 5000 }     -- 50s; 3g on the AH
WoW.items[ORE] = { class = 7, stack = 20, sell = 25 }        -- no AH price
local WOOL = 2592
WoW.items[WOOL] = { class = 7, stack = 20, sell = 50 }       -- 50c; 10s on the AH

-- The buyback page (Blizzard_UIPanels_Game/Mainline/MerchantFrame.lua:547-561):
-- GetBuybackItemInfo(i) -> name, texture, price (paid for the stack), quantity,
-- numAvailable, isUsable, isBound; GetBuybackItemLink(i). 12 at most, oldest first.
WoW.buyback = {}
function GetNumBuybackItems() return #WoW.buyback end
function GetBuybackItemInfo(i)
    local e = WoW.buyback[i]
    if not e then return end
    local bound = e.bound == true
    if e.boundUnknown then bound = nil end      -- a row the client hasn't filled in yet
    return "Thing", 134, e.price, e.qty, -1, true, bound
end
function GetBuybackItemLink(i) local e = WoW.buyback[i]; if e and not e.loading then return e.link end end
local function entry(id, qty, bound, bonus)
    return { link = WoW.link(id, bonus), qty = qty, price = WoW.items[id].sell * qty, bound = bound == true }
end
local function sell(e)
    table.insert(WoW.buyback, e)
    if #WoW.buyback > 12 then table.remove(WoW.buyback, 1) end
end

-- Bag copies (ItemLocation, Blizzard_ObjectAPI/Mainline/ItemLocation.lua:60):
-- a GUID's location, its bag slot, whether it's bound.
WoW.guidLinks = {}
local copies = {}
local function copy(guid, id, opts)
    opts = opts or {}
    WoW.guidLinks[guid] = WoW.link(id, opts.bonus)
    local bound = opts.bound
    if bound == nil then bound = false end   -- the client's IsBound is a boolean
    copies[guid] = { bag = opts.bag ~= false, bound = bound }
end
C_Item.GetItemLocation = function(guid)
    local c = copies[guid]
    if not c then return nil end
    return { IsBagAndSlot = function() return c.bag end, bound = c.bound }
end
C_Item.IsBound = function(loc) return loc.bound end

local GH = loadAddon()
local Guards, Store = GH.Guards, GH.Store
local T = GetServerTime()
assert(Store.Begin("PvE:Horde", { [CLOTH] = 1000, [WOOL] = 1000, [SILK] = 200, [SWORD] = 30000, [Store.Key(SWORD, 12718)] = 2000 },
    { t = T - 3 * 3600, by = "Karuzo Morphisto", src = "me" })):Step(nil)

-- The rule: the lowest after the 5 % cut beats the vendor by 1s or more, per item.
eq(Guards.SaleWorth(CLOTH, 13), 950, "cloth: 9s 50c after the cut beats a vendor's 13c")
eq(Guards.SaleWorth(SILK, 90), 190, "  1s 90c after the cut against 90c: exactly 1s more, warned")
eq(Guards.SaleWorth(SILK, 91), nil, "  against 91c: under 1s more, not warned")
eq(Guards.SaleWorth(ORE, 25), nil, "  no AH price: nothing")
eq(Guards.SaleWorth(CLOTH, 0), nil, "  a vendor price of 0: nothing")
eq(Guards.SaleWorth(WoW.link(SWORD, { 12718 }), 5000), nil, "a variant: its own price (20s), under the vendor's 50s")
eq(Guards.SaleWorth(WoW.link(SWORD, { 12905 }), 5000), 28500, "  a variant never seen: its item's 3g")

-- The tooltip line, only at a merchant.
local tip = CreateFrame("GameTooltip", "SaleTip", UIParent, "GameTooltipTemplate")
local function hover(guid, id)
    tip:ClearLines()
    for _, fn in ipairs(WoW.tooltipPostCalls[Enum.TooltipDataType.Item]) do fn(tip, { id = id, guid = guid }) end
    local found
    for i, l in ipairs(tip._lines or {}) do if l:find("Worth more on the AH", 1, true) then found = l end end
    return found
end
copy("bag-cloth", CLOTH)
check(hover("bag-cloth", CLOTH) == nil, "away from a merchant: no line")
WoW.fire("MERCHANT_SHOW")
eq(hover("bag-cloth", CLOTH), "Worth more on the AH: " .. GH.Money(950) .. " each after the cut", "at a merchant: the line")
copy("bag-silk", SILK)
check(hover("bag-silk", SILK) == nil, "  silk, 1s 90c against 1s 50c: no line")
copy("bound-cloth", CLOTH, { bound = true })
check(hover("bound-cloth", CLOTH) == nil, "  a bound copy: no line")
copy("unknown-cloth", CLOTH, { bound = "?" })
check(hover("unknown-cloth", CLOTH) == nil, "  IsBound not plainly false: no line")
copy("worn-cloth", CLOTH, { bag = false })
check(hover("worn-cloth", CLOTH) == nil, "  not in a bag slot: no line")
check(hover(nil, CLOTH) == nil, "  no GUID (a link in chat): no line")
GH.db.settings.tooltip = false
eq(hover("bag-cloth", CLOTH) ~= nil, true, "the tooltip prices off: the line still shows (its own switch)")
GH.db.settings.tooltip = true
SlashCmdList.GLASSHOUSE("guard sale off")
check(hover("bag-cloth", CLOTH) == nil, "/gh guard sale off: no line")
SlashCmdList.GLASSHOUSE("guard sale on")
tip.IsForbidden = function() return true end
check(hover("bag-cloth", CLOTH) == nil, "a forbidden tooltip: nothing")
tip.IsForbidden = nil
WoW.fire("MERCHANT_CLOSED")
check(hover("bag-cloth", CLOTH) == nil, "the merchant closed: no line")

-- The buyback page.
local function E(id, qty) return entry(id, qty) end
local function names(list)
    local out = {}
    for _, e in ipairs(list) do out[#out + 1] = (e.link:match("item:(%d+)")) .. "x" .. e.qty end
    return table.concat(out, ",")
end
local A, B, X = E(CLOTH, 1), E(ORE, 2), E(SWORD, 1)
eq(names(Guards.NewSales({ A, B }, { A, B, X })), "15211x1", "one sale appended: it")
eq(names(Guards.NewSales({ A }, { A, B, X })), "2770x2,15211x1", "two before one read: both (Codex F1)")
eq(names(Guards.NewSales({ A, B, X }, { A, X })), "", "a buyback from the middle: none")
eq(names(Guards.NewSales({ A, B }, { B, X })), "15211x1", "the oldest dropped from a full page, one sale: it")
local full = { A }
for i = 2, 11 do full[i] = E(ORE, i) end
full[12] = E(CLOTH, 1)
local after = {}
for i = 1, 11 do after[i] = full[i] end
after[12] = X
eq(names(Guards.NewSales(full, after)), "15211x1", "[A, B..K, A], the last A bought back and X sold: only X (Codex F4)")
eq(names(Guards.NewSales({ A, B }, { B, A })), "2589x1", "A bought back and sold again: the new A")
eq(names(Guards.NewSales({}, { A })), "2589x1", "an empty page, one sale: it")
eq(names(Guards.NewSales({ A, B }, { A, B })), "", "no change: none")
local A2 = { link = A.link, qty = 2, price = A.price, bound = false }   -- the count alone differs
eq(names(Guards.NewSales({ A }, { A2 })), "2589x2", "A x1 bought back, A x2 sold: the x2 is new (the count tells them apart)")
local Apricier = { link = A.link, qty = 1, price = A.price + 1, bound = false }
eq(#Guards.NewSales({ A }, { Apricier }), 1, "  and so does the price paid")

-- A visit: the snapshot at the show, read on the frame after each update.
local notice = function() return Guards.sale.notice end
local function shown() return notice() ~= nil and notice():IsShown() end
WoW.buyback = { E(ORE, 1) }
WoW.fire("MERCHANT_SHOW")
sell(entry(CLOTH, 5))
WoW.fire("MERCHANT_UPDATE")
check(not shown(), "the update itself reads nothing (Blizzard's page reads on its next frame)")
WoW.tick(0.02)
check(shown(), "the next frame: cloth sold below the AH, the notice")
local text = notice().text:GetText()
eq(text, "Sold " .. WoW.link(CLOTH) .. " x5 for " .. GH.Money(65) .. "; the AH pays " .. GH.Money(4750)
    .. " after the cut (seen 3 h ago).\nCheck the merchant's Buyback tab.", "  what was sold, for what, and the AH's figure")
eq(notice():GetParent(), UIParent, "  a frame of ours")
WoW.tick(0.02)
eq(#Guards.sale.sold, 1, "  read once")
notice().close._scripts.OnClick(notice().close)
check(not shown(), "its close button hides it")
sell(entry(SILK, 1))
sell(entry(ORE, 3))
WoW.fire("MERCHANT_UPDATE")
WoW.tick(0.02)
check(not shown(), "silk (under 1s more) and ore (no price): no notice")
sell(entry(SWORD, 1))
sell(entry(CLOTH, 2))
WoW.fire("MERCHANT_UPDATE")
WoW.tick(0.02)
text = notice().text:GetText()
check(shown() and text:find("x5", 1, true) and text:find(WoW.link(SWORD) .. " x1", 1, true)
    and text:find(WoW.link(CLOTH) .. " x2", 1, true), "a burst of two before one read: both join the visit's list")
local bound = entry(CLOTH, 1, true)
sell(bound)
WoW.fire("MERCHANT_UPDATE")
WoW.tick(0.02)
eq(#Guards.sale.sold, 3, "a bound entry: never listed")
for _ = 1, 4 do sell(entry(SWORD, 1)) end
WoW.fire("MERCHANT_UPDATE")
WoW.tick(0.02)
text = notice().text:GetText()
check(select(2, text:gsub("\nSold", "")) == 4 and text:find("\nand 2 more.\nCheck", 1, true), "seven sales: five listed, and 2 more")
table.remove(WoW.buyback, 3)       -- one bought back
WoW.fire("MERCHANT_UPDATE")
WoW.tick(0.02)
eq(#Guards.sale.sold, 7, "a buyback: nothing added")
SlashCmdList.GLASSHOUSE("guard sale off")
sell(entry(CLOTH, 4))
WoW.fire("MERCHANT_UPDATE")
WoW.tick(0.02)
eq(#Guards.sale.sold, 7, "/gh guard sale off: nothing added")
SlashCmdList.GLASSHOUSE("guard sale on")
sell(entry(CLOTH, 6))
WoW.fire("MERCHANT_UPDATE")
WoW.tick(0.02)
eq(#Guards.sale.sold, 8, "  on again: only the sale after it")
WoW.fire("MERCHANT_CLOSED")
check(not shown() and #Guards.sale.sold == 0, "the merchant closed: the notice gone, the list forgotten")
sell(entry(CLOTH, 7))
WoW.fire("MERCHANT_UPDATE")
WoW.tick(0.02)
check(not shown(), "an update with no merchant open: nothing")

-- A page unreadable at the show: the first readable one is the snapshot, never all new.
local realCount = GetNumBuybackItems
GetNumBuybackItems = function() error("not yet") end
WoW.fire("MERCHANT_SHOW")
GetNumBuybackItems = realCount
WoW.fire("MERCHANT_UPDATE")
WoW.tick(0.02)
check(not shown(), "the page unreadable at the show: the next read is the snapshot, nothing listed")
sell(entry(CLOTH, 8))
WoW.fire("MERCHANT_UPDATE")
WoW.tick(0.02)
check(shown() and #Guards.sale.sold == 1, "  then a sale: listed")
-- The page gives what the stack sold for: per item, it's divided by the count.
sell(entry(WOOL, 20))
WoW.fire("MERCHANT_UPDATE")
WoW.tick(0.02)
eq(#Guards.sale.sold, 2, "wool x20 for 10s: 50c each against 9s 50c after the cut, listed")
WoW.fire("MERCHANT_CLOSED")

-- A row still loading at the show (its link missing) makes the page unreadable:
-- once it loads, the earlier visits' rows aren't new (Codex on #32).
WoW.buyback = { entry(CLOTH, 1), entry(SWORD, 1), entry(CLOTH, 3) }
WoW.buyback[1].loading = true
eq(Guards.ReadPage(), nil, "a row without its link: the page is unreadable")
WoW.buyback[1].loading, WoW.buyback[2].boundUnknown = nil, true
eq(Guards.ReadPage(), nil, "  a row without its bound flag: unreadable too")
WoW.buyback[1].loading, WoW.buyback[2].boundUnknown = true, nil
WoW.fire("MERCHANT_SHOW")
check(Guards.sale.page == nil, "  no snapshot at the show")
WoW.buyback[1].loading = nil
WoW.fire("MERCHANT_UPDATE")
WoW.tick(0.02)
check(not shown() and #Guards.sale.sold == 0, "  the link loads, nothing sold: nothing listed")
sell(entry(CLOTH, 4))
WoW.fire("MERCHANT_UPDATE")
WoW.tick(0.02)
eq(#Guards.sale.sold, 1, "  then a sale: only it")
WoW.buyback[2].loading = true
sell(entry(CLOTH, 5))
WoW.fire("MERCHANT_UPDATE")
WoW.tick(0.02)
eq(#Guards.sale.sold, 1, "  a read with a row loading: skipped, the snapshot kept")
WoW.buyback[2].loading = nil
WoW.fire("MERCHANT_UPDATE")
WoW.tick(0.02)
eq(#Guards.sale.sold, 2, "  the next full read: the sale it missed, once")
WoW.fire("MERCHANT_CLOSED")

-- Every widget method called exists on Forever's build.
local recorded = Kit.checkMethods({ allow = {} })
check(recorded > 10, "the method calls were recorded and checked: " .. tostring(recorded))

done("test_sale")
