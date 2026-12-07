-- wow_stubs.lua: Glass House's WoW: Forever mock for Lua 5.1 unit tests.
-- dofile("tests/wow_stubs.lua") FIRST in every test; drive it via the WoW table.
--
-- The mechanics are WowTestKit's core (tests/kit.lua loads the commit and the
-- build tests/kit.pin names): strict globals, secrets, events checked against
-- the build, widgets that record every method called, print with the
-- stray-"|" check, timers, hooksecurefunc, fire / fireAllRegistered / tick,
-- check / eq / done. Its README is the reference. This file adds the client
-- APIs Glass House touches. Before stubbing a global, confirm it is in the API
-- dump (References\Forever\api, the highest build).

dofile("tests/kit.lua")

-- What the addon's metadata answers (the deployed copy says "dev").
WoW.addonVersion = "dev"

C_AddOns = {
    GetAddOnMetadata = function(name, field)
        if name == "GlassHouse" and field == "Version" then return WoW.addonVersion end
        return nil
    end,
}

-- FrameXML's slash command table (ChatFrame), filled by the addon.
SlashCmdList = {}

Kit.strict({ GlassHouse = true, GlassHouseDB = true, GlassHouseProbeDB = true })
