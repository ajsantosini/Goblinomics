local _, ns = ...

local materials = {
    [0] = true, [3] = true, [5] = true, [6] = true,
    [7] = true, [12] = true, [15] = true,
}
local targets = {Materials = 15, Epic = 30, Gear = 25, Recipe = 35, Disenchant = 25}
local reasons = {
    Materials = "Check stack price and available units",
    Epic = "Check epic demand and competing listings",
    Gear = "Check exact gear stats and resale demand",
    Recipe = "Check recipe rarity and demand",
    Disenchant = "Check disenchant eligibility and material prices",
}

local function positive(n)
    return type(n) == "number" and n > 0 and n < math.huge
end

local function validQuote(q)
    return q and positive(q.min) and positive(q.qty) and q.qty % 1 == 0
        and (q.depth == nil or (positive(q.depth) and q.depth % 1 == 0 and q.depth <= q.qty))
end

local function median(values)
    table.sort(values)
    local mid = math.floor((#values + 1) / 2)
    if #values % 2 == 1 then return values[mid] end
    return values[mid] / 2 + values[mid + 1] / 2
end

-- Sort only local copies. The chart always describes the listed item, even for disenchant leads.
local function reference(history, id, qty, window, minimum, points)
    local lows, peaks, latest = {}, {}, window + 1
    for _, day in ipairs(history(id) or {}) do
        if positive(day.age) and day.age % 1 == 0 and day.age < latest and positive(day.low) then
            latest = day.age
            lows[#lows + 1] = day.low
            if positive(day.peakQty) then peaks[#peaks + 1] = day.peakQty end
        end
    end
    local days = #lows
    if points then
        for i = math.max(1, days - 6), days do points[#points + 1] = lows[i] end
    end
    if days < minimum or latest > 2 or #peaks == 0 then return nil, days end
    local last = lows[days]
    local typical = median(lows)
    if last < typical * 0.85 or qty > 2.0 * median(peaks) then return nil, days end
    return math.min(typical, last), days
end

-- Rare gear uses the shard for its required level.
local shards = {
    {20,10978}, {25,11084}, {30,11138}, {35,11139},
    {40,11177}, {45,11178}, {50,14343}, {60,14344},
}
local excluded = {
    INVTYPE_BODY = true, INVTYPE_TABARD = true, INVTYPE_BAG = true,
    INVTYPE_QUIVER = true, INVTYPE_AMMO = true,
}

local function materialPrice(id, quotes, history)
    local q = quotes[id]
    if not validQuote(q) then return nil end
    local ceiling = reference(history, id, q.qty, 7, 3)
    return ceiling and math.min(q.min, ceiling)
end

local function disenchant(item, quotes, history)
    local level = item.requiredLevel
    if type(level) ~= "number" or level < 0 or level % 1 ~= 0
        or not item.slot or item.slot == "" or excluded[item.slot] then return nil end
    if level <= 10 then return nil end
    for _, band in ipairs(shards) do
        if level <= band[1] then
            local shard = materialPrice(band[2], quotes, history)
            return shard and math.floor(shard + 0.5)
        end
    end
end

function ns.assess(item, quotes, history)
    if not item or not positive(item.id) or type(item.name) ~= "string" or item.name == "" then return nil end
    local q = quotes[item.id]
    if not validQuote(q) then return nil end
    local category
    if materials[item.classID] then
        category = "Materials"
    elseif item.classID == 9 then
        category = "Recipe"
    elseif (item.classID == 2 or item.classID == 4) and item.bindType == 2 then
        if item.quality == 4 then category = "Epic"
        elseif item.quality == 3 then category = "Gear" end
    end
    if not category or (category == "Epic" and item.ambiguous) then return nil end

    local points = {}
    local commodity = category == "Materials"
    local value, days = reference(history, item.id, q.qty, commodity and 7 or 14, commodity and 3 or 5, points)
    if category == "Gear" then
        -- Suffixes affect resale, but the disenchant outcome depends only on the base gear.
        if item.ambiguous then value = nil end
        local salvage = disenchant(item, quotes, history)
        if salvage and (not value or salvage > value) then
            category, value = "Disenchant", salvage
        end
    end
    if not value then return nil end
    local percent = targets[category]
    -- Reserve 5% for the auction cut and 5% for uncertainty before testing the return.
    local cap = math.floor(value * 90.0 / (100 + percent))
    if q.min > cap then return nil end
    local profit = value * 90.0 / 100 - q.min
    return {
        id = item.id, name = item.name, category = category, reason = reasons[category],
        price = q.min, qty = q.qty, depth = q.depth, reference = value, cap = cap,
        roi = profit / q.min, profit = profit, days = days, points = points, target = percent / 100,
    }
end

