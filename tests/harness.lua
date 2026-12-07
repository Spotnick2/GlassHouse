-- harness.lua: the addon loader and Glass House's test helpers. dofile it
-- after wow_stubs.lua. check / eq / done are WowTestKit's (tests/kit.lua).

TOC = "GlassHouse.toc"

-- Every file line of the TOC, in load order.
function tocLines() return Kit.tocLines(TOC) end

-- Lua files listed in the TOC, in load order.
function tocFiles() return Kit.tocFiles(TOC) end

-- Load the addon the way the client does: every TOC file with (name, ns),
-- then ADDON_LOADED, PLAYER_LOGIN, PLAYER_ENTERING_WORLD (initial login).
function loadAddon(opts)
    opts = opts or {}
    local ns = {}
    for _, line in ipairs(tocLines()) do
        if not line:match("%.lua$") then error("the harness can't load TOC line " .. line, 0) end
        assert(loadfile((line:gsub("\\", "/"))))("GlassHouse", ns)
    end
    if opts.db then GlassHouseDB = opts.db end
    WoW.fire("ADDON_LOADED", "GlassHouse")
    WoW.fire("PLAYER_LOGIN")
    WoW.fire("PLAYER_ENTERING_WORLD", opts.initialLogin ~= false, false)
    WoW.tick()
    return GlassHouse
end

-- Chat lines printed since the last call.
local seenChat = 0
function newChat()
    local lines = {}
    for i = seenChat + 1, #WoW.chat do lines[#lines + 1] = WoW.chat[i] end
    seenChat = #WoW.chat
    return lines
end
