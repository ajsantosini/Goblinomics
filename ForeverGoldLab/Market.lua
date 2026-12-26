local _, ns = ...
local DAY, PATCH = 86400, 1797552000
local current,overlay
local checkedAt={}
local function valid(n)
    return type(n)=="number" and n>0 and n<math.huge
end

function ns.invalidateMarket(message)
    overlay=nil
    current={message=message}
end

function ns.beginMarket(key,summary,stamp)
    overlay=nil
    current={key=key,summary=summary,at=stamp,quotes={},ids={},message="Reading auction results"}
    return current
end

function ns.isCurrent(sweep)
    return current==sweep
end

function ns.marketPending()
    return current and current.key and not current.ready
end

function ns.quoteRetired(key,id,stamp)
    local checks=checkedAt[key]
    return checks and checks[id] and stamp<=checks[id]
end

function ns.retireQuote(key,id,stamp)
    checkedAt[key]=checkedAt[key] or {}
    checkedAt[key][id]=stamp
    overlay=nil
    local s=current
    if not s or s.key~=key or not s.ready or s.at>stamp then return end
    local book=s.book
    if book and book.quotes[id] then
        local fresh={key=key,at=book.at,quotes={},ids={},caps={}}
        for _,other in ipairs(book.ids) do
            if other~=id then
                fresh.ids[#fresh.ids+1]=other
                fresh.quotes[other]=book.quotes[other]
            end
        end
        s.book=fresh
    end
    for i=#s.results,1,-1 do
        local r=s.results[i]
        if r.id==id or r.input==id then table.remove(s.results,i) end
    end
    s.message=string.format("%d leads remaining  /  Checked items move to Watchlist.",#s.results)
end

-- Aggregate all buyouts once. Do not retain raw auctions, sellers or links.
function ns.observe(s,id,qty,price,raw)
    if current~=s then return end
    local k=raw.itemKey
    if k and (k.battlePetSpeciesID or 0)~=0 then return end
    local q=s.quotes[id]
    if not q then
        q={min=price,qty=0,depth=not s.summary and 0 or nil}
        s.quotes[id]=q
        s.ids[#s.ids+1]=id
    end
    if price<q.min then
        q.min=price
        if q.depth then q.depth=0 end
    end
    if q.depth and price==q.min then q.depth=q.depth+qty end
    q.qty=q.qty+qty
    if s.summary then
        if not k or k.itemSuffix~=0 or q.multiple then q.ambiguous=true end
        q.multiple=true
    else
        q.levels=q.levels or {}
        ns.addLevel(q.levels,price,qty)
        local info=raw.replicateInfo or raw.auctionInfo
        local name=info[1]
        if not name or not raw.itemLink or (q.name and name~=q.name) then q.ambiguous=true end
        if q.link and raw.itemLink~=q.link and not q.ambiguous then
            local suffix=raw.itemLink:match("item:%d+:[^:]*:[^:]*:[^:]*:[^:]*:[^:]*:([^:]*):")
            if (tonumber(suffix) or 0)~=0 then q.ambiguous=true end
        end
        q.name=name
        q.link=q.link or raw.itemLink
    end
end

local function metadata(id,q,suffixes)
    local api=C_Item or {}
    local info=api.GetItemInfo or GetItemInfo
    if not info or (api.IsItemDataCachedByID and not api.IsItemDataCachedByID(id)) then return end
    local name,_,quality,_,requiredLevel,_,_,_,slot,_,_,classID,subclass,bindType=info(id)
    if not name or not classID or not quality then return end
    local ambiguous=q.ambiguous or suffixes[id] or (q.name and q.name~=name)
    if (classID==2 or classID==4) and q.link then
        local suffix=q.link:match("item:%d+:[^:]*:[^:]*:[^:]*:[^:]*:[^:]*:([^:]*):")
        if (tonumber(suffix) or 0)~=0 then ambiguous=true end
        if info(q.link)~=name then ambiguous=true end
    end
    local group=ns.groups[id]
    if not group and classID==7 and subclass==9 then group="Herbs" end
    if not group and classID==0 and subclass and subclass>=1 and subclass<=3 then group="Alchemy" end
    return {id=id,name=name,classID=classID,subclass=subclass,quality=quality,bindType=bindType,slot=slot,
        requiredLevel=requiredLevel,ambiguous=ambiguous,group=group}
end

local function historyReader(db,epoch,stamp,localDays)
    local cache={}
    local today=math.floor((stamp-epoch)/DAY)
    return function(id)
        if cache[id] then return cache[id] end
        local days,prior={},{}
        if db then
            for _,d in ipairs(db:GetPriceHistory(tostring(id))) do
                if valid(d.minSeen) then prior[d.rawDay]=d end
            end
        end
        for day=today-14,today-1 do
            local d=prior[day]
            local low,peak=d and d.minSeen,d and d.available
            local saved=localDays[day] and localDays[day][id]
            if saved then
                local a,b=saved:match("^(%d+) %d+ (%d+)$")
                low=math.min(low or math.huge,tonumber(a))
                peak=math.max(peak or 0,tonumber(b))
            end
            if low then
                days[#days+1]={age=today-day,low=low,peakQty=peak,start=epoch+day*DAY}
            end
        end
        cache[id]=days
        return days
    end
end

local function score(s,id)
    local q=s.quotes[id]
    local item=metadata(id,q,s.suffixes)
    if not item then s.missing=s.missing+1 return end
    local gear=item.classID==2 or item.classID==4
    if gear then
        local quality=ForeverGoldLabDB.gearQuality or {}
        ForeverGoldLabDB.gearQuality=quality
        quality[id]=item.quality
        if item.quality~=3 and item.quality~=4 then return end
    end
    if s.book and (not gear or (not item.ambiguous and item.bindType==2)) then
        local book=s.book
        book.quotes[id]={name=item.name,quality=item.quality,min=q.min,qty=q.qty,levels=q.levels}
        book.ids[#book.ids+1]=id
        if s.native then ns.recordNative(s,item,q) end
    end
    local history=s.history
    if item.group=="Herbs" or item.group=="Alchemy" then
        local after={}
        for _,d in ipairs(history(id)) do if d.start>=PATCH then after[#after+1]=d end end
        history=function(other) if other==id then return after end return s.history(other) end
    end
    local r=ns.assess(item,s.quotes,history)
    if r then
        r.group=item.group
        r.at=s.at
        r.source=s.summary and "summary" or "listings"
        r.state="Check"
        s.results[#s.results+1]=r
    end
end

-- Fixed one-output conversions in FojjiCore Professions. One row prices a whole craft.
local conversions={
    [2840]={2770,1},[3576]={2771,1},[2842]={2775,1},[3575]={2772,1},
    [3577]={2776,1},[3860]={3858,1},[11371]={11370,8},[6037]={7911,1},
    [12359]={10620,1},[251291]={248815,1},[2996]={2589,2},[2997]={2592,3},
    [4305]={4306,4},[4339]={4338,5},[14048]={14047,5},[2319]={2318,4},
    [4234]={2319,5},[4304]={4234,6},[8170]={4304,6},
    [4357]={2835,1},[4364]={2836,1},[4377]={2838,1},[10505]={7912,2},[15992]={12365,2},
}
local function craft(s,output,recipe)
    local input,n=recipe[1],recipe[2]
    if s.book and (not s.book.quotes[input] or not s.book.quotes[output]) then return end
    local raw,finished=s.quotes[input],s.quotes[output]
    if not raw or not finished or (raw.depth or raw.qty)<n then return end
    local cost=raw.min*n
    local item={id=output,name=ns.items[output],classID=7}
    local r=ns.assess(item,{[output]={min=cost,qty=finished.qty}},s.history)
    if not r then return end
    r.reference=math.min(r.reference,finished.min)
    r.cap=math.floor(r.reference*90.0/115)
    if cost>r.cap then return end
    r.profit=r.reference*0.90-cost
    r.roi=r.profit/cost
    r.category,r.state,r.at="Craft","Check",s.at
    r.input=input
    r.reason=n.." x "..ns.items[input].." for 1 output"
    r.source=s.summary and "summary" or "listings"
    r.group=ns.groups[output]
    r.depth=raw.depth and math.floor(raw.depth/n)
    s.results[#s.results+1]=r
end

function ns.variantWarning(s)
    return string.format("Skipped %d %s (variant unavailable).",s.skipped,s.skipped==1 and "item" or "items")
end

local function publish(s)
    for output,recipe in pairs(conversions) do
        if not pcall(craft,s,output,recipe) then s.errors=s.errors+1 end
    end
    table.sort(s.results,function(a,b)
        if a.profit~=b.profit then return a.profit>b.profit end
        if a.roi~=b.roi then return a.roi>b.roi end
        if a.id~=b.id then return a.id<b.id end
        return a.category<b.category
    end)
    if s.native then
        ns.publishNative(s)
    end
    s.message=string.format("%d items  /  %d leads  /  %d uncached  /  %d unreadable",
        #s.ids-(s.skipped or 0),#s.results,s.missing,s.errors)
    s.ready=true
    if s.native then
        local warning=s.skipped and ns.variantWarning(s).." " or ""
        print("Goblinomics: "..s.message..". "..warning.."Use /gob buy or /gob sell.")
    end
    s.quotes,s.ids,s.history,s.suffixes=nil,nil,nil,nil
end

function ns.finishMarket(s,done)
    if current~=s then return end
    local db=Auctionator and Auctionator.Database
    if not (db and db.GetPriceHistory) then db=nil end
    if not ((C_Item and C_Item.GetItemInfo) or GetItemInfo) then
        ns.invalidateMarket("Item data unavailable.")
        return false,"Item data unavailable."
    end
    s.epoch=ns.dayEpoch()
    if not s.summary then s.book={key=s.key,at=s.at,quotes={},ids={},caps={}} end
    if s.native then ns.nativeDay(s) end
    s.results,s.suffixes,s.missing,s.errors={},{},0,0
    s.history=historyReader(db,s.epoch,s.at,ns.market(s.key).nativeDays or {})
    local cursor,dbKey=1,nil
    local indexing=db and type(db.db)=="table"
    local function fail(reason)
        if current==s then ns.invalidateMarket(reason) end
        if done then done(false,reason) end
    end
    local function step()
        if current~=s then return fail("Another scan replaced this one.") end
        if ns.marketKey()~=s.key or (s.native and not ns.auctionOpen()) or time()-s.at>900 then
            return fail("Market changed or expired. Run a fresh scan.")
        end
        local start=debugprofilestop and debugprofilestop()
        if indexing then
            -- Auctionator also stores random suffixes in the base item's history.
            for i=1,500 do
                dbKey=next(db.db,dbKey)
                if not dbKey then indexing=false break end
                local id=type(dbKey)=="string" and dbKey:match("^gr:(%d+):")
                if id then s.suffixes[tonumber(id)]=true end
            end
        else
            for i=1,80 do
                local id=s.ids[cursor]
                if not id then
                    if s.native and not next(s.snapshot.items) then
                        return fail("No eligible items loaded. Kept prior prices.")
                    end
                    if s.native and not ns.confirmListingCount(s) then
                        return fail("Could not confirm listings. Kept prior prices.")
                    end
                    publish(s)
                    if done then done(true) end
                    return
                end
                if s.quotes[id] and not pcall(score,s,id) then s.errors=s.errors+1 end
                cursor=cursor+1
                if start and debugprofilestop()-start>=2 then break end
            end
        end
        s.message=string.format("Evaluating %d of %d items",cursor-1,#s.ids)
        C_Timer.After(0,function()
            local ok=pcall(step)
            if not ok then fail("Market evaluation failed. Run a fresh scan.") end
        end)
    end
    step()
    return true
end

local function scanBook()
    local s=current
    if not s or not s.key or s.key~=ns.marketKey() then return nil,"Scan the auction house first." end
    if time()<s.at or time()-s.at>900 then return nil,"Prices expired. Run a new scan." end
    if not s.ready then return nil,s.message end
    if not s.book or #s.book.ids==0 then return nil,"Verify a watchlist item or use Scan AH for listing quantities." end
    return s.book
end

function ns.tradeBook()
    if not ns.auctionOpen() then return nil,"Open the auction house to trade." end
    local base,reason=scanBook()
    local check=ns.verification()
    if not check or check.phase~="verified" then
        overlay=nil
        return base,reason
    end
    local cash=GetMoney and GetMoney()
    if issecretvalue and issecretvalue(cash) then cash=nil end
    if overlay and overlay.id==check.id and overlay.checkedAt==check.at
        and overlay.base==base and overlay.cash==cash then return overlay end
    local row=ns.verifiedSignal(ForeverGoldLabDB.markets,ns.marketKey(),time(),cash)
    if not row then return base,reason end
    local id,q=row.id,check.row
    local quotes={[id]={name=row.name,min=q.min,levels=q.levels,qty=q.qty,stack=q.stack,verified=row.at}}
    if base then setmetatable(quotes,{__index=base.quotes}) end
    local ids=base and base.ids or {}
    if not base or not base.quotes[id] then
        ids={id}
        if base then for _,other in ipairs(base.ids) do ids[#ids+1]=other end end
    end
    local caps={}
    if row.state=="Buy" then caps[id]=row.cap end
    overlay={id=id,checkedAt=check.at,base=base,cash=cash,quotes=quotes,ids=ids,
        caps=caps,key=check.key,at=base and base.at or check.at}
    return overlay
end

function ns.marketLeads(key,now)
    if not current or (current.key and current.key~=key) then return {},"Open the AH and choose Scan AH." end
    if current.at and (now<current.at or now-current.at>900) then return {},"Scan expired. Complete a new full scan." end
    if not current.ready then return {},current.message end
    return current.results,current.message,current.at
end

