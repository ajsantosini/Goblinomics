local _, ns = ...
local MARKET, COOLDOWN, TIMEOUT = "PvP Alliance", 900, 300
local SETTLE_SECONDS = 1
local scan = {phase="idle", message="Open the auction house to scan."}
local events

local function secret(value)
    return issecretvalue and issecretvalue(value)
end

local function cooldown()
    local now, left = time(), 0
    local function include(stamp)
        if type(stamp) == "number" and stamp > 0 then
            left = math.max(left, math.min(COOLDOWN, COOLDOWN + stamp - now))
        end
    end
    include(ForeverGoldLabDB and ForeverGoldLabDB.lastNativeScan)
    include(Auctionator and Auctionator.SavedState and Auctionator.SavedState.TimeOfLastReplicateScan)
    local stores = FojjiCoreDB and FojjiCoreDB.auctions
    local side = UnitFactionGroup and UnitFactionGroup("player")
    if stores and side and GetRealmName then
        local cache = stores[(GetRealmName() or "").."-"..side]
        include(cache and cache.fullAt)
    end
    return math.ceil(left)
end

function ns.scanStatus()
    return scan.phase, scan.sweep and scan.sweep.message or scan.message, cooldown()
end

function ns.cancelScan(reason)
    if not scan.sweep then return end
    local sweep = scan.sweep
    scan = {phase="failed",message=reason or "Scan cancelled."}
    if ns.isCurrent(sweep) then ns.invalidateMarket(scan.message) end
end

local function unavailable()
    if not ns.auctionOpen() then return "Open the auction house first." end
    if InCombatLockdown and InCombatLockdown() then return "Cannot scan in combat." end
    if ns.nativeMarket() ~= MARKET or ns.marketKey() ~= MARKET then return "Scan requires US PvP Alliance." end
    if ns.blockedByOtherScan() then return "Another auction scan is active." end
end

local function whole(n)
    return not secret(n) and type(n)=="number" and n>=0 and n<math.huge and n%1==0
end

local function rememberOrMatch(values, index, value, field)
    if values[index]~=nil and values[index]~=value then
        return field..(value==nil and " unavailable" or " changed")
    end
    values[index]=value
end

local function rejectListings(job, reason)
    local message=string.format("%s (%s, %d %s). Kept prior prices.",reason,
        job.phase=="waiting" and "waiting" or job.pass:lower(),
        job.updates,job.updates==1 and "notification" or "notifications")
    ForeverGoldLabDB.lastListingWarning=message
    ns.cancelScan(message)
end

