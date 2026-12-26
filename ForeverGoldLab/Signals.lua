local _, ns = ...
local DAY = 86400
local FIRST_DAY = 1797552000 -- 2026-12-18 UTC
local rank = {Buy = 1, Check = 2, Pass = 3, Wait = 4}

local function positive(n)
    return type(n) == "number" and n > 0 and n < math.huge
end

-- Choose once for the entire watchlist. A newer incomplete scan still supersedes old prices.
local function latestScan(markets, key)
    local latest, source
    local function consider(kind, list)
        for _, scan in ipairs(list or {}) do
            if positive(scan.at) and (kind ~= "fojji" or scan.observedMarket == key)
                and (not latest or scan.at > latest.at) then
                latest, source = scan, kind
            end
        end
    end
    local scans = markets[key] and markets[key].scans or {}
    consider("listings", scans.listings)
    consider("summary", scans.summary)
    for _, market in pairs(markets) do
        consider("fojji", market.scans and market.scans.fojji)
    end
    return latest, source
end

local function median(values)
    local sorted = {}
    for i, v in ipairs(values) do sorted[i] = v end
    table.sort(sorted)
    local middle = math.floor((#sorted + 1) / 2)
    if #sorted % 2 == 1 then return sorted[middle] end
    return sorted[middle] / 2 + sorted[middle + 1] / 2
end

local function evaluate(row, history, scan, now)
    local peaks, lastAge = {}, nil
    for age = 7, 1, -1 do
        local day = history[age] and history[age][row.id]
        if day and positive(day.low) then
            row.points[#row.points + 1] = day.low
            lastAge = age
            if positive(day.peakQty) then peaks[#peaks + 1] = day.peakQty end
        end
    end
    row.days = #row.points
    if not scan then return "Wait", "No scan for this market" end
    row.at = scan.at
    if scan.at > now or scan.at < FIRST_DAY then return "Wait", "Invalid scan date" end
    if now - scan.at > 900 then return "Wait", "Scan older than 15 minutes" end
    if scan.partial then return "Wait", "Latest scan is incomplete" end
    local quote = scan.rows and scan.rows[row.id]
    if not quote then return "Wait", "Missing from latest scan" end
    if not positive(quote.min) or not positive(quote.qty) then return "Wait", "Invalid quote" end
    row.price = quote.min
    if quote.lowerBound then return "Wait", "Supply is only a lower bound" end
    row.qty = quote.qty
    if row.days < 3 then return "Wait", "Need 3 completed days of prices" end
    if lastAge > 2 then return "Wait", "No prices in the last 2 completed days" end
    local typical, last = median(row.points), row.points[row.days]
    row.reference = math.min(typical, last)
    -- Keep 5% for AH fees and 5% as a cushion. Round the 15% ROI cap down to copper.
    local net = row.reference * 90.0 / 100
    row.cap = math.floor(row.reference * 90.0 / 115)
    row.profit = net - row.price
    row.roi = row.profit / row.price
    if last < typical * 0.85 then return "Pass", "Latest low fell over 15% below median" end
    if #peaks == 0 then return "Wait", "No supply history" end
    if row.qty > 2.0 * median(peaks) then return "Pass", "Supply over twice the usual peak" end
    if row.price > row.cap then return "Pass", "Below 15% target return" end
    if row.source ~= "verified" and row.source ~= "simulation" then
        return "Check", "Select Verify to check current listings"
    end
    local first = quote.levels and quote.levels[1]
    if not first or first[1] ~= row.price or not positive(first[2])
        or first[2] > row.qty or first[2] % 1 ~= 0 then
        return "Wait", "Unverified cheapest listing quantity"
    end
    if quote.stack then
        if not positive(quote.stack) or quote.stack%1~=0 or quote.stack>first[2] then
            return "Wait", "Invalid minimum stack size"
        end
        if quote.stack>10 then return "Pass", "Cheapest whole stack exceeds 10 units" end
        return "Buy", "One auction at the lowest price", quote.stack
    end
    return "Buy", "Meets target at cheapest listing", math.min(10, first[2])
end

local function priorDays(market, now)
    local history = {}
    for stamp, items in pairs(market and market.daily or {}) do
        if positive(stamp) and stamp >= FIRST_DAY then
            local age = math.floor((now - stamp) / DAY)
            if age >= 1 and age <= 7 then history[age] = items end
        end
    end
    return history
end

-- Advisory only. Reuse the entry rules at the time of each observation.
function ns.research(markets, key, id, now)
    local market = key and markets[key] or {}
    local seen, listings, hours, lows, exits = {}, {}, {}, {}, {}
    local start = math.max(FIRST_DAY, now - 30 * DAY)
    local function collect(list, source)
        for _, scan in ipairs(list or {}) do
            local q = scan.rows[id]
            if not seen[scan.at] and scan.at >= start and scan.at <= now
                and (source ~= "fojji" or (key and scan.observedMarket == key))
                and not scan.partial and q and not q.lowerBound and positive(q.min) then
                seen[scan.at] = true
                local t = date("*t", scan.at)
                local slot = ((t.wday + 5) % 7) * 24 + t.hour + 1
                hours[slot] = hours[slot] or {}
                table.insert(hours[slot], q.min)
                local level = q.levels and q.levels[1]
                if source == "listings" and level and level[1] == q.min and positive(level[2])
                    and positive(q.qty) and level[2] <= q.qty then
                    listings[#listings+1] = scan
                end
            end
        end
    end
    local scans = market.scans or {}
    collect(scans.listings, "listings")
    collect(scans.summary, "summary")
    for _, store in pairs(markets) do collect(store.scans and store.scans.fojji, "fojji") end
    local values, counts = {}, {}
    for slot, prices in pairs(hours) do
        counts[slot] = #prices
        hours[slot] = median(prices)
        values[#values+1] = hours[slot]
    end
    for stamp, items in pairs(market.daily or {}) do
        local age = math.floor((now-stamp)/DAY)
        if age >= 0 and age < 30 and items[id] and positive(items[id].low) then
            lows[30-age] = items[id].low
        end
    end
    table.sort(listings,function(a,b) return a.at < b.at end)
    local nextEntry, entries = 0, 0
    for index, scan in ipairs(listings) do
        if scan.at >= nextEntry then
            local row = {id=id,source="simulation",points={}}
            if evaluate(row, priorDays(market,scan.at),scan,scan.at) == "Buy" then
                entries = entries + 1
                nextEntry = scan.at + 2*DAY
                for j=index+1,#listings do
                    local later = listings[j]
                    if later.at > nextEntry then break end
                    if later.at >= scan.at + DAY then
                        exits[#exits+1] = later.rows[id].min * 0.9 / row.price - 1
                        break
                    end
                end
            end
        end
    end
    return {hours=hours, counts=counts, center=#values>0 and median(values), lows=lows,
        entries=entries, closed=#exits, roi=#exits>0 and median(exits)}
end

local function precedes(a, b)
    if a.state ~= b.state then return rank[a.state] < rank[b.state] end
    if a.roi ~= b.roi then return (a.roi or -math.huge) > (b.roi or -math.huge) end
    if a.profit ~= b.profit then return (a.profit or -math.huge) > (b.profit or -math.huge) end
    if a.name ~= b.name then return a.name < b.name end
    return a.id < b.id
end

local function signal(id,source,history,scan,now,cash)
    local row = {id=id, name=ns.items[id], source=source, points={}}
    row.state, row.reason, row.units = evaluate(row, history, scan, now)
    if row.state=="Buy" or row.state=="Check" then
        local budget=positive(cash) and math.floor(cash/20) or 0
        local stack=scan.rows[id].stack
        if cash==nil then
            row.state, row.reason, row.units = "Wait", "Cash balance unknown", nil
        elseif (stack and math.floor(stack*row.price+0.5) or row.price)>budget then
            row.state, row.reason, row.units = "Pass", "Exceeds 5% of cash", nil
        elseif row.units and not stack then
            row.units=math.min(row.units,math.floor(budget/row.price))
        end
    end
    return row
end

function ns.verifiedSignal(markets,key,now,cash)
    local check=ns.verification and ns.verification()
    if not check or check.phase~="verified" or check.key~=key or not check.row
        or check.at>now or now-check.at>=60 then return end
    local scan={at=check.at,rows={[check.id]=check.row}}
    return signal(check.id,"verified",priorDays(markets[key],now),scan,now,cash)
end

function ns.signals(markets, key, now, cash)
    local rows, history = {}, {}
    local scan, source, verified
    if markets and type(key) == "string" and key ~= "" then
        scan, source = latestScan(markets, key)
        history = priorDays(markets[key], now)
        verified = ns.verifiedSignal(markets,key,now,cash)
    end
    for id in pairs(ns.items) do
        if verified and verified.id==id then
            rows[#rows+1]=verified
        elseif scan and ns.quoteRetired(key,id,scan.at) then
            local row=signal(id,nil,history,nil,now,cash)
            row.reason="Scan price superseded. Verify again for a current price."
            rows[#rows+1]=row
        else
            rows[#rows+1]=signal(id,source,history,scan,now,cash)
        end
    end
    table.sort(rows, precedes)
    return rows
end
