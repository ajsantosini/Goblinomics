local _, ns = ...
local function positive(x)
    return type(x) == "number" and x > 0 and x < math.huge
end

-- Store only the five cheapest distinct unit prices, but count every visible unit.
function ns.addLevel(levels, price, qty)
    for i, level in ipairs(levels) do
        if price == level[1] then
            level[2] = level[2] + qty
            return
        elseif price < level[1] then
            table.insert(levels, i, {price, qty})
            levels[6] = nil
            return
        end
    end
    if #levels < 5 then levels[#levels + 1] = {price, qty} end
end

function ns.consume(rows, raw, summary, sweep)
    if type(raw) ~= "table" then return end
    local id, qty, price
    if summary then
        id = raw.itemKey and raw.itemKey.itemID
        qty, price = raw.totalQuantity, raw.minPrice
    else
        local info = raw.replicateInfo or raw.auctionInfo
        if not info then return end
        id = info[17] or tonumber((raw.itemLink or ""):match("item:(%d+)"))
        qty = info[3]
        if positive(qty) and positive(info[10]) then price = info[10] / qty end
    end
    if not positive(id) or not positive(qty) or not positive(price) then return end
    if sweep then ns.observe(sweep, id, qty, price, raw) end
    if not ns.items[id] then return end
    local row = rows[id]
    if not row then
        row = {min = price, qty = 0}
        if not summary then row.levels = {} end
        rows[id] = row
    end
    row.min = math.min(row.min, price)
    row.qty = row.qty + qty
    if row.levels then ns.addLevel(row.levels, price, qty) end
end

function ns.fojjiRows(store, stamp)
    local rows = {}
    for id in pairs(ns.items) do
        local item = store.items[id]
        if item and item.t == stamp and positive(item.min) and positive(item.n) then
            rows[id] = {min = item.min, qty = item.n, lowerBound = item.atLeast or nil,
                fair = item.fair}
        end
    end
    return rows
end

function ns.market(key)
    local markets = ForeverGoldLabDB.markets
    if not markets[key] then markets[key] = {daily = {}, scans = {}} end
    return markets[key]
end

function ns.save(key, source, stamp, rows, partial, observedMarket, native)
    -- Even an empty result supersedes the previous quote for every tracked item.
    local scans = ns.market(key).scans
    local list = scans[source] or {}
    for i = #list, 1, -1 do
        if list[i].at == stamp then return end
    end
    list[#list+1] = {at = stamp, rows = rows, partial = partial or nil, observedMarket = observedMarket, native = native}
    if #list > 500 then table.remove(list, 1) end
    scans[source] = list
end

local function merge(day,id,low,high,qty)
    local old=day[id]
    day[id]={low=math.min(old and old.low or low,low),high=math.max(old and old.high or high,high),
        peakQty=math.max(old and old.peakQty or 0,qty or 0)}
end

function ns.dayEpoch()
    return Auctionator and Auctionator.Constants and Auctionator.Constants.SCAN_DAY_0
        or time({year=2020,month=1,day=1,hour=0,min=0,sec=0})
end

function ns.nativeDay(s)
    local market=ns.market(s.key)
    local day=math.floor((s.at-s.epoch)/86400)
    local staged={}
    for id,prices in pairs(market.nativeDays and market.nativeDays[day] or {}) do staged[id]=prices end
    s.daily=staged
    s.snapshot={at=s.at,day=day,items={}}
end

-- Stage compact price records until the whole scan is ready. Never save owner names or auction IDs.
function ns.recordNative(s,item,q)
    local id,ask=item.id,math.ceil(q.min)
    s.snapshot.items[id]=string.format("%.0f %.0f %d %d %d",ask,q.qty,item.classID,item.subclass or 0,item.quality)
    local low,high,peak=ask,ask,q.qty
    if s.daily[id] then
        local a,b,c=s.daily[id]:match("^(%d+) (%d+) (%d+)$")
        low,high,peak=math.min(tonumber(a),ask),math.max(tonumber(b),ask),math.max(tonumber(c),q.qty)
    end
    s.daily[id]=string.format("%.0f %.0f %.0f",low,high,peak)
end

function ns.publishNative(s)
    local m,book=ns.market(s.key),s.snapshot
    local day,stamp=book.day,s.epoch+book.day*86400
    m.nativeDays=m.nativeDays or {}
    m.nativeBooks=m.nativeBooks or {}
    m.nativeDays[day]=s.daily
    for d in pairs(m.nativeDays) do if d<day-14 then m.nativeDays[d]=nil end end
    table.insert(m.nativeBooks,book)
    if #m.nativeBooks>4 then table.remove(m.nativeBooks,1) end
    m.daily[stamp]=m.daily[stamp] or {}
    for id,q in pairs(s.rows) do
        if book.items[id] then
            merge(m.daily[stamp],id,math.ceil(q.min),math.ceil(q.min),q.qty)
        else
            s.rows[id]=nil
        end
    end
    for t in pairs(m.daily) do if t<s.at-90*86400 then m.daily[t]=nil end end
    ns.save(s.key,"listings",s.at,s.rows,nil,nil,true)
    s.snapshot,s.daily,s.rows=nil,nil,nil
end

function ns.daily(key, database, epoch)
    local daily = ns.market(key).daily
    local cutoff = time() - 90 * 86400
    for day in pairs(daily) do
        if day < cutoff then daily[day] = nil end
    end
    for id in pairs(ns.items) do
        for _, data in ipairs(database:GetPriceHistory(tostring(id))) do
            local day = epoch + data.rawDay * 86400
            if day >= cutoff and positive(data.minSeen) and positive(data.maxSeen) then
                daily[day] = daily[day] or {}
                merge(daily[day],id,data.minSeen,data.maxSeen,data.available)
            end
        end
    end
end
