-- Every widget method the addon calls must exist on this client.
--
-- The stub answers any method call, so a call to a method Forever lacks would
-- otherwise pass silently. This exercises the addon, then Kit.checkMethods
-- checks each recorded "Type:Method" pair against the pinned build's widget
-- methods. It fails, never skips, when the data is missing or nothing was
-- recorded.
dofile("tests/wow_stubs.lua")
dofile("tests/harness.lua")

loadAddon()
WoW.fireAllRegistered()
WoW.tick()
for _, cmd in ipairs({ "", "version", "help" }) do
    SlashCmdList.GLASSHOUSE(cmd)
end
check(#newChat() == 3, "every command answered in chat")

local recorded = Kit.checkMethods({ allow = {} })
-- What loading plus the exercise records today, rounded down: the exercise
-- can't quietly shrink. It grows with each milestone's windows.
check(recorded >= 3, "the exercise reached the addon (" .. recorded .. " recorded)")
done("test_methods")
