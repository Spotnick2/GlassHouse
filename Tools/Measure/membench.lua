-- Memory of candidate price-DB layouts in Lua 5.1, fed with the owner's real Auctionator data
-- (docs/PLAN.md "Measured"; Tools/Measure/README.md has the steps).
-- usage: lua membench.lua prices.tsv
-- Caveats: the reference lua.exe is 32-bit (the client is 64-bit), and the string-keyed layouts
-- (A-C) share their key strings with the loaded input rows, so they under-count by the keys'
-- own size (~30 B each). The packed-number layout (G) is the one docs/PLAN.md chose.
local path = arg[1]
local rows = {}
for line in io.lines(path) do
  local k, m, hist = line:match("^([^\t]*)\t([^\t]*)\t(.*)$")
  local h = {}
  for d, p, q in hist:gmatch("(%d+):(%d+):(%d+)") do h[#h + 1] = { tonumber(d), tonumber(p), tonumber(q) } end
  rows[#rows + 1] = { k, tonumber(m), h }
end
local N = #rows

local function measure(name, build)
  collectgarbage("collect"); collectgarbage("collect")
  local before = collectgarbage("count")
  local db = build()
  collectgarbage("collect"); collectgarbage("collect")
  local after = collectgarbage("count")
  print(string.format("%-58s %8.0f KB  %6.0f B/key", name, after - before, (after - before) * 1024 / N))
  return db
end

-- 14-day synthetic history: real days extended to 14 entries per key (worst case: seen every day)
local function hist14(h)
  local out, last = {}, h[#h] or { 2531, 100, 1 }
  for i = 1, 14 do out[i] = { last[1] - 14 + i, last[2] + i, last[3] } end
  return out
end

for _, mode in ipairs({ "real", "14d" }) do
  print("== history: " .. (mode == "real" and "as saved (mean 2.5 days)" or "14 days per key (worst case)"))
  local H = function(r) return mode == "real" and r[3] or hist14(r[3]) end

  local A = measure("A  Auctionator shape {m,h={},a={},l={}} day-string keys", function()
    local db = {}
    for _, r in ipairs(rows) do
      local e = { m = r[2], h = {}, a = {}, l = {} }
      for _, x in ipairs(H(r)) do e.h[tostring(x[1])] = x[2]; e.a[tostring(x[1])] = x[3] end
      db[r[1]] = e
    end
    return db
  end); A = nil

  local B = measure("B  {m,seen,q,histString} array table", function()
    local db = {}
    for _, r in ipairs(rows) do
      local parts = {}
      for _, x in ipairs(H(r)) do parts[#parts + 1] = x[1] .. ":" .. x[2] .. ":" .. x[3] end
      db[r[1]] = { r[2], 1700000000, 1, table.concat(parts, ",") }
    end
    return db
  end); B = nil

  local C = measure("C  one string per key 'm|seen|q|hist'", function()
    local db = {}
    for _, r in ipairs(rows) do
      local parts = {}
      for _, x in ipairs(H(r)) do parts[#parts + 1] = x[1] .. ":" .. x[2] .. ":" .. x[3] end
      db[r[1]] = r[2] .. "|1700000000|1|" .. table.concat(parts, ",")
    end
    return db
  end); C = nil

  local D = measure("D  C + numeric keys (id, id*2^16+suffix), no key strings", function()
    local db = {}
    for _, r in ipairs(rows) do
      local id, sfx = r[1]:match("(%d+):?(%d*)$")
      local key = tonumber(id) + (sfx ~= "" and tonumber(sfx) * 2 ^ 20 or 0)
      local parts = {}
      for _, x in ipairs(H(r)) do parts[#parts + 1] = x[1] .. ":" .. x[2] .. ":" .. x[3] end
      db[key] = r[2] .. "|1700000000|1|" .. table.concat(parts, ",")
    end
    return db
  end); D = nil

  local E = measure("E  D, current price only (history in a separate lazy blob)", function()
    local db = {}
    for _, r in ipairs(rows) do
      local id, sfx = r[1]:match("(%d+):?(%d*)$")
      local key = tonumber(id) + (sfx ~= "" and tonumber(sfx) * 2 ^ 20 or 0)
      db[key] = r[2] .. "|1700000000|1"
    end
    return db
  end); E = nil

  local G = measure("G  numeric key -> one packed number (price*2^16+day)", function()
    local db = {}
    for _, r in ipairs(rows) do
      local id, sfx = r[1]:match("(%d+):?(%d*)$")
      local key = tonumber(id) + (sfx ~= "" and tonumber(sfx) * 2 ^ 20 or 0)
      db[key] = r[2] * 65536 + 2531
    end
    return db
  end); G = nil

  local G2 = measure("G2 G + second table: smoothed value per key", function()
    local db, avg = {}, {}
    for _, r in ipairs(rows) do
      local id, sfx = r[1]:match("(%d+):?(%d*)$")
      local key = tonumber(id) + (sfx ~= "" and tonumber(sfx) * 2 ^ 20 or 0)
      db[key] = r[2] * 65536 + 2531; avg[key] = r[2]
    end
    return { db, avg }
  end); G2 = nil

  local S = measure("S  saved-form: whole partition as one string blob", function()
    local parts = {}
    for _, r in ipairs(rows) do parts[#parts + 1] = r[1] .. "=" .. r[2] .. "," .. 2531 end
    return table.concat(parts, ";")
  end); S = nil

  local F = measure("F  D, base itemIDs only (no suffix keys)", function()
    local db = {}
    for _, r in ipairs(rows) do
      if not r[1]:find("^gr:") then
        local parts = {}
        for _, x in ipairs(H(r)) do parts[#parts + 1] = x[1] .. ":" .. x[2] .. ":" .. x[3] end
        db[tonumber(r[1]:match("(%d+)$"))] = r[2] .. "|1700000000|1|" .. table.concat(parts, ",")
      end
    end
    return db
  end); F = nil
end
print("keys:", N)
