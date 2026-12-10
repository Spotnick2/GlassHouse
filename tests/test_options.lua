-- The options page (Options -> AddOns -> Glass House): registered at login,
-- built when first shown, the switches writing the settings (only changes
-- kept), the stack dropdown, the craft switch greyed without LibForeverRecipes
-- r5, the master switch greying the rest, the preview drawn by Tooltip.Render,
-- the left column in a scroll frame, and /gh options.
dofile("tests/wow_stubs.lua")
dofile("tests/harness.lua")

local GH = loadAddon()
local Options = GH.Options

check(WoW.addonCategory and WoW.addonCategory.name == "Glass House", "the page is registered under AddOns at login")
check(Options.panel and not Options.page, "  and not built until shown")

check(not Options.panel:IsShown(), "  and hidden until Settings shows it")

-- The first visit comes from another addon's canvas page: the canvas is
-- already visible, and DisplayLayout reparents the frame into it, then shows
-- it (Blizzard_SettingsPanel.lua:948-962). OnShow must still run.
local canvas = CreateFrame("Frame", nil, UIParent)
check(canvas:IsVisible(), "the settings canvas is already visible")
Options.panel:SetParent(canvas)
Options.panel:ClearAllPoints()
Options.panel:SetAllPoints(canvas)
Options.panel:Show()
check(Options.page ~= nil, "shown from a visible canvas: the page is built")

-- The left column scrolls, its bar hidden while it fits.
check(Options.scroll.scrollBarHideable == true, "the settings column is a scroll frame whose bar hides while it fits")
check(Options.page:GetHeight() > 100, "  its page is as tall as its content")

local function find(label)
    for _, w in ipairs(WoW.frames) do
        if w.label and w.label.GetText and w.label:GetText() == label then return w end
    end
end
local function click(cb)
    cb:SetChecked(not cb:GetChecked())
    cb._scripts.OnClick(cb)