local function read(job, index)
    local info = {C_AuctionHouse.GetReplicateItemInfo(index)}
    local id = whole(info[17]) and info[17]>0 and info[17] or nil
    local count = whole(info[3]) and info[3]>0 and info[3] or nil
    local buyout = whole(info[10]) and info[10] or nil
    local seen=job.seen
    local issue=rememberOrMatch(seen.ids,index,id,"Item")
        or rememberOrMatch(seen.counts,index,count,"Quantity")
        or rememberOrMatch(seen.buyouts,index,buyout,"Buyout")
    if issue then return false,issue end
    if not id or not buyout then return false end
    if buyout==0 then return true end
    if not count then return false end

    -- A missing display name does not invalidate the price. Gear with
    -- unresolved identity is excluded by the market's variant checks.
    if secret(info[1]) or type(info[1])~="string" or info[1]=="" then info[1]=nil end
    local cold=not info[1] or (not secret(info[18]) and info[18]==false)
    if cold and job.pass=="Reading" and C_Item and C_Item.RequestLoadItemDataByID
        and (not C_Item.DoesItemExistByID or C_Item.DoesItemExistByID(id)) then
        if not job.requested[id] then
            job.requested[id]=true
            C_Item.RequestLoadItemDataByID(id)
        end
        return false
    end
    local link = C_AuctionHouse.GetReplicateItemLink(index)
    if secret(link) or type(link)~="string" then link=nil end
    local suffix = link and link:match("item:%d+:[^:]*:[^:]*:[^:]*:[^:]*:[^:]*:([^:]*):")
    if suffix=="" then suffix="0" end
    if not suffix and seen.suffixes[index] then
        -- Keep the original suffix for comparison. Re-read only the affected
        -- rows once from this result, without requesting another scan.
        if not job.retried then
            job.lost[#job.lost+1]=index
        elseif job.sweep.quotes[id] then
            -- All stacks share an aggregate. Dropping just one could invent
            -- a higher minimum or give a craft the wrong quantity.
            job.sweep.quotes[id],job.rows[id]=nil,nil
            job.sweep.skipped=(job.sweep.skipped or 0)+1
        end
        return true
    end
    issue=rememberOrMatch(seen.suffixes,index,suffix,"Variant")
    if issue then return false,issue end
    if job.pass=="Reading" or job.pass=="Checking" then
        ns.consume(job.rows,{replicateInfo=info,itemLink=link},false,job.sweep)
    end
    return true
end

local function guarded(job, fn)
    if job ~= scan then return end
    local ok = pcall(fn, job)
    if not ok and job == scan then ns.cancelScan("Could not read the scan. Kept prior prices.") end
end

local function batch(job)
    local reason = unavailable()
    if reason then return ns.cancelScan(reason) end
    if not ns.isCurrent(job.sweep) then return ns.cancelScan("Another scan replaced this one.") end
    if time()-job.sweep.at >= TIMEOUT then return ns.cancelScan("Scan timed out.") end
    local total = C_AuctionHouse.GetNumReplicateItems()
    if not whole(total) then return rejectListings(job,"Listing count unavailable") end
    if job.total and (total<job.total or (job.phase=="reading" and total~=job.total)) then
        return rejectListings(job,string.format("Listing count changed from %d to %d",job.total,total))
    end
    if job.phase=="waiting" then
        if job.total~=total or job.sampledUpdates~=job.updates then
            job.total,job.sampledUpdates=total,job.updates
            job.sweep.message="Waiting for listings to settle."
            C_Timer.After(SETTLE_SECONDS,function() guarded(job,batch) end)
            return
        end
        if total==0 then return rejectListings(job,"No listings received") end
        job.phase="reading"
    end
    local subset
    if job.pass=="Checking" then subset=job.missing end
    if job.pass=="Rechecking" then subset=job.lost end
    local limit = subset and #subset or total
    if job.pass=="Verifying" then limit=job.verifyThrough end
    local start = debugprofilestop and debugprofilestop()
    for i=job.cursor, math.min(job.cursor+249,limit) do
        local index = subset and subset[i] or i-1
        local ok,problem=read(job,index)
        if not ok then
            if problem or job.pass~="Reading" then
                return rejectListings(job,(problem or "Incomplete listing").." at row "..(index+1))
            end
            job.missing[#job.missing+1]=index
        end
        job.cursor=i+1
        if start and debugprofilestop()-start >= 2 then break end
    end
    local delay=0
    if job.cursor<=limit then
        job.message=string.format("%s %d / %d",job.pass,job.cursor-1,limit)
    elseif job.pass=="Reading" and #job.missing>0 then
        job.pass,job.cursor,delay="Checking",1,1
        job.message="Waiting for missing listings."
    elseif job.verifyThrough and (job.pass=="Reading" or job.pass=="Checking") then
        job.pass,job.cursor="Verifying",1
        job.message="Verifying listings."
    elseif job.pass=="Verifying" and #job.lost>0 then
        job.pass,job.cursor,job.retried,delay="Rechecking",1,true,SETTLE_SECONDS
        job.message="Rechecking missing item variants."
    else
        if #job.sweep.ids==0 then return ns.cancelScan("No usable buyouts received.") end
        if not next(job.sweep.quotes) then return rejectListings(job,"No verified variants remain") end
        job.phase="evaluating"
        job.seen,job.lost=nil,nil
        local accepted, message = ns.commitScan(job.sweep,job.rows,function(ok,reason)
            if job~=scan then return end
            if not ok then return ns.cancelScan(reason) end
            local result=string.format("Read %d listings.",total)
            if job.sweep.skipped then
                result=result.." "..ns.variantWarning(job.sweep)
                ForeverGoldLabDB.lastListingWarning=result
            end
            scan={phase="complete",message=result}
        end)
        if accepted==false then return ns.cancelScan(message or "Could not save scan.") end
        return
    end
    job.sweep.message=job.message
    C_Timer.After(delay,function() guarded(job,batch) end)
end

local function onReply()
    if scan.phase~="reading" and scan.phase~="waiting" then return end
    scan.updates=scan.updates+1
    if scan.phase=="reading" then
        scan.verifyThrough=scan.pass=="Reading" and scan.cursor-1 or scan.total
        if scan.pass=="Verifying" or scan.pass=="Rechecking" then
            scan.pass,scan.cursor="Verifying",1
            if #scan.lost>0 then scan.lost={} end
        end
    elseif scan.updates==1 then
        guarded(scan,batch)
    end
end

local function start()
    if scan.sweep then return false,"Scan already in progress." end
    local reason=unavailable()
    if reason then return false,reason end
    local left=cooldown()
    if left>0 then return false,string.format("Next scan in %d:%02d.",math.floor(left/60),left%60) end
    local ah=C_AuctionHouse
    if not (ah and ah.ReplicateItems and ah.GetNumReplicateItems and ah.GetReplicateItemInfo
        and ah.GetReplicateItemLink and C_Timer and C_Timer.After and ForeverGoldLabDB) then
        return false,"Listing scans unavailable on this client."
    end
    if ah.IsThrottledMessageSystemReady and not ah.IsThrottledMessageSystemReady() then
        return false,"Auction house busy. Try again shortly."
    end
    if not events then
        local listener=CreateFrame("Frame")
        listener:SetScript("OnEvent",onReply)
        listener:RegisterEvent("REPLICATE_ITEM_LIST_UPDATE")
        events=listener
    end
    local stamp, token=time(), {}
    local sweep=ns.beginMarket(MARKET,false,stamp)
    sweep.native,sweep.message=true,"Waiting for listings."
    scan={phase="waiting",message=sweep.message,sweep=sweep,token=token,
        pass="Reading",cursor=1,updates=0,rows={},missing={},lost={},requested={},
        seen={ids={},counts={},buyouts={},suffixes={}}}
    -- A timeout must not retain the full result or cancel a later scan.
    C_Timer.After(TIMEOUT,function()
        if scan.token==token then ns.cancelScan("Scan timed out. Kept prior prices.") end
    end)
    ForeverGoldLabDB.lastNativeScan=stamp
    ForeverGoldLabDB.lastListingWarning=nil
    if C_AuctionHouse.ReplicateItems()==false then ns.cancelScan("Auction house declined the scan.") end
    return scan.phase~="failed",scan.message
end

-- Only the player's scan button or slash command may enter this path.
function ns.requestScan()
    local ok, accepted, message=pcall(start)
    if ok then return accepted,message end
    ns.cancelScan("Could not start scan.")
    return false,"Could not start scan."
end
