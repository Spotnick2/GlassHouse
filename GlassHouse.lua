-- GlassHouse.lua: the bootstrap. It loads last (GlassHouse.toc).
--
-- The design is docs/PLAN.md. This scaffold only sets up the namespace, the
-- saved table and the slash command; the scan, the prices and the shared
-- features arrive milestone by milestone.

local ADDON = ...
GlassHouse = GlassHouse or {}
local GH = GlassHouse

GH.NAME = "Glass House"
GH.VERSION = C_AddOns.GetAddOnMetadata(ADDON, "Version") or "?"

local function say(msg)
    print("|cff7fd4ffGlass|r House: " .. msg)
end
GH.Say = say

-- GlassHouseDB is account-wide. Its shape is docs/PLAN.md "Data model"; once
-- released it is a contract: add fields, never repurpose them.
local function initDB()
    if type(GlassHouseDB) ~= "table" then GlassHouseDB = {} end
    GlassHouseDB.version = GlassHouseDB.version or 1
    GH.db = GlassHouseDB
end

local function help()
    say("version " .. GH.VERSION .. ". Nothing to scan yet: this build is the scaffold.")
end

SLASH_GLASSHOUSE1 = "/gh"
SLASH_GLASSHOUSE2 = "/glasshouse"
SlashCmdList.GLASSHOUSE = function(msg)
    msg = (msg or ""):lower():match("^%s*(.-)%s*$")
    if msg == "version" then
        say("version " .. GH.VERSION)
    else
        help()
    end
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:SetScript("OnEvent", function(self, event, name)
    if event == "ADDON_LOADED" and name == ADDON then
        self:UnregisterEvent("ADDON_LOADED")
        initDB()
    end
end)

GH._test = { initDB = initDB }
