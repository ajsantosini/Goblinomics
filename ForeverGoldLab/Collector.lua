local _, ns = ...
local frame = CreateFrame("Frame")
local atrReady, fojjiReady, lastError
local atHouse, openedAt, externalScan = false, nil, nil
local function guarded(label, fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then lastError = label .. ": " .. tostring(err) end
    return ok
end

function ns.nativeMarket()
    local region = GetCurrentRegion and GetCurrentRegion()
    local name = GetCurrentRegionName and GetCurrentRegionName()
    if (region and region~=1) or (name and name~="" and name~="US") or not (region==1 or name=="US") then return end
    local rule = Enum and Enum.GameRule
    local active = C_GameRules and C_GameRules.IsGameRuleActive
    if not (rule and active and rule.PvPRuleset and rule.RPRuleset and active(rule.PvPRuleset))
        or active(rule.RPRuleset) or (rule.HardcoreRuleset and active(rule.HardcoreRuleset)) then return end
    if RegionalUniqueNamesEnabled and not RegionalUniqueNamesEnabled() then return end
    if UnitFactionGroup("player")=="Alliance" then return "PvP Alliance" end
end

local function marketKey()
    local key=Auctionator and Auctionator.State and Auctionator.State.CurrentRealm
    if key and key~="" then
        if key=="PvP Alliance" and (GetCurrentRegion or GetCurrentRegionName) and C_GameRules then
            return ns.nativeMarket()
        end
        return key
    end
    return ns.nativeMarket()
end
ns.marketKey=marketKey

function ns.auctionOpen()
    return atHouse and (not AuctionHouseFrame or AuctionHouseFrame:IsShown())
end

local function auctionatorPending()
    local config=Auctionator and Auctionator.Config
    local options=config and config.Options
    local browser=Auctionator and Auctionator.State and Auctionator.State.IncrementalScanFrameRef
    return browser and browser.IsAutoscanReady and options and config.Get
        and config.Get(options.AUTOSCAN) and not config.Get(options.REPLICATE_SCAN)
        and browser:IsAutoscanReady()
end

function ns.blockedByOtherScan()
    if openedAt and time()-openedAt<3 then
        local ok,pending=pcall(auctionatorPending)
        if ok and pending then return true end
    end
    local ah=FojjiCoreNS and FojjiCoreNS.Auctions
    return (externalScan and time()-externalScan<300) or (ah and ah.Scanning and ah.Scanning()) or false
end

local function refreshDaily()
    local key = marketKey()
    if key and Auctionator and Auctionator.Database and Auctionator.Database.GetPriceHistory then
        ns.daily(key, Auctionator.Database, ns.dayEpoch())
    end
end

function ns.commitScan(sweep,rows,done)
    if not ns.isCurrent(sweep) or sweep.key~=marketKey() or not ns.auctionOpen() then
        return false,"Market changed. Kept prior prices."
    end
    sweep.rows=rows
    return ns.finishMarket(sweep,done)
end

local function collect(raw, summary)
    ns.invalidateMarket("Waiting for scan data")
    local key = marketKey()
    if not key or type(raw) ~= "table" then
        lastError = "Auctionator scan missing market or data"
        return
    end
    local stamp, rows, cursor = time(), {}, 1
    local sweep = ns.beginMarket(key, summary, stamp)
    local function batch()
        if not ns.isCurrent(sweep) or key~=marketKey() then return end
        local stop = math.min(cursor + 499, #raw)
        for i = cursor, stop do ns.consume(rows, raw[i], summary, sweep) end
        cursor = stop + 1
        if cursor <= #raw then
            C_Timer.After(0, function()
                if not guarded("Auctionator batch", batch) then ns.invalidateMarket("Could not read this scan.") end
            end)
        else
            ns.save(key, summary and "summary" or "listings", stamp, rows)
            if not next(rows) then lastError = "No tracked items in last Auctionator scan" end
            refreshDaily()
            ns.finishMarket(sweep)
        end
    end
    batch()
end

local function connectAuctionator()
    local a = Auctionator
    if atrReady or not (a and a.EventBus) then return end
    local full = a.FullScan and a.FullScan.Events and a.FullScan.Events.ScanComplete
    local summary = a.IncrementalScan and a.IncrementalScan.Events and a.IncrementalScan.Events.ScanComplete
    local events = {}
    if full then events[#events+1] = full end
    if summary then events[#events+1] = summary end
    if #events == 0 then return end
    local stages = {}
    for _,provider in pairs({a.FullScan,a.IncrementalScan}) do
        local e = provider and provider.Events
        if e then
            for _,name in ipairs({"ScanStart","ScanFailed"}) do
                if e[name] then
                    stages[e[name]] = name=="ScanStart" and "Scan in progress" or "Scan failed. Run a new full scan."
                    events[#events+1] = e[name]
                end
            end
        end
    end
    a.EventBus:Register({ReceiveEvent = function(_, event, raw)
        ns.clearVerification()
        externalScan=stages[event]=="Scan in progress" and time() or nil
        ns.cancelScan("Auctionator started another scan.")
        if stages[event] then ns.invalidateMarket(stages[event]) return end
        if not guarded("Auctionator", collect, raw, event == summary) then ns.invalidateMarket("Could not read this scan.") end
    end}, events)
    atrReady = true
end

local function connectFojji()
    local ah = FojjiCoreNS and FojjiCoreNS.Auctions
    if fojjiReady or not (ah and ah.OnChange and ah.Store and ah.Scanning) then return end
    local connectedAt = time()
    local function read()
        if ah.Scanning() then return end
        local side = UnitFactionGroup("player")
        if side ~= "Alliance" and side ~= "Horde" then return end
        local realm = GetRealmName() or ""
        local storeKey = realm .. "-" .. side
        local stores = FojjiCoreDB and FojjiCoreDB.auctions
        if not (stores and stores[storeKey]) then return end
        local store = ah.Store()
        local stamp = math.max(store.scanned or 0, store.partial or 0)
        if stamp <= 0 then return end
        -- A blank realm in Fojji's cache cannot establish the Auctionator ruleset.
        local observedMarket = stamp > connectedAt and marketKey() or nil
        ns.save("Fojji " .. storeKey, "fojji", stamp, ns.fojjiRows(store, stamp), store.partial == stamp, observedMarket)
    end
    ah.OnChange(function()
        ns.clearVerification()
        guarded("Fojji", read)
    end)
    fojjiReady = true
    read()
end

local function connect()
    guarded("Auctionator connection", connectAuctionator)
    guarded("Fojji connection", connectFojji)
    guarded("Daily history", refreshDaily)
end

local function count(t)
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n
end

local function status(msg)
    local id = tonumber(msg)
    if id and not ns.items[id] then print("Goblinomics: item outside watchlist") return end
    print("Goblinomics | " .. count(ns.items) .. " items | Auctionator " ..
        (atrReady and "connected" or "offline") .. " | Fojji " .. (fojjiReady and "connected" or "offline"))
    local phase,message,left=ns.scanStatus()
    print("Native scan | "..(marketKey() or "unconfirmed market").." | "..phase.." | "..message..
        (left>0 and string.format(" | %d:%02d cooldown",math.floor(left/60),left%60) or ""))
    local check=ns.verification()
    if check then print("Item check | "..ns.items[check.id].." | "..check.message) end
    if phase=="idle" and ForeverGoldLabDB.lastListingWarning then
        print("Previous scan | "..ForeverGoldLabDB.lastListingWarning)
    end
    if lastError then print("Last warning: " .. lastError) end
    for key, market in pairs(ForeverGoldLabDB.markets) do
        print(key .. " | " .. count(market.daily) .. " daily records")
        if id then
            local newest
            for day, items in pairs(market.daily) do
                if items[id] and (not newest or day > newest) then newest = day end
            end
            if newest then
                local row = market.daily[newest][id]
                print(ns.items[id] .. date(" %m/%d", newest) ..
                    string.format(" daily lows %.4fg to %.4fg", row.low / 10000, row.high / 10000))
            end
        end
        for source, list in pairs(market.scans) do
            local shown = 0
            for i = #list, 1, -1 do
                local scan = list[i]
                local row = id and scan.rows[id]
                if not id or row then
                    local detail = count(scan.rows) .. " items"
                    if row then
                        detail = ns.items[id] .. " " .. string.format("%.4fg", row.min / 10000)
                            .. " x" .. row.qty .. (row.lowerBound and "+" or "")
                    end
                    print(source .. (scan.observedMarket and " " .. scan.observedMarket or "") ..
                        " (" .. #list .. ") " .. date("%m/%d %H:%M", scan.at) ..
                        (scan.partial and " partial " or " ") .. detail)
                    shown = shown + 1
                    if not id or shown == 5 then break end
                end
            end
        end
    end
end

function ns.openDashboard(market)
    if not guarded(market and "Market" or "Dashboard", ns.toggle, marketKey, market) then
        print("Goblinomics: "..lastError)
    end
end

local attachPending
local function updateMenu()
    if atHouse and not AuctionHouseFrame then return end
    if attachPending then
        frame:UnregisterEvent("ADDON_LOADED")
        attachPending=false
    end
    guarded("Auction menu", ns.setAuctionMenu, atHouse)
end

frame:RegisterEvent("PLAYER_LOGIN")
frame:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_LOGIN" then
        ForeverGoldLabDB = ForeverGoldLabDB or {version = 1, markets = {}}
        if ForeverGoldLabDB.version ~= 1 or type(ForeverGoldLabDB.markets) ~= "table" then
            print("Goblinomics: unknown database format, collection disabled")
            return
        end
        SLASH_FOREVERGOLDLAB1 = "/gob"
        SLASH_FOREVERGOLDLAB2 = "/goblinomics"
        SLASH_FOREVERGOLDLAB3 = "/fgl"
        SlashCmdList.FOREVERGOLDLAB = function(msg)
            msg=msg:lower():match("^%s*(.-)%s*$")
            local action,id=msg:match("^(%a+)%s*(%d*)$")
            if msg == "" or msg == "dashboard" then
                ns.openDashboard()
            elseif msg=="scan" then
                local _,message=ns.requestScan()
                print("Goblinomics: "..message)
            elseif action=="verify" then
                local _,message=ns.requestVerification(tonumber(id))
                print("Goblinomics: "..message)
            elseif action=="buy" or action=="sell" then
                if not guarded("Trade",ns.showTrade,tonumber(id),action) then print("Goblinomics: "..lastError) end
            elseif msg == "export" then
                if not guarded("Export", ns.export, marketKey) then print("Goblinomics: " .. lastError) end
            elseif msg == "market" then
                ns.openDashboard(true)
            else
                status(msg)
            end
        end
        frame:RegisterEvent("PLAYER_ENTERING_WORLD")
        frame:RegisterEvent("AUCTION_HOUSE_SHOW")
        frame:RegisterEvent("AUCTION_HOUSE_CLOSED")
        atHouse=AuctionHouseFrame and AuctionHouseFrame:IsShown() or false
        if atHouse then openedAt=time() updateMenu() end
        connect()
    elseif event == "ADDON_LOADED" then
        updateMenu()
    elseif event == "AUCTION_HOUSE_CLOSED" then
        atHouse,openedAt,externalScan=false,nil,nil
        ns.clearVerification()
        updateMenu()
        ns.cancelScan("Auction house closed.")
        ns.invalidateMarket("Open the AH and scan to refresh prices.")
        if ns.closeTrade then ns.closeTrade() end
        guarded("Daily history", refreshDaily)
    else
        if event=="AUCTION_HOUSE_SHOW" then
            atHouse,openedAt=true,time()
            if AuctionHouseFrame then
                updateMenu()
            elseif not attachPending then
                attachPending=true
                frame:RegisterEvent("ADDON_LOADED")
                if C_Timer and C_Timer.After then C_Timer.After(0,updateMenu) end
            end
        end
        connect()
    end
end)
