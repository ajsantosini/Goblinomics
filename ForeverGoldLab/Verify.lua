local _, ns = ...
local MARKET = "PvP Alliance"
local THROTTLE, SETTLE_SECONDS, TIMEOUT, MAX_AGE = 3, 1, 15, 60
local BATCH_ROWS, BATCH_MS = 250, 2
local LINK_SUFFIX, LINK_BONUS_COUNT = 7, 13
local scanning = {waiting=true, reading=true, evaluating=true}
local check, lastSent, events
local step

local function secret(value)
    return issecretvalue and issecretvalue(value)
end

local function is(value, want)
    return not secret(value) and value==want
end

local function whole(n)
    return not secret(n) and type(n)=="number" and n>=0 and n<=9007199254740991 and n%1==0
end

local function positive(n)
    return whole(n) and n>0
end

local function marketIssue()
    if not ns.auctionOpen() then return "Open the auction house first." end
    if ns.nativeMarket()~=MARKET or ns.marketKey()~=MARKET then return "Price checks require US PvP Alliance." end
    if ns.blockedByOtherScan() then return "Another auction scan is pending or active." end
    if scanning[(ns.scanStatus())] or ns.marketPending() then return "Wait for the auction scan to finish." end
end

local function unavailable()
    if InCombatLockdown and InCombatLockdown() then return "Cannot check prices in combat." end
    return marketIssue()
end

local function fail(c, message)
    if check==c then check={id=c.id,phase="failed",message=message,at=time()} end
end

local function live()
    local c=check
    if not c or c.phase=="failed" then return c end
    local ok,reason=pcall(marketIssue)
    local age=time()-c.at
    if not ok then fail(c,"Auction status unavailable.")
    elseif reason then fail(c,reason)
    elseif c.phase=="waiting" and (age<0 or age>=TIMEOUT) then fail(c,"Price check timed out.")
    elseif c.phase=="verified" and (age<0 or age>=MAX_AGE) then fail(c,"Price check expired. Check again.") end
    return check
end

local function plainKey(key, id)
    if secret(key) or type(key)~="table" then return false end
    return is(key.itemID,id) and is(key.itemSuffix,0) and is(key.battlePetSpeciesID,0)
        and is(key.itemLevel,0)
end

local function metadata(key)
    local info=C_AuctionHouse.GetItemKeyInfo(key)
    if secret(info) or type(info)~="table" or not is(info.isPet,false) or not is(info.isEquipment,false)
        or secret(info.itemName) or type(info.itemName)~="string" or info.itemName==""
        or secret(info.isCommodity) or type(info.isCommodity)~="boolean" then return end
    return info
end

