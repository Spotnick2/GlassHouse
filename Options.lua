-- Options.lua: Glass House's page under Options -> AddOns (the owner chose it
-- over a window of our own, 2026-12-09). The tooltip's lines on the left, in a
-- scroll frame so a longer list never overflows the page; on the right a
-- preview drawn by Tooltip.Render, the real tooltip's own function, with
-- example values, so every line shows before any scan.
--
-- Blizzard's widgets only (123's Options.lua and AltStable's options page are
-- the proven Forever patterns): UICheckButtonTemplate, the WowStyle1 dropdown
-- (Blizzard_Menu, as the auction house's sell frame uses it),
-- UIPanelScrollFrameTemplate with its bar hidden while the page fits.

local ADDON = ...
GlassHouse = GlassHouse or {}
local GH = GlassHouse

local Options = {}
GH.Options = Options

local PAD, ROW, HINT = 16, 28, 14
local STACK_MODES = { { "off", "Never" }, { "shift", "With Shift" }, { "always", "Always" } }

-- The preview's figures: every line shows, whatever the auction house holds.
local function example()
    return {
        copper = 123400, seenAt = GetServerTime() - 3 * 3600, exact = true, variant = false, stack = 20,
        market = 131000, q = 212, a = 14, vendor = 125000,
        craft = GH.Tooltip.Recipes() and { cost = 80200 } or nil,
    }
end

local panel, preview, controls

local function lines() return GH.db.settings.lines end

-- A line's switch keeps only a change from its default (Tooltip.DEFAULTS).
local function setLine(name, value)
    if value == GH.Tooltip.DEFAULTS[name] then lines()[name] = nil else lines()[name] = value end
    Options.Refresh()
end

local function check(parent, y, label, hint, get, set)
    local cb = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
    cb:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, y)
    cb:SetSize(24, 24)
    local text = cb:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    text:SetPoint("LEFT", cb, "RIGHT", 4, 0)
    text:SetText(label)
    cb.label = text
    cb:SetScript("OnClick", function(self) set(self:GetChecked() and true or false) end)
    cb.get = get
    local h
    if hint then
        h = parent:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
        h:SetPoint("TOPLEFT", cb, "BOTTOMLEFT", 28, 2)
        h:SetPoint("RIGHT", parent, "RIGHT", -4, 0)
        h:SetJustifyH("LEFT")
        h:SetText(hint)
        cb.hint = h
    end
    controls[#controls + 1] = cb
    return cb, y - ROW - (hint and HINT or 0)
end

local function build()
    controls = {}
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
    scroll:HookScript("OnShow", function(self)
        local onRange = rawget(_G, "ScrollFrame_OnScrollRangeChanged")
        if onRange then onRange(self) end
    end)
    local page = CreateFrame("Frame", nil, scroll)
    page:SetSize(1, 1)
    scroll:SetScrollChild(page)
    scroll:SetScript("OnSizeChanged", function(_, w)
        if w and w > 0 then page:SetWidth(w) end
    end)
    Options.scroll, Options.page = scroll, page

    local y = 0
    local header = page:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    header:SetPoint("TOPLEFT", 0, y)
    header:SetText("Item tooltips")
    y = y - 22

    controls.master, y = check(page, y, "Prices on item tooltips", nil,
        function() return GH.db.settings.tooltip end,
        function(v) GH.db.settings.tooltip = v; Options.Refresh() end)
    controls.master.isMaster = true
    local function lineCheck(name, label, hint)
        local cb
        cb, y = check(page, y, label, hint, function() return lines()[name] == true end,
            function(v) setLine(name, v) end)
        cb.line = name
        return cb
    end
    lineCheck("lowest", "Lowest price, with its age", "The cheapest buyout per item, and when it was seen.")

    -- The stack price: a dropdown of three.
    local stackText = page:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    stackText:SetPoint("TOPLEFT", page, "TOPLEFT", 28, y - 6)
    stackText:SetText("Price of a full stack")
    local dd = CreateFrame("DropdownButton", nil, page, "WowStyle1DropdownTemplate")
    dd:SetPoint("LEFT", stackText, "RIGHT", 10, 0)
    dd:SetWidth(120)
    dd:SetupMenu(function(_, root)
        for _, m in ipairs(STACK_MODES) do
            root:CreateRadio(m[2], function() return lines().stack == m[1] end, function() setLine("stack", m[1]) end)
        end
    end)
    controls.stack, controls.stackText = dd, stackText
    y = y - ROW - 6

    lineCheck("market", "Market value", "The average price of the cheapest 15 % listed: one cheap auction can't skew it.")
    lineCheck("quantity", "Quantity and auctions", "How many are listed with a buyout, in how many auctions.")
    controls.craft = lineCheck("craft", "Craft cost and profit",
        "Per item made, from the cheapest recipe; the profit after the auction house's cut.")
    lineCheck("vendor", "Vendor price, when it pays more", "Only when a vendor pays more than the auction house after its cut.")

    page:SetHeight(-y + 8)

    -- The preview, on the right.
    local right = CreateFrame("Frame", nil, panel)
    right:SetPoint("TOPLEFT", panel, "TOP", 0, -PAD - 32)
    right:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -PAD, PAD)
    local ph = right:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    ph:SetPoint("TOPLEFT", 0, 0)
    ph:SetText("Preview")
    Options.right = right
    preview = CreateFrame("GameTooltip", "GlassHouseOptionsPreview", panel, "GameTooltipTemplate")
    Options.preview = preview
    local note = right:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    note:SetPoint("BOTTOMLEFT", right, "BOTTOMLEFT", 0, 0)
    note:SetPoint("RIGHT", right, "RIGHT", 0, 0)
    note:SetJustifyH("LEFT")
    Options.note = note
    panel:HookScript("OnHide", function() preview:Hide() end)
end

-- The switches from the settings, the craft switch greyed without the
-- library, and the preview redrawn.
function Options.Refresh()
    if not (panel and controls) then return end
    local on = GH.db.settings.tooltip and true or false
    local recipes, why = GH.Tooltip.Recipes()
    for _, cb in ipairs(controls) do
        cb:SetChecked(cb.get() and true or false)
        local enabled = cb.isMaster or (on and (cb ~= controls.craft or recipes ~= nil))
        cb:SetEnabled(enabled)
        cb.label:SetFontObject(enabled and "GameFontHighlight" or "GameFontDisable")
    end
    if controls.craft.hint then
        controls.craft.hint:SetText(recipes and "Per item made, from the cheapest recipe; the profit after the auction house's cut."
            or ("Off: " .. why .. "."))
    end
    controls.stack:SetEnabled(on)
    -- Its text follows the selected radio; regenerate it after a change from
    -- elsewhere (/gh line).
    controls.stack:GenerateMenu()
    controls.stackText:SetFontObject(on and "GameFontHighlight" or "GameFontDisable")

    preview:SetOwner(panel, "ANCHOR_NONE")
    preview:ClearAllPoints()
    preview:SetPoint("TOPLEFT", Options.right, "TOPLEFT", 0, -22)
    preview:ClearLines()
    preview:AddLine("Example item", 1, 1, 1)
    if on then
        GH.Tooltip.Render(preview, example(), lines(), true)
    else
        preview:AddLine("Prices on tooltips are off.", 0.6, 0.6, 0.6)
    end
    preview:Show()
    Options.note:SetText(on and lines().stack == "shift" and "The stack line shows while Shift is held." or "")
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
