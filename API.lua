-- API.lua: the prices for other addons. The contract is docs/API.md: version 1
-- keeps its names, arguments and meaning; a breaking change is a version 2
-- beside it.

local ADDON = ...
GlassHouse = GlassHouse or {}
local GH = GlassHouse
local Store = GH.Store

local API = { version = 1 }
GH.API = API

local function getPrice(item)
    local p = Store.Partition()
    if not p then return nil end
    local base, variant = Store.KeysFor(item)
    if not base then return nil end
    if variant then
        local copper, b = Store.Get(p, variant)
        if copper and b then return copper, b.t, true, b.src end
    end
    local copper, b = Store.Get(p, base)
    if not (copper and b) then return nil end
    return copper, b.t, variant == nil, b.src
end

-- copper, seenAt (server time), exact, source; nil when there is no price.
-- Never raises an error.
function API.GetPrice(item)
    local ok, copper, seenAt, exact, source = pcall(getPrice, item)
    if not ok then return nil end
    return copper, seenAt, exact, source
end

-- marketCopper, quantity, auctions, seenAt of an item (its base key: a
-- variant's link gives its item's figures); nil without stats. marketCopper
-- is nil when saturated (over ~163x the lowest). Never raises an error.
local function getMarket(item)
    local p = Store.Partition()
    if not p then return nil end
    local base = Store.KeysFor(item)
    if not base then return nil end
    local market, q, a, b = Store.GetStats(p, base)
    if not q then return nil end
    return market, q, a, b and b.t
end

function API.GetMarket(item)
    local ok, market, q, a, seenAt = pcall(getMarket, item)
    if not ok then return nil end
    return market, q, a, seenAt
end

-- seenAt, source of the newest prices in this character's auction house.
function API.GetLastScan()
    local p = Store.Partition()
    local b = p and Store.Newest(p)
    if not b then return nil end
    return b.t, b.src
end

local callbacks = {}

-- fn("PRICES_UPDATED") after prices change; the same owner again replaces it.
function API.RegisterCallback(owner, fn)
    if owner == nil or type(fn) ~= "function" then return false end
    callbacks[owner] = fn
    return true
end

function API.UnregisterCallback(owner)
    if owner ~= nil then callbacks[owner] = nil end
end

-- A writer published partition p's new prices. Only this character's
-- partition is announced: another's (an import) changes none of its prices.
-- Each callback is protected: an error goes to the error handler.
function GH.Publish(p)
    if p ~= Store.Partition() then return end
    local list = {}
    for _, fn in pairs(callbacks) do list[#list + 1] = fn end
    for _, fn in ipairs(list) do
        local ok, err = pcall(fn, "PRICES_UPDATED")
        if not ok then
            local handler = geterrorhandler and geterrorhandler()
            if handler then handler(err) end
        end
    end
end