local function plainLink(link, id)
    local text=not secret(link) and type(link)=="string" and link:match("item:([^|]*)")
    if not text then return false end
    local fields={}
    for field in (text..":"):gmatch("([^:]*):") do fields[#fields+1]=field end
    local suffix,bonuses=fields[LINK_SUFFIX],fields[LINK_BONUS_COUNT] or ""
    return tonumber(fields[1])==id and (suffix=="" or suffix=="0") and (bonuses=="" or bonuses=="0")
end

local function coverage(c)
    local full,count,units
    if c.commodity then
        full=C_AuctionHouse.HasFullCommoditySearchResults(c.id)
        count=C_AuctionHouse.GetNumCommoditySearchResults(c.id)
        units=C_AuctionHouse.GetCommoditySearchResultsQuantity(c.id)
    else
        full=C_AuctionHouse.HasFullItemSearchResults(c.itemKey)
        count=C_AuctionHouse.GetNumItemSearchResults(c.itemKey)
        units=C_AuctionHouse.GetItemSearchResultsQuantity(c.itemKey)
    end
    if not is(C_AuctionHouse.HasSearchResults(c.itemKey),true) then return nil,"Listings did not load. Try again." end
    if not is(full,true) then return nil,"Not every listing loaded. Check this price in the auction house." end
    if not whole(count) or not whole(units) then return nil,"Listing totals unavailable." end
    return count,units
end

local function bidOnly(info)
    return is(info.buyoutAmount,0)
        or (is(info.buyoutAmount,nil) and (positive(info.bidAmount) or positive(info.minBid)))
end

local function readRow(c, index)
    local info
    if c.commodity then
        info=C_AuctionHouse.GetCommoditySearchResultInfo(c.id,index)
    else
        info=C_AuctionHouse.GetItemSearchResultInfo(c.itemKey,index)
    end
    if secret(info) or type(info)~="table" or not positive(info.quantity) then return nil,"Unreadable listing." end
    if is(info.containsOwnerItem,true) or is(info.containsAccountItem,true) then
        return nil,"Results include your own listings."
    end
    if not is(info.containsOwnerItem,false) or not is(info.containsAccountItem,false) then
        return nil,"Listing ownership unavailable."
    end
    if c.commodity then
        if not is(info.numOwnerItems,0) then return nil,"Listing ownership unavailable." end
        if not is(info.itemID,c.id) then return nil,"Listing does not match this item." end
        if not positive(info.unitPrice) then return nil,"Unreadable price." end
        return info.quantity,info.unitPrice
    end
    if not plainKey(info.itemKey,c.id) or not plainLink(info.itemLink,c.id) then
        return nil,"Item variant differs or is unavailable."
    end
    local buyout=info.buyoutAmount
    if bidOnly(info) then return info.quantity end
    if not positive(buyout) then return nil,"Unreadable price." end
    -- Item search groups single auctions by price. Replicate rows use stack totals instead.
    return info.quantity,buyout
end

local function run(c)
    if c~=check or c.phase~="waiting" then return end
    if not pcall(step,c) then fail(c,"Could not read the listings.") end
end

local function later(c, delay)
    C_Timer.After(delay,function() run(c) end)
end

step=function(c)
    if live()~=c then return end
    if not c.updated then return later(c,SETTLE_SECONDS) end
    if InCombatLockdown and InCombatLockdown() then return fail(c,"Cannot check prices in combat.") end
    if c.seen~=c.updates then
        c.seen,c.read=c.updates,nil
        c.message="Waiting for listings to settle."
        return later(c,SETTLE_SECONDS)
    end
    local info=metadata(c.itemKey)
    if not info or info.itemName~=c.name or info.isCommodity~=c.commodity then
        return fail(c,"Item details changed. Check again.")
    end
    local count,units=coverage(c)
    if not count then return fail(c,units) end
    local read=c.read
    if not read then
        read={count=count,units=units,cursor=1,seen=0.0,qty=0.0,levels={}}
        c.read=read
    elseif count~=read.count or units~=read.units then
        return fail(c,"Listings changed while reading. Check again.")
    end
    local start=debugprofilestop and debugprofilestop()
    for index=read.cursor,math.min(read.cursor+BATCH_ROWS-1,count) do
        local qty,price=readRow(c,index)
        if not qty then return fail(c,price) end
        read.seen=read.seen+qty
        if price then
            read.qty=read.qty+qty
            ns.addLevel(read.levels,price,qty)
        end
        read.cursor=index+1
        if start and debugprofilestop()-start>=BATCH_MS then break end
    end
    if read.cursor<=count then
        c.message=string.format("Reading %d / %d",read.cursor-1,count)
        return later(c,0)
    end
    if read.seen~=units then
        return fail(c,string.format("Listings show %d units, expected %d.",read.seen,units))
    end
    if not read.levels[1] then return fail(c,"No buyout listings found.") end
    local finalCount,finalUnits=coverage(c)
    if finalCount~=count or finalUnits~=units or c.seen~=c.updates then
        return fail(c,"Listings changed while reading. Check again.")
    end
    if check~=c then return end
    check={id=c.id,phase="verified",at=c.received,acceptsReplies=true,
        message=string.format("Checked %d %s.",count,count==1 and "listing" or "listings"),
        row={min=read.levels[1][1],qty=read.qty,levels=read.levels,stack=not c.commodity and 1 or nil}}
end

local function onEvent(_, event, ref, auctionID)
    local c=check
    if not c or not c.acceptsReplies then return end
    if event=="COMMODITY_PURCHASE_SUCCEEDED" or event=="AUCTION_HOUSE_PURCHASE_COMPLETED" then
        return fail(c,"A purchase may have changed this price. Check again.")
    end
    if secret(ref) then return fail(c,"Unreadable search update.") end
    local id=ref
    if type(ref)=="table" then id=ref.itemID end
    if not is(id,c.id) then return end
    if c.phase=="verified" or event=="ITEM_SEARCH_RESULTS_ADDED" or event=="COMMODITY_SEARCH_RESULTS_ADDED"
        or event=="ITEM_PURCHASED" or event=="COMMODITY_PURCHASED" then
        return fail(c,"Listings updated. Check again.")
    end
    if event=="AUCTION_HOUSE_NEW_RESULTS_RECEIVED" then
        if not plainKey(ref,c.id) then return end
        if not c.received then
            c.received=time()
            ns.retireQuote(MARKET,c.id,c.received)
        end
        c.updated=false
        return
    elseif c.commodity and event=="COMMODITY_SEARCH_RESULTS_UPDATED" and is(ref,c.id) then
        c.updated=true
    elseif not c.commodity and event=="ITEM_SEARCH_RESULTS_UPDATED" and plainKey(ref,c.id) and is(auctionID,nil) then
        c.updated=true
    else return end
    if not c.received then return end
    c.updates=c.updates+1
    if c.updates==1 then run(c) end
end

local function listen()
    if events then return end
    local listener=CreateFrame("Frame")
    for _,event in ipairs({"AUCTION_HOUSE_NEW_RESULTS_RECEIVED","ITEM_SEARCH_RESULTS_UPDATED","COMMODITY_SEARCH_RESULTS_UPDATED",
        "ITEM_SEARCH_RESULTS_ADDED","COMMODITY_SEARCH_RESULTS_ADDED","ITEM_PURCHASED",
        "COMMODITY_PURCHASED","COMMODITY_PURCHASE_SUCCEEDED","AUCTION_HOUSE_PURCHASE_COMPLETED"}) do
        listener:RegisterEvent(event)
    end
    listener:SetScript("OnEvent",onEvent)
    events=listener
end

local function supported()
    return C_AuctionHouse.IsThrottledMessageSystemReady and C_AuctionHouse.MakeItemKey
        and C_AuctionHouse.GetItemKeyInfo and C_AuctionHouse.HasSearchResults
        and C_AuctionHouse.HasFullItemSearchResults and C_AuctionHouse.HasFullCommoditySearchResults
        and C_AuctionHouse.GetNumItemSearchResults and C_AuctionHouse.GetNumCommoditySearchResults
        and C_AuctionHouse.GetItemSearchResultsQuantity and C_AuctionHouse.GetCommoditySearchResultsQuantity
        and C_AuctionHouse.GetItemSearchResultInfo and C_AuctionHouse.GetCommoditySearchResultInfo
        and C_Timer and C_Timer.After
end

local function start(id)
    if type(id)~="number" or not ns.items[id] then return false,"Item outside watchlist." end
    local prior=live()
    if prior and prior.phase=="waiting" then return false,"Price check already in progress." end
    local reason=unavailable()
    if reason then return false,reason end
    local now=time()
    if lastSent and now-lastSent<THROTTLE then
        return false,"Wait a few seconds between price checks."
    end
    if not supported() then return false,"Price checks unavailable on this client." end
    if not is(C_AuctionHouse.IsThrottledMessageSystemReady(),true) then
        return false,"Auction house busy. Try again shortly."
    end
    local key=C_AuctionHouse.MakeItemKey(id)
    if not plainKey(key,id) then return false,"Item details unavailable." end
    local info=metadata(key)
    if not info then return false,"Item details unavailable. Check again later." end
    listen()
    local c={id=id,itemKey=key,commodity=info.isCommodity,phase="waiting",message="Checking current listings.",
        name=info.itemName,at=now,updates=0,seen=0}
    C_Timer.After(TIMEOUT,function()
        if c~=check or c.phase~="waiting" then return end
        local reason="No reply from the auction house. Try again."
        if c.received and c.updated then reason="Listings did not settle in time. Try again."
        elseif c.received or c.updated then reason="Incomplete AH reply. Check listings manually." end
        fail(c,reason)
    end)
    check,lastSent=c,now
    if C_AuctionHouse.SendSearchQuery(key, {}, true)==false then
        fail(c,"Auction house declined the search.")
        return false,check.message
    end
    if check~=c then return false,"Price check cancelled." end
    c.acceptsReplies=true
    return true,c.message
end

function ns.requestVerification(id)
    local before=check
    local ok,accepted,message=pcall(start,id)
    if ok then return accepted,message end
    message="Could not start the price check."
    if check and check~=before then fail(check,message) end
    return false,message
end

function ns.verification()
    local c=live()
    if not c then return end
    local row
    if c.row then
        row={min=c.row.min,qty=c.row.qty,stack=c.row.stack,levels={}}
        for i,level in ipairs(c.row.levels) do row.levels[i]={level[1],level[2]} end
    end
    return {id=c.id,key=MARKET,phase=c.phase,message=c.message,at=c.at,row=row}
end

function ns.clearVerification()
    check=nil
end
