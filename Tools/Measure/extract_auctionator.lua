-- extract_auctionator.lua: write Auctionator's saved CBOR price chunks out as files.
-- usage: lua extract_auctionator.lua <path to Auctionator.lua SavedVariables> <out-prefix>
-- Writes <out-prefix>_<Partition>_<n>.cbor, one per chunk (auctionator_db.py reads them).
-- The SavedVariables file runs in an empty environment; nothing else is read or written.
local src, out = arg[1], arg[2]
assert(src and out, "usage: lua extract_auctionator.lua <Auctionator.lua> <out-prefix>")
local f = assert(io.open(src, "rb"))
local code = f:read("*a")
f:close()
local fn = assert(loadstring(code))
local env = {}
setfenv(fn, env)
fn()
local db = assert(env.AUCTIONATOR_PRICE_DATABASE, "no AUCTIONATOR_PRICE_DATABASE in " .. src)
for partition, v in pairs(db) do
    if type(v) == "table" then
        for k, x in pairs(v) do
            if type(x) == "string" then
                local name = out .. "_" .. partition:gsub("%W", "") .. "_" .. k .. ".cbor"
                local o = assert(io.open(name, "wb"))
                o:write(x)
                o:close()
                print(name, #x)
            end
        end
    end
end