end
local function previewText()
    local out = {}
    local tip = Options.preview
    for i = 1, tip:NumLines() do
        local l, r = (tip._lines or {})[i] or "", (tip._linesRight or {})[i]
        out[#out + 1] = r and (l .. " = " .. r) or l
    end
    return table.concat(out, " | ")
end

-- The defaults: the lowest price on, the rest off; the preview shows them.
local lowest, market, craft = find("Lowest buyout"), find("Market value"), find("Crafting cost and profit")
check(lowest and market and craft and find("Available quantity") and find("Highlight when vendoring pays more"),
    "the line switches are there")
check(lowest:GetChecked() and not market:GetChecked(), "  lowest on, market off by default")
local text = previewText()
check(text:find("Example item", 1, true) and text:find("Lowest buyout · each = " .. GH.Money(123400), 1, true),
    "the preview shows the lowest price line")
check(text:find("Stack of 20 = " .. GH.Money(123400 * 20), 1, true), "  and the stack line, 20 x the lowest (Shift held)")
check(text:find("Seen 3 h ago", 1, true), "  and the footer with the example's age")
Options.preview:SetFrameStrata("TOOLTIP")   -- GameTooltipTemplate's own strata
Options.Refresh()
eq(Options.preview:GetFrameStrata(), Options.panel:GetFrameStrata(), "  the preview in the page's strata, under real tooltips")
eq(Options.note:GetText(), "Preview: Shift held. Prices are illustrative.", "  the note: which state, and illustrative")
check(Options.preview:GetNumPoints() > 0, "  the preview is anchored once drawn (SetOwner drops earlier points, WowTestKit #145)")
check(market.hint:GetText() == "Estimated from the lowest listed buyout prices.", "the market hint says listed buyouts, not sales")
-- The small text readable at play scale (the UX re-review): a light grey, not
-- Blizzard's disabled 0.5.
local function hintGrey(fs)
    local r, g, b = fs:GetTextColor()
    return fs._fontTemplate == "GameFontHighlightSmall" and r == GH.HINT_GREY and g == r and b == r and r > 0.6
end
check(hintGrey(market.hint), "  in the hint grey, brighter than the disabled font")
check(hintGrey(Options.note), "  the preview's note too")
check(not text:find("Market value", 1, true), "  no market line while it's off")

-- The switches sit under the master switch, indented; the details show on hover.
local master = find("Show auction prices on item tooltips")
check(master, "the master switch is there")
local function x(w) return select(4, w:GetPoint(1)) end
check(x(lowest) > x(master) and x(craft) > x(master), "  the line switches are indented under it")
GameTooltip:Hide()
market._scripts.OnEnter(market)
local hover = table.concat(GameTooltip._lines or {}, " ")
check(GameTooltip:IsShown() and hover:find("cheapest 15 %", 1, true), "hovering Market value explains it")
market._scripts.OnLeave(market)
check(not GameTooltip:IsShown(), "  and leaving hides it")

-- Normal / Shift held: the preview's own state, never the saved setting.
local normal, shift = Options.controls.normal, Options.controls.shift
normal._scripts.OnClick(normal)
check(not previewText():find("Stack of 20", 1, true), "Normal: no stack line (it needs Shift)")
eq(rawget(GH.db.settings.lines, "stack"), nil, "  the stack setting untouched")
eq(Options.note:GetText(), "Preview: Normal. Prices are illustrative.", "  the note says which")
check(normal:GetChecked() and not shift:GetChecked(), "  one radio selected: Normal")
shift._scripts.OnClick(shift)
check(previewText():find("Stack of 20", 1, true), "Shift held: the stack line back")
check(shift:GetChecked() and not normal:GetChecked(), "  one radio selected: Shift held")

-- A switch writes the setting, only as a change, and redraws the preview.
click(market)
check(rawget(GH.db.settings.lines, "market") == true, "turning market on saves it")
check(previewText():find("Market value = " .. GH.Money(131000), 1, true), "  and the preview shows it")
click(market)
eq(rawget(GH.db.settings.lines, "market"), nil, "  turning it off again keeps nothing (the default)")

-- The stack dropdown: its three choices, a choice saved.
local dd = Options.controls.stack
check(dd and dd._setupMenu, "the stack price is a dropdown")
local radios = {}
local root = { CreateRadio = function(_, label, isSelected, setSelected)
    radios[#radios + 1] = { label = label, isSelected = isSelected, set = setSelected }
end }
dd._setupMenu(dd, root)
eq(#radios, 3, "  three choices")
check(not (dd._scripts and (dd._scripts.OnEnter or dd._scripts.OnLeave)),
    "  its own hover handlers kept (no OnEnter/OnLeave of ours)")
local ddTip = CreateFrame("GameTooltip", nil, UIParent)
dd._tooltipFunc(ddTip)
check(table.concat(ddTip._lines or {}, " "):find("times a full stack", 1, true), "  its details through SetTooltip")
check(radios[1].label == "Never" and radios[2].label == "With Shift" and radios[3].label == "Always", "  Never, With Shift, Always")
check(radios[2].isSelected() and not radios[3].isSelected(), "  With Shift selected by default")
radios[3].set()
eq(GH.db.settings.lines.stack, "always", "  Always saved")
eq(Options.note:GetText(), "Preview: Shift held. Prices are illustrative.", "  the note unchanged by the setting")
normal._scripts.OnClick(normal)
check(previewText():find("Stack of 20", 1, true), "  and the preview shows the stack without Shift too")
shift._scripts.OnClick(shift)
radios[2].set()
eq(rawget(GH.db.settings.lines, "stack"), nil, "  back to With Shift: nothing kept")

-- Craft: greyed without the library, with why; enabled with r5.
check(not craft:IsEnabled(), "craft is greyed without LibForeverRecipes")
check(craft.hint:GetText():find("needs LibForeverRecipes", 1, true), "  and says why")
GH.db.settings.lines.craft = true          -- turned on earlier (/gh line), the library gone since
Options.Refresh()
check(not previewText():find("Craft cost", 1, true), "  the preview has no craft line, even with craft on")
check(craft:GetChecked(), "  and the switch stays checked, greyed")
GH.db.settings.lines.craft = nil
local lib = { Revision = function() return 5 end }
LibStub = function(name) if name == "LibForeverRecipes-1.0" then return lib end end
Options.Refresh()
check(craft:IsEnabled(), "with r5 loaded: craft can be turned on")
click(craft)
text = previewText()
check(text:find("Craft cost · each = " .. GH.Money(80200), 1, true), "  and the preview shows its line")
-- The example's profit: 12g 34s after the 5 % cut (11g 72s 30c) minus 8g 2s.
check(text:find("Profit after AH cut = " .. GH.Money(117230 - 80200), 1, true), "  with the profit after the cut")
click(craft)
LibStub = nil
Options.Refresh()

-- The master switch greys the rest and the preview says so.
click(master)
eq(GH.db.settings.tooltip, false, "the master switch turns the tooltip prices off")
check(not lowest:IsEnabled() and not market:IsEnabled(), "  and greys every line")
check(lowest:GetChecked(), "  greyed, not cleared: lowest still checked")
check(master:IsEnabled(), "  the master switch itself stays enabled")
check(previewText():find("Prices on tooltips are off.", 1, true), "  the preview says they're off")
click(master)
check(lowest:IsEnabled(), "  back on: the lines enabled again")

-- /gh line and /gh tooltip redraw an open page.
local generated = dd._generated or 0
SlashCmdList.GLASSHOUSE("line quantity on")
check(find("Available quantity"):GetChecked(), "/gh line updates the open page")
check((dd._generated or 0) > generated, "  and regenerates the dropdown, whose text follows the selection")
SlashCmdList.GLASSHOUSE("line quantity off")

-- Every line, and a vendor price that pays more: the arithmetic stays
-- consistent (12g 50s > 11g 72s 30c after the cut).
for _, k in ipairs({ "market", "quantity", "vendor" }) do GH.db.settings.lines[k] = true end
GH.db.settings.lines.stack = "always"
Options.Refresh()
text = previewText()
check(text:find("Vendor price = " .. GH.Money(125000), 1, true) and text:find("Vendoring pays more", 1, true)
    and text:find("AH after cut = " .. GH.Money(117230), 1, true), "every line: the vendor's 12g 50s beats 11g 72s 30c")
check(text:find("Available = 212 items · 14 auctions", 1, true), "  the quantity line")
for _, k in ipairs({ "market", "quantity", "vendor", "stack" }) do GH.db.settings.lines[k] = nil end

-- A preview wider than its column is scaled down to fit it, never past it.
local tipW = CreateFrame("GameTooltip", nil, UIParent)
tipW.GetWidth = function() return 500 end
tipW.GetHeight = function() return 400 end
local spot = CreateFrame("Frame", nil, UIParent)
GH.Tooltip.Preview(tipW, UIParent, spot, true, 300)
check(math.abs(tipW:GetScale() - 0.6) < 1e-9, "a 500-wide preview in a 300 column: scale 0.6")
eq(select(2, tipW:GetPoint(1)), spot, "  anchored on its spot after SetOwner")
GH.Tooltip.Preview(tipW, UIParent, spot, true, 600)
eq(tipW:GetScale(), 1, "  one that fits: full size")
GH.Tooltip.Preview(tipW, UIParent, spot, true, 0)
eq(tipW:GetScale(), 1, "  a column not laid out yet (0): left alone")
GH.Tooltip.Preview(tipW, UIParent, spot, true, 600, 200)
check(math.abs(tipW:GetScale() - 0.5) < 1e-9, "  400 tall in 200: scale 0.5")
GH.Tooltip.Preview(tipW, UIParent, spot, true, 300, 300)
check(math.abs(tipW:GetScale() - 0.6) < 1e-9, "  both limits: the smaller scale (0.6 wide, 0.75 tall)")

-- The preview hides with the page.
Options.panel:Hide()
if Options.panel._scripts and Options.panel._scripts.OnHide then Options.panel._scripts.OnHide(Options.panel) end
check(not Options.preview:IsShown(), "the preview hides with the page")

-- /gh options opens the category; refused in combat.
SlashCmdList.GLASSHOUSE("options")
eq(WoW.openedCategory, "Glass House", "/gh options opens Options > AddOns > Glass House")
WoW.openedCategory = nil
WoW.combat = true
newChat()
SlashCmdList.GLASSHOUSE("options")
WoW.combat = false
check(WoW.openedCategory == nil and table.concat(newChat(), " | "):find("can't open in combat", 1, true),
    "  refused in combat, with why")

-- The guards (#15): their own switches, on by default, never greyed by the
-- tooltip's master switch; the ratio a dropdown, greyed with its guard off.
Options.panel:Show()
local gVendor, gOverpay, ratio = Options.controls.guardVendor, Options.controls.guardOverpay, Options.controls.ratio
check(gVendor and gOverpay and ratio, "the guards' switches and the ratio are on the page")
eq(gVendor.label:GetText(), "Confirm posting below the vendor price", "  the vendor guard's label")
eq(gOverpay.label:GetText(), "Warn on expensive buyouts and commodity purchases", "  the overpay guard's label")
check(gVendor:GetChecked() and gOverpay:GetChecked(), "  both on by default")
check(select(5, gVendor:GetPoint(1)) < select(5, find("Highlight when vendoring pays more"):GetPoint(1)),
    "  under the tooltip's switches")
click(master)
check(gVendor:IsEnabled() and gOverpay:IsEnabled() and ratio:IsEnabled(), "  the tooltip's master switch off: still enabled")
click(master)
click(gVendor)
eq(rawget(GH.db.settings.guards, "vendor"), false, "turning the vendor guard off saves it")
check(not GH.Guards.IsOn("vendor"), "  and the guard reads off")
click(gVendor)
eq(rawget(GH.db.settings.guards, "vendor"), nil, "  on again keeps nothing (the default)")
click(gOverpay)
check(not ratio:IsEnabled() and ratio:IsVisible(), "the overpay guard off greys the ratio")
click(gOverpay)
check(ratio:IsEnabled(), "  on again: the ratio enabled")
radios = {}
ratio._setupMenu(ratio, root)
eq(#radios, 4, "the ratio: four choices")
check(radios[1].label == "1.5x the market" and radios[4].label == "5x the market", "  1.5x to 5x")
check(radios[2].isSelected() and not radios[3].isSelected(), "  2x selected by default")
radios[3].set()
eq(GH.db.settings.guards.overpayRatio, 3, "  3x saved")
eq(GH.Guards.Ratio(), 3, "  and read")
radios[2].set()
eq(rawget(GH.db.settings.guards, "overpayRatio"), nil, "  back to 2x: nothing kept")
gOverpay._scripts.OnEnter(gOverpay)
check(table.concat(GameTooltip._lines or {}, " "):find("Not for bids under the buyout", 1, true),
    "hovering the overpay guard says what it doesn't cover")
gOverpay._scripts.OnLeave(gOverpay)

-- /gh guard: the list, a switch, the ratio, a wrong one refused.
newChat()
SlashCmdList.GLASSHOUSE("guard")
check(newChat()[1]:find("House: guards: vendor on, overpay on, sale on, ratio 2.", 1, true), "/gh guard lists them")
SlashCmdList.GLASSHOUSE("guard overpay off")
check(not GH.Guards.IsOn("overpay") and not gOverpay:GetChecked(), "/gh guard overpay off: off, and the open page follows")
SlashCmdList.GLASSHOUSE("guard overpay on")
SlashCmdList.GLASSHOUSE("guard ratio 1.5")
eq(GH.Guards.Ratio(), 1.5, "/gh guard ratio 1.5")
newChat()
SlashCmdList.GLASSHOUSE("guard ratio 4")
eq(GH.Guards.Ratio(), 1.5, "  4 refused")
check(newChat()[1]:find("1.5/2/3/5", 1, true), "  with the choices")
SlashCmdList.GLASSHOUSE("guard ratio 2")
newChat()
SlashCmdList.GLASSHOUSE("guard nonsense on")
check(newChat()[1]:find("/gh guard vendor/overpay/sale on/off", 1, true), "an unknown guard: the usage")
GH.db.settings.guards.overpayRatio = 7     -- a value from nowhere
eq(GH.Guards.Ratio(), 2, "a saved ratio not in the list reads as 2")
GH.db.settings.guards.overpayRatio = nil

-- Every widget method the page called exists on Forever's build (dump 71309).
local recorded = Kit.checkMethods({ allow = {} })
check(recorded > 20, "the page's method calls were recorded and checked: " .. tostring(recorded))

done("test_options")
