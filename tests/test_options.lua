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
local lowest, market, craft = find("Lowest price, with its age"), find("Market value"), find("Craft cost and profit")
check(lowest and market and craft, "the line switches are there")
check(lowest:GetChecked() and not market:GetChecked(), "  lowest on, market off by default")
local text = previewText()
check(text:find("Example item", 1, true) and text:find("Auction (3 h ago)", 1, true), "the preview shows the lowest price line")
check(text:find("a stack of 20", 1, true), "  and the stack line (as if Shift were held)")
check(Options.note:GetText():find("while Shift is held", 1, true), "  with a note that it needs Shift")
check(not text:find("Market value", 1, true), "  no market line while it's off")

-- A switch writes the setting, only as a change, and redraws the preview.
click(market)
check(rawget(GH.db.settings.lines, "market") == true, "turning market on saves it")
check(previewText():find("Market value = " .. GH.Money(131000), 1, true), "  and the preview shows it")
click(market)
eq(rawget(GH.db.settings.lines, "market"), nil, "  turning it off again keeps nothing (the default)")

-- The stack dropdown: its three choices, a choice saved.
local dd = Options.stack or nil
for _, w in ipairs(WoW.frames) do if w._setupMenu then dd = w end end
check(dd and dd._setupMenu, "the stack price is a dropdown")
local radios = {}
local root = { CreateRadio = function(_, label, isSelected, setSelected)
    radios[#radios + 1] = { label = label, isSelected = isSelected, set = setSelected }
end }
dd._setupMenu(dd, root)
eq(#radios, 3, "  three choices")
check(radios[1].label == "Never" and radios[2].label == "With Shift" and radios[3].label == "Always", "  Never, With Shift, Always")
check(radios[2].isSelected() and not radios[3].isSelected(), "  With Shift selected by default")
radios[3].set()
eq(GH.db.settings.lines.stack, "always", "  Always saved")
eq(Options.note:GetText(), "", "  no Shift note then")
radios[2].set()
eq(rawget(GH.db.settings.lines, "stack"), nil, "  back to With Shift: nothing kept")

-- Craft: greyed without the library, with why; enabled with r5.
check(not craft:IsEnabled(), "craft is greyed without LibForeverRecipes")
check(craft.hint:GetText():find("needs LibForeverRecipes", 1, true), "  and says why")
GH.db.settings.lines.craft = true          -- turned on earlier (/gh line), the library gone since
Options.Refresh()
check(not previewText():find("Craft cost", 1, true), "  the preview has no craft line, even with craft on")
GH.db.settings.lines.craft = nil
local lib = { Revision = function() return 5 end }
LibStub = function(name) if name == "LibForeverRecipes-1.0" then return lib end end
Options.Refresh()
check(craft:IsEnabled(), "with r5 loaded: craft can be turned on")
click(craft)
check(previewText():find("Craft cost = " .. GH.Money(80200), 1, true), "  and the preview shows its line")
click(craft)
LibStub = nil
Options.Refresh()

-- The master switch greys the rest and the preview says so.
local master = find("Prices on item tooltips")
click(master)
eq(GH.db.settings.tooltip, false, "the master switch turns the tooltip prices off")
check(not lowest:IsEnabled() and not market:IsEnabled(), "  and greys every line")
check(previewText():find("Prices on tooltips are off.", 1, true), "  the preview says they're off")
click(master)
check(lowest:IsEnabled(), "  back on: the lines enabled again")

-- /gh line and /gh tooltip redraw an open page.
local generated = dd._generated or 0
SlashCmdList.GLASSHOUSE("line quantity on")
check(find("Quantity and auctions"):GetChecked(), "/gh line updates the open page")
check((dd._generated or 0) > generated, "  and regenerates the dropdown, whose text follows the selection")
SlashCmdList.GLASSHOUSE("line quantity off")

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

-- Every widget method the page called exists on Forever's build (dump 71309).
local recorded = Kit.checkMethods({ allow = {} })
check(recorded > 20, "the page's method calls were recorded and checked: " .. tostring(recorded))

done("test_options")
