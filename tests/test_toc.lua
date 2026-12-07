-- The manifest.
dofile("tests/wow_stubs.lua")
dofile("tests/harness.lua")

-- Interface 16001, the version token, every listed .lua file exists and every
-- line is listed once.
Kit.checkToc(TOC)
local toc = io.open(TOC):read("*a")
check(toc:find("\n## SavedVariables: GlassHouseDB\r?\n"), "saved variables declared")
-- The publishers read these from the packaged TOC: CurseForge's webhook, and
-- the `wago` job (RELEASING.md section 1). A wrong ID uploads to another project.
check(toc:find("\n## X%-Curse%-Project%-ID: 1857732\r?\n"), "the CurseForge project ID")
check(toc:find("\n## X%-Wago%-ID: qGYB5gNg\r?\n"), "the Wago project ID")
eq(tocFiles()[#tocFiles()], "GlassHouse.lua", "the bootstrap loads last")

-- A fresh install starts an empty account-wide table.
local GH = loadAddon()
eq(type(GlassHouseDB), "table", "GlassHouseDB made at ADDON_LOADED")
eq(GlassHouseDB.version, 1, "  with its shape version")
eq(GH.db, GlassHouseDB, "  and the addon holds it")
eq(GH.VERSION, "dev", "the version comes from the TOC metadata")

done("test_toc")
