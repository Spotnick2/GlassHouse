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

-- ForeverProbe, the probe host (..\ForeverProbe, or $FOREVERPROBE), loaded
-- into these stubs the way the client does: every TOC file with (name, ns),
-- then its ADDON_LOADED (GlassMail's loader). It is private and local, so CI
-- sets FOREVERPROBE_OPTIONAL=1 and a probe test exits as SKIPPED there;
-- locally a missing checkout is an error, never a silent skip.
FOREVERPROBE_ROOT = (os.getenv("FOREVERPROBE") or "../ForeverProbe"):gsub("\\", "/"):gsub("/$", "")
function loadForeverProbe()
    local root = FOREVERPROBE_ROOT
    local toc = io.open(root .. "/ForeverProbe.toc", "rb")
    if not toc then
        if os.getenv("FOREVERPROBE_OPTIONAL") == "1" then
            io.write("SKIPPED: ForeverProbe isn't here (private, local only); the probe tests run locally\n")
            os.exit(0)
        end
        error("ForeverProbe checkout not found at " .. root .. ": clone it there or set FOREVERPROBE", 0)
    end
    local files = {}
    for line in toc:read("*a"):gmatch("[^\r\n]+") do
        if line:match("%.lua$") and not line:match("^#") then files[#files + 1] = root .. "/" .. line end
    end
    toc:close()
    for _, file in ipairs(files) do assert(loadfile(file))("ForeverProbe", {}) end
    WoW.fire("ADDON_LOADED", "ForeverProbe")
    return ForeverProbe
end

-- Chat lines printed since the last call.
local seenChat = 0
function newChat()
    local lines = {}
    for i = seenChat + 1, #WoW.chat do lines[#lines + 1] = WoW.chat[i] end
    seenChat = #WoW.chat
    return lines
end
