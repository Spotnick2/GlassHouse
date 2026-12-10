-- Options.lua: Glass House's page under Options -> AddOns (the owner chose it
-- over a window of our own, 2026-12-09). The switches on the left, in a scroll
-- frame so a longer list never overflows the page; on the right a preview
-- drawn by Tooltip.Render, the real tooltip's own function, with example
-- values (Tooltip.Preview), so every line shows before any scan.
--
-- Blizzard's widgets only (123's Options.lua and AltStable's options page are
-- the proven Forever patterns): UICheckButtonTemplate, the WowStyle1 dropdown
-- (Blizzard_Menu, as the auction house's sell frame uses it),
-- UIPanelScrollFrameTemplate with its bar hidden while the page fits.
--
-- Layout (the owner's UX review, 2026-12-09): the master switch, then the
-- "Pricing" and "Extra information" switches indented under it, each with a
-- one-line hint and its details on hover; the preview with a Normal / Shift
-- held toggle (the preview's only: the stack setting is untouched) and its
-- note right under it; a dark backing so the world doesn't show through.

local ADDON = ...
GlassHouse = GlassHouse or {}
local GH = GlassHouse

local Options = {}
GH.Options = Options

local PAD, ROW, HINT, INDENT = 16, 26, 14, 20
local STACK_MODES = { { "off", "Never" }, { "shift", "With Shift" }, { "always", "Always" } }

local panel, preview, controls, previewHolder

local function lines() return GH.db.settings.lines end

-- The preview's Shift: held by default, so every line shows. Not saved.
Options.previewShift = true

-- A line's switch keeps only a change from its default (Tooltip.DEFAULTS).
local function setLine(name, value)
    if value == GH.Tooltip.DEFAULTS[name] then lines()[name] = nil else lines()[name] = value end
    Options.Refresh()
end

-- A switch's details, on hover.
local function details(widget, title, text)
    widget:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(title, 1, 1, 1)
        GameTooltip:AddLine(text, nil, nil, nil, true)
        GameTooltip:Show()
    end)
    widget:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

local function check(parent, x, y, label, hint, get, set)
    local cb = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
    cb:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
    cb:SetSize(24, 24)
    local text = cb:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    text:SetPoint("LEFT", cb, "RIGHT", 4, 0)
    text:SetText(label)
    cb.label = text
    cb:SetScript("OnClick", function(self) set(self:GetChecked() and true or false) end)
    cb:SetMotionScriptsWhileDisabled(true)   -- the details show while greyed too
    cb.get = get
    if hint then
        local h = GH.HintText(parent)
        h:SetPoint("TOPLEFT", cb, "BOTTOMLEFT", 28, 3)
        h:SetPoint("RIGHT", parent, "RIGHT", -4, 0)
        h:SetJustifyH("LEFT")
        h:SetText(hint)
        cb.hint = h
    end
    controls[#controls + 1] = cb
    return cb, y - ROW - (hint and HINT or 0)
end

local function header(parent, y, text)
    local h = parent:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    h:SetPoint("TOPLEFT", parent, "TOPLEFT", INDENT, y)
    h:SetText(text)
    local rule = parent:CreateTexture(nil, "ARTWORK")
    rule:SetColorTexture(1, 0.82, 0, 0.25)
    rule:SetHeight(1)
    rule:SetPoint("LEFT", h, "RIGHT", 8, 0)
    rule:SetPoint("RIGHT", parent, "RIGHT", -8, 0)
    return y - 22
end

-- What each line is, on hover: the calculation behind the short label.
local CRAFT_HINT = "Per item made, with the profit after the AH's cut."
local DETAILS = {
    lowest = { "Lowest buyout", "The cheapest buyout per item in the last scan that saw it. A variant "
        .. "(\"of the Bear\") with no price of its own shows its item's cheapest, marked \"any variant\"." },
    market = { "Market value", "The average buyout of the cheapest 15 % of the quantity listed, so one "
        .. "cheap auction can't skew it. Over 163x the lowest it reads \"over 163x the lowest\"." },
    quantity = { "Available quantity", "How many are listed with a buyout in the last scan, in how many auctions." },
    craft = { "Crafting cost and profit", "From the cheapest recipe that makes it: its reagents at their lowest "
        .. "buyouts, divided by how many it makes. The profit is the lowest buyout after the auction house's "
        .. "5 % cut, minus that cost. With a reagent unpriced, the cost is a lower bound and no profit shows. "
        .. "Needs LibForeverRecipes r5, which another addon loads." },
    vendor = { "Vendoring pays more", "Shows the vendor price when a vendor pays more than the lowest buyout "
        .. "after the auction house's 5 % cut. Otherwise the client's own sell price is enough." },
    stack = { "Stack price", "The lowest buyout times a full stack: never, while Shift is held, or always." },
}

local GUARD_DETAILS = {
    vendor = { "Posting below the vendor price", "When a vendor pays more for the item than the auction would after "
        .. "the auction house's cut (5 % at a faction house, 15 % elsewhere), a red \"Below vendor\" button covers "
        .. "Post: click it, then Post. It asks again if the item, quantity or price changes. With a gamepad, "
        .. "the red line under Post is the warning." },
    overpay = { "Expensive purchases", "Blizzard's buyout and commodity confirmations get a red line when the price "
        .. "per item is over the market value times the ratio below. Not for bids under the buyout, variants "
        .. "(\"of the Bear\"), items with no market value yet, or at a goblin auction house." },
    ratio = { "Warn over", "How far over the market value a purchase must be to warn." },
    vendorSale = { "Selling to a vendor below the AH", "At a merchant, an item's tooltip says when the auction "
        .. "house pays at least 1s more each, after its 5 % cut, than the vendor. A sale can't be stopped, so after "
        .. "one Glass House lists what it saw on the merchant's buyback page, to buy back from its Buyback tab. "
        .. "Only items that can be auctioned (not bound)." },
}

local function build()
    controls = {}
    Options.controls = controls
    -- A dark backing behind our page only, so the world doesn't show through
    -- (0.55 still let the world's names through the hints, 2026-12-09).
    local backing = panel:CreateTexture(nil, "BACKGROUND")
    backing:SetAllPoints(panel)
    backing:SetColorTexture(0, 0, 0, 0.85)
    Options.backing = backing

    local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", PAD, -PAD)
    title:SetText("Glass House")
    local version = panel:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    version:SetPoint("LEFT", title, "RIGHT", 8, 0)
    version:SetText("version " .. tostring(GH.VERSION))

    -- The left column scrolls: the bar shows only when the page doesn't fit.
    local scroll = CreateFrame("ScrollFrame", nil, panel, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD, -PAD - 32)
    scroll:SetPoint("BOTTOMRIGHT", panel, "BOTTOM", -26, PAD)   -- room for the bar
    scroll.scrollBarHideable = true
    -- The range is measured once the frames have their size: at the first
    -- show the page's height was there before the scroll frame's, and the bar
    -- stayed with nothing to scroll (the owner's screenshot, 2026-12-09).
    local function measure()
        local onRange = rawget(_G, "ScrollFrame_OnScrollRangeChanged")
        if onRange then onRange(scroll) end
    end
    Options.measure = measure
    scroll:HookScript("OnShow", function()
        measure()
        C_Timer.After(0, measure)
    end)
    local page = CreateFrame("Frame", nil, scroll)
    page:SetSize(1, 1)
    scroll:SetScrollChild(page)
    scroll:SetScript("OnSizeChanged", function(_, w)
        if w and w > 0 then page:SetWidth(w) end
        measure()
    end)
    Options.scroll, Options.page = scroll, page

    local y = 0
    controls.master, y = check(page, 0, y, "Show auction prices on item tooltips", nil,
        function() return GH.db.settings.tooltip end,
        function(v) GH.db.settings.tooltip = v; Options.Refresh() end)
    controls.master.isMaster = true
    details(controls.master, "Show auction prices", "Glass House's lines on every item tooltip: bags, links, "
        .. "vendors and the auction house. Turning it off keeps the choices below.")
    y = y - 6

    local function lineCheck(name, label, hint)
        local cb
        cb, y = check(page, INDENT, y, label, hint, function() return lines()[name] == true end,
            function(v) setLine(name, v) end)
        cb.line = name
        details(cb, DETAILS[name][1], DETAILS[name][2])
        return cb
    end

    y = header(page, y, "Pricing")
    lineCheck("lowest", "Lowest buyout", "The cheapest buyout, per item.")
    lineCheck("market", "Market value", "Estimated from the lowest listed buyout prices.")
    lineCheck("quantity", "Available quantity", "How many are listed, in how many auctions.")

    -- The stack price: a dropdown of three.
    local stackText = page:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    stackText:SetPoint("TOPLEFT", page, "TOPLEFT", INDENT + 6, y - 6)
    stackText:SetText("Stack price")
    local dd = CreateFrame("DropdownButton", nil, page, "WowStyle1DropdownTemplate")
    dd:SetPoint("LEFT", stackText, "RIGHT", 10, 0)
    dd:SetWidth(130)
    dd:SetupMenu(function(_, root)
        for _, m in ipairs(STACK_MODES) do
            root:CreateRadio(m[2], function() return lines().stack == m[1] end, function() setLine("stack", m[1]) end)
        end
    end)
    -- Its details through the dropdown's own tooltip hook: its OnEnter and
    -- OnLeave keep the arrow's hover state (DropdownSelectionTextMixin,
    -- Blizzard_Menu/MenuTemplates.lua:875-906; Codex on #29).
    dd:SetTooltip(function(tooltip)
        tooltip:AddLine(DETAILS.stack[1], 1, 1, 1)
        tooltip:AddLine(DETAILS.stack[2], nil, nil, nil, true)
    end)
    controls.stack, controls.stackText = dd, stackText
    y = y - ROW - 14

    y = header(page, y, "Extra information")
    controls.craft = lineCheck("craft", "Crafting cost and profit", CRAFT_HINT)
    lineCheck("vendor", "Highlight when vendoring pays more", "When a vendor pays more than the AH after its cut.")

    -- The guards (#15): their own switches, never greyed by the tooltip's.
    y = header(page, y, "Guards")
    local function guardCheck(name, label, hint)
        local cb
        cb, y = check(page, INDENT, y, label, hint, function() return GH.Guards.IsOn(name) end,
            function(v) GH.Guards.Set(name, v) end)
        cb.guard = name
        details(cb, GUARD_DETAILS[name][1], GUARD_DETAILS[name][2])
        return cb
    end
    controls.guardVendor = guardCheck("vendor", "Confirm posting below the vendor price",
        "Post asks for one more click when a vendor pays more.")
    controls.guardOverpay = guardCheck("overpay", "Warn on expensive buyouts and commodity purchases",
        "A red line on the purchase's confirmation.")
    local ratioText = page:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    ratioText:SetPoint("TOPLEFT", page, "TOPLEFT", INDENT + 28, y - 6)
    ratioText:SetText("Warn over")
    local rd = CreateFrame("DropdownButton", nil, page, "WowStyle1DropdownTemplate")
    rd:SetPoint("LEFT", ratioText, "RIGHT", 10, 0)
    rd:SetWidth(150)
    rd:SetupMenu(function(_, root)
        for _, r in ipairs(GH.Guards.RATIOS) do
            root:CreateRadio(tostring(r) .. "x the market", function() return GH.Guards.Ratio() == r end,
                function() GH.Guards.Set("overpayRatio", r) end)
        end
    end)
    rd:SetTooltip(function(tooltip)
        tooltip:AddLine(GUARD_DETAILS.ratio[1], 1, 1, 1)
        tooltip:AddLine(GUARD_DETAILS.ratio[2], nil, nil, nil, true)
    end)
    controls.ratio, controls.ratioText = rd, ratioText
    y = y - ROW - 14
    controls.guardSale = guardCheck("vendorSale", "Warn when selling to a vendor below the AH",
        "A tooltip line at a merchant, and a list after the sale.")

    page:SetHeight(-y + 8)

    -- The preview, on the right: its own column, which it never leaves.
    local right = CreateFrame("Frame", nil, panel)
    right:SetPoint("TOPLEFT", panel, "TOP", 0, -PAD - 32)
    right:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -PAD, PAD)
    Options.right = right
    local ph = right:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    ph:SetPoint("TOPLEFT", 0, 0)
    ph:SetText("Preview")

    -- Normal / Shift held: the preview's own state, never the setting. Two
    -- radio buttons, so the selected one stays marked (a button's highlight
    -- looked like hover).
    local function toggle(label, shift, x)
        local b = CreateFrame("CheckButton", nil, right, "UIRadioButtonTemplate")
        b:SetPoint("TOPLEFT", right, "TOPLEFT", x, -26)
        local text = right:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
        text:SetPoint("LEFT", b, "RIGHT", 5, 0)
        text:SetText(label)
        b.label = text
        b:SetScript("OnClick", function()
            Options.previewShift = shift
            Options.Refresh()
        end)
        b.shift = shift
        return b
    end
    controls.normal = toggle("Normal", false, 0)
    controls.shift = toggle("Shift held", true, 100)

    previewHolder = CreateFrame("Frame", nil, right)
    previewHolder:SetPoint("TOPLEFT", right, "TOPLEFT", 0, -54)
    previewHolder:SetPoint("RIGHT", right, "RIGHT", 0, 0)
    previewHolder:SetHeight(1)
    preview = CreateFrame("GameTooltip", "GlassHouseOptionsPreview", panel, "GameTooltipTemplate")
    Options.preview = preview
    local note = GH.HintText(right)
    note:SetPoint("TOPLEFT", preview, "BOTTOMLEFT", 0, -8)
    note:SetPoint("RIGHT", right, "RIGHT", 0, 0)
    note:SetJustifyH("LEFT")
    Options.note = note
    panel:HookScript("OnHide", function() preview:Hide() end)
end

-- The switches from the settings, the craft switch greyed without the
-- library, and the preview redrawn.
function Options.Refresh()
    -- The tab's example first: /gh line and /gh tooltip come here before the
    -- page was ever built (Codex on #29).
    if GH.Tab then GH.Tab.Refresh() end
    if not (panel and controls) then return end
    local on = GH.db.settings.tooltip and true or false
    local recipes, why = GH.Tooltip.Recipes()
    for _, cb in ipairs(controls) do
        cb:SetChecked(cb.get() and true or false)
        -- Greyed, never cleared: the choices come back with the master switch.
        local enabled = cb.isMaster or cb.guard ~= nil or (on and (cb ~= controls.craft or recipes ~= nil))
        cb:SetEnabled(enabled)
        cb.label:SetFontObject(enabled and "GameFontHighlight" or "GameFontDisable")
    end
    if controls.craft.hint then
        controls.craft.hint:SetText(recipes and CRAFT_HINT or ("Off: " .. why .. "."))
    end
    controls.stack:SetEnabled(on)
    -- Its text follows the selected radio; regenerate it after a change from
    -- elsewhere (/gh line).
    controls.stack:GenerateMenu()
    controls.stackText:SetFontObject(on and "GameFontHighlight" or "GameFontDisable")
    local overpay = GH.Guards.IsOn("overpay")
    controls.ratio:SetEnabled(overpay)
    controls.ratio:GenerateMenu()
    controls.ratioText:SetFontObject(overpay and "GameFontHighlight" or "GameFontDisable")

    -- The toggle: exactly one selected.
    for _, b in ipairs({ controls.normal, controls.shift }) do
        b:SetChecked(b.shift == Options.previewShift)
    end

    -- Within the column: its width, and its height less the toggle and the note.
    local rh = Options.right:GetHeight() or 0
    GH.Tooltip.Preview(preview, panel, previewHolder, Options.previewShift, Options.right:GetWidth(),
        rh > 0 and rh - 54 - 30 or nil)
    Options.note:SetText((Options.previewShift and "Preview: Shift held." or "Preview: Normal.")
        .. " Prices are illustrative.")
end

-- Once, at login: the page and its category.
function Options.Initialize()
    if panel then return end
    panel = CreateFrame("Frame", "GlassHouseOptions")
    -- Hidden until Settings shows it: a new frame is shown, and when another
    -- addon's canvas page was open, DisplayLayout reparents it into the
    -- already-visible canvas and calls Show() with no change of visibility, so
    -- OnShow (the builder) would never run and the page would stay blank
    -- (Blizzard_SettingsPanel.lua:948-962; the porting guide, "An Options page
    -- with sub-pages and an About page").
    panel:Hide()
    panel.name = "Glass House"
    local built = false
    panel:SetScript("OnShow", function()
        if not built then
            built = true
            build()
        end
        Options.Refresh()
        -- Again once the page is laid out: the preview fits its column's width.
        C_Timer.After(0, Options.Refresh)
    end)
    Options.panel = panel
    if Settings and Settings.RegisterCanvasLayoutCategory then
        local category = Settings.RegisterCanvasLayoutCategory(panel, panel.name)
        Settings.RegisterAddOnCategory(category)
        Options.category = category
    end
end

-- Blizzard's settings window refuses to open in combat.
function Options.Open()
    if InCombatLockdown() then return GH.Say("the options can't open in combat.") end
    if Options.category and Settings and Settings.OpenToCategory then
        pcall(Settings.OpenToCategory, Options.category:GetID())
    end
end
