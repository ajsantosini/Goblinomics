local _, ns = ...
local panel, menu
local W, H, visible = 980, 616, 10
local ink, gold, dim = {0.93,0.95,1}, {1,0.8,0.4}, {0.64,0.71,0.8}
local teal, slate = {0.35,0.91,0.75}, {0.12,0.17,0.23}
local dark, ready = {0.043,0.062,0.093,0.99}, {0.07,0.35,0.29}
local colors = {Buy=teal, Check=gold, Pass={0.87,0.61,0.56}, Wait=dim}

local function box(parent,x,y,w,h,color)
    local t = parent:CreateTexture(nil,"BACKGROUND")
    t:SetPoint("TOPLEFT", parent,"TOPLEFT",x,-y)
    t:SetSize(w,h)
    t:SetColorTexture(unpack(color))
    return t
end

local function text(parent,x,y,w,h,value,color,font,align)
    local label = parent:CreateFontString(nil,"OVERLAY",font or "GameFontHighlight")
    label:SetPoint("TOPLEFT",parent,"TOPLEFT",x,-y)
    label:SetSize(w,h)
    label:SetJustifyH(align or "LEFT")
    label:SetTextColor(unpack(color or ink))
    label:SetText(value)
    return label
end

local function button(parent,x,y,w,h,caption,action)
    local b = CreateFrame("Button",nil,parent)
    b:SetPoint("TOPLEFT",parent,"TOPLEFT",x,-y)
    b:SetSize(w,h)
    b.bg = box(b,0,0,w,h,slate)
    b.caption = text(b,0,0,w,h,caption,ink,nil,"CENTER")
    local hover = b:CreateTexture(nil,"HIGHLIGHT")
    hover:SetAllPoints()
    hover:SetColorTexture(1,1,1,0.08)
    b:SetScript("OnClick",action)
    return b
end

local function renderScanButton(scan)
    local phase,msg,left=ns.scanStatus()
    local active=phase=="waiting" or phase=="reading" or phase=="evaluating"
    local check=ns.verification()
    local available=ns.auctionOpen() and not active and left==0 and not (check and check.phase=="waiting")
    scan:SetEnabled(available)
    scan:SetAlpha(available and 1 or 0.6)
    scan.bg:SetColorTexture(unpack(available and ready or slate))
    scan.caption:SetText(active and "Scanning..." or left>0 and string.format("Scan  %d:%02d",math.floor(left/60),left%60) or "Scan AH")
    return phase,msg,active
end

local function buildMenu(parent)
    local f=CreateFrame("Frame",nil,parent)
    f:Hide()
    f:SetSize(348,38)
    f:SetPoint("BOTTOM",parent,"TOP",0,6)
    box(f,0,0,348,38,dark)
    box(f,0,0,348,2,gold)
    local home=button(f,5,6,120,27,"Goblinomics",function() ns.openDashboard() end)
    home.caption:SetTextColor(unpack(gold))
    button(f,129,6,100,27,"Find deals",function() ns.openDashboard(true) end)
    local scan, pending, elapsed=nil,false,0
    local function refresh()
        local phase,msg,active=renderScanButton(scan)
        if pending and phase=="failed" then print("Goblinomics: "..msg) end
        pending=pending and active
    end
    scan=button(f,233,6,110,27,"Scan AH",function()
        local ok,msg=ns.requestScan()
        if not ok then print("Goblinomics: "..msg) end
        pending=ok
        refresh()
    end)
    f:SetScript("OnShow",refresh)
    f:SetScript("OnHide",function() pending=false end)
    f:SetScript("OnUpdate",function(_,dt)
        elapsed=elapsed+dt
        if elapsed>=1 then elapsed=0 refresh() end
    end)
    return f
end

function ns.setAuctionMenu(open)
    if not open then
        if menu then menu:Hide() end
    elseif AuctionHouseFrame then
        if not menu then menu=buildMenu(AuctionHouseFrame) end
        menu:Show()
    end
end

local function coin(c)
    if not c then return "-" end
    local sign = c < 0 and "-" or ""
    c = math.floor(math.abs(c)+0.5)
    if c < 100 then return sign .. c .. "c" end
    if c < 10000 then return sign .. string.format("%.2fs",c/100) end
    return sign .. string.format("%.4fg",c/10000)
end

local function age(stamp,now)
    if not stamp then return "No scan" end
    local seconds = now - stamp
    if seconds < 0 then return "Check clock" end
    if seconds < 60 then return "Just now" end
    if seconds < 3600 then return math.floor(seconds/60) .. "m ago" end
    return date("%b %d  %H:%M",stamp)
end

local function build(getMarket)
    local f = CreateFrame("Frame","ForeverGoldLabDashboard",UIParent)
    f:Hide()
    f:SetSize(W,H)
    f:SetPoint("CENTER")
    f:SetFrameStrata("DIALOG")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart",f.StartMoving)
    f:SetScript("OnDragStop",f.StopMovingOrSizing)
    table.insert(UISpecialFrames,"ForeverGoldLabDashboard")
    box(f,0,0,W,H,dark)
    box(f,0,0,W,2,gold)
    text(f,20,12,216,28,"Goblinomics",gold,"GameFontNormalLarge")
    local market = text(f,232,12,260,28,"",dim)
    local wallet = text(f,694,12,218,28,"",ink,nil,"RIGHT")
    button(f,932,12,30,26,"X",function() f:Hide() end)
    box(f,18,48,944,1,slate)

    local rows, subset, offset, focus, filter = {}, {}, 0, nil, 1
    local render, update, changeMode
    local discovery, report, balance = false, "", nil
    local hideHerbs = false
    button(f,496,12,190,27,"Hide herbs + alchemy",function(self)
        hideHerbs = not hideHerbs
        self.caption:SetText(hideHerbs and "Show herbs + alchemy" or "Hide herbs + alchemy")
        offset,focus,filter = 0,nil,1
        render()
    end)
    local filters = {}
    local watchFilters={"All","Buy","Check","Pass","Wait"}
    local leadFilters={"All","Epic","Gear","Recipe","Materials","Disenchant","Craft"}
    local short={Gear="Rare",Materials="Mats",Disenchant="DE"}
    for i, title in ipairs(leadFilters) do
        local index = i
        local b = button(f,18+(i-1)*85,61,80,27,title,function()
            filter, offset, focus = index, 0, nil
            render()
        end)
        b.title = title
        filters[i] = b
    end
    box(f,454,61,206,27,slate)
    local search = CreateFrame("EditBox",nil,f)
    search:SetSize(188,26)
    search:SetPoint("TOPLEFT",f,"TOPLEFT",463,-61)
    search:SetFontObject(GameFontHighlight)
    search:SetAutoFocus(false)
    search:SetMaxLetters(42)
    local hint = text(f,464,61,178,27,"Item, category or ID",dim)
    search:SetScript("OnEscapePressed",function(self) self:SetText("") self:ClearFocus() end)
    search:SetScript("OnEnterPressed",function(self) self:ClearFocus() end)
    search:SetScript("OnTextChanged",function(self)
        hint:SetShown(self:GetText()=="")
        offset, focus = 0, nil
        render()
    end)
    local cols = {
        {"ITEM",10,222},{"SIGNAL",239,56},{"ASK",297,83},{"MAX BUY",384,83},
        {"ROI",470,65},{"UNITS",538,46},{"DAYS",587,45}
    }
    local function column(parent,j,y,value,color)
        local c=cols[j]
        return text(parent,c[2],y,c[3],30,value,color,"GameFontHighlightSmall",j<3 and "LEFT" or "RIGHT")
    end
    local line = CreateFrame("Frame",nil,f)
    line:SetSize(642,30)
    line:SetPoint("TOPLEFT",f,"TOPLEFT",18,-95)
    local headings={}
    for j,c in ipairs(cols) do headings[j]=column(line,j,0,c[1],dim) end
    local slots = {}
    for i=1,visible do
        local b=button(f,18,126+(i-1)*35,642,34,"",function(self)
            focus = self.selection
            render()
        end)
        b.cells={}
        for j=1,#cols do b.cells[j]=column(b,j,2,"",ink) end
        slots[i]=b
    end
    local empty=text(f,30,204,616,76,"",dim,nil,"CENTER")
    local page=text(f,18,483,209,28,"",dim)
    local switch=button(f,232,484,119,26,"Find deals",function() changeMode(not discovery) end)
    local function scroll(n)
        offset=math.max(0,math.min(offset+n,math.max(0,#subset-visible)))
        focus=nil
        render()
    end
    f:EnableMouseWheel(true)
    f:SetScript("OnMouseWheel",function(_,d) scroll(-d*3) end)
    local prev=button(f,488,484,82,26,"Previous",function() scroll(-visible) end)
    local nextPage=button(f,578,484,82,26,"Next",function() scroll(visible) end)

    local detail=CreateFrame("Frame",nil,f)
    detail:SetSize(286,449)
    detail:SetPoint("TOPLEFT",f,"TOPLEFT",676,-61)
    box(detail,0,0,286,449,{0.079,0.112,0.154})
    local function field(y,h,color,font)
        return text(detail,15,y,256,h,"",color,font)
    end
    local item=field(8,42,gold,"GameFontNormalLarge")
    local origin=field(51,21,dim,"GameFontHighlightSmall")
    local reason=field(77,44,ink)
    local data, labels={},{}
    local usual={"Resale estimate","Maximum buy","Net gain per unit","Total listed","Suggested units","Estimated outlay"}
    for i,name in ipairs(usual) do
        local y=128+(i-1)*27
        labels[i]=text(detail,15,y,146,24,name,dim)
        data[i]=text(detail,161,y,110,24,"",i==2 and gold or ink,nil,"RIGHT")
    end
    box(detail,15,298,256,1,slate)
    local chart=field(305,26,dim,"GameFontHighlightSmall")
    local bars={}
    for i=1,7 do bars[i]=box(detail,16+(i-1)*37,335,29,1,teal) end
    local range=field(411,26,dim,"GameFontHighlightSmall")
    local research, grid, historyBars = nil, {}, {}
    local function buildResearch()
        local p=CreateFrame("Frame",nil,detail)
        p:SetSize(286,374)
        p:SetPoint("TOPLEFT",detail,"TOPLEFT",0,-75)
        box(p,0,0,286,374,{0.079,0.112,0.154})
        local function small(x,y,w,value,color)
            return text(p,x,y,w,19,value,color or dim,"GameFontHighlightSmall")
        end
        p.title=small(14,0,260,"",gold)
        for i=1,30 do historyBars[i]=box(p,0,0,6,1,teal) end
        p.range=small(14,75,260,"")
        small(14,100,260,"Hourly median  /  Local time",gold)
        for h=0,18,6 do small(43+h*9,120,27,string.format("%02d",h)) end
        for d,name in ipairs({"Mon","Tue","Wed","Thu","Fri","Sat","Sun"}) do
            small(10,134+(d-1)*14,33,name)
            for h=0,23 do grid[(d-1)*24+h+1]=box(p,44+h*9,138+(d-1)*14,8,11,slate) end
        end
        small(14,239,120,"Below median",teal)
        small(145,239,123,"Above median",colors.Pass)
        small(14,258,260,"Dim = under 3 scans. Dark = no data.")
        small(14,287,260,"One-unit replay  /  24-48 hours",gold)
        p.stats=small(14,308,260,"")
        p.roi=small(14,328,260,"",ink)
        small(14,348,260,"Listing quotes only. No sales assumed.")
        return p
    end
    local function showResearch(id,now)
        local report=ns.research(ForeverGoldLabDB.markets,getMarket(),id,now)
        local lo,hi,n=math.huge,0,0
        for _,v in pairs(report.lows) do lo=math.min(lo,v) hi=math.max(hi,v) n=n+1 end
        research.title:SetText("Daily lows  /  " .. n .. " of 30 days incl. today")
        for i,bar in ipairs(historyBars) do
            local v=report.lows[i]
            bar:SetShown(v~=nil)
            if v then
                local h=math.max(1,math.floor(v/hi*49))
                bar:SetHeight(h)
                bar:ClearAllPoints()
                bar:SetPoint("TOPLEFT",research,"TOPLEFT",15+(i-1)*8.6,h-72)
            end
        end
        research.range:SetText(n>0 and ("Low " .. coin(lo) .. "    /    High " .. coin(hi)) or "Waiting for price history")
        for i,t in ipairs(grid) do
            local v=report.hours[i]
            local c=not v and slate or (v==report.center and dim or (v<report.center and teal or colors.Pass))
            t:SetColorTexture(c[1],c[2],c[3],v and report.counts[i]<3 and 0.48 or 1)
        end
        research.stats:SetText(report.entries.." entries   /   "..report.closed.." exit quotes")
        research.roi:SetText(report.roi and string.format("Median modeled ROI   %.1f%%",report.roi*100) or "Awaiting qualifying listing scans")
    end
    local researchButton=button(f,360,484,118,26,"Research",function(self)
        if not research then research=buildResearch() research:Hide() end
        research:SetShown(not research:IsShown())
        self.caption:SetText(research:IsShown() and "Trade details" or "Research")
        render()
    end)
    local function showDetail(r,now)
        detail:SetShown(r~=nil)
        if not r then return end
        item:SetText(r.name)
        origin:SetText((r.category and r.category.." / " or "")..(r.source or "Watchlist") .. "   /   " .. age(r.at,now))
        if research and research:IsShown() then showResearch(r.id,now) return end
        reason:SetText((discovery and balance and balance<r.price and "Over budget. " or "")..r.reason)
        reason:SetTextColor(unpack(colors[r.state]))
        local values={coin(r.reference),coin(r.cap),coin(r.profit),r.qty or "-",r.units or "-",
            coin(r.units and r.price and r.units*r.price)}
        if discovery then
            local craft=r.category=="Craft"
            labels[1]:SetText(r.category=="Disenchant" and "Expected mats" or "Resale estimate")
            labels[2]:SetText(craft and "Max input cost" or "Maximum buy")
            labels[3]:SetText(craft and "Gain per craft" or "Gain per unit")
            labels[4]:SetText(craft and "Outputs listed" or "Total listed")
            labels[5]:SetText(craft and "Crafts at cost" or "Units at ask")
            labels[6]:SetText("Target ROI")
            values[5],values[6]=r.depth or "Unknown",string.format("%.0f%%",r.target*100)
        end
        for i,v in ipairs(values) do data[i]:SetText(tostring(v)) end
        local points=r.points or {}
        chart:SetText(discovery and ("Last "..#points.." observed lows  /  #"..r.id) or ("DAILY LOWS    /    " .. #points .. " OF 7 DAYS"))
        local lo,hi=math.huge,0
        for _,v in ipairs(points) do lo=math.min(lo,v) hi=math.max(hi,v) end
        for i,bar in ipairs(bars) do
            local value=points[i]
            bar:SetShown(value~=nil)
            if value then
                local h=math.max(1,math.floor(65*value/math.max(1,hi)))
                bar:SetHeight(h)
                bar:ClearAllPoints()
                bar:SetPoint("TOPLEFT",detail,"TOPLEFT",16+(i-1)*37,h-404)
            end
        end
        range:SetText(#points>0 and ("Low " .. coin(lo) .. "    /    High " .. coin(hi)) or "Waiting for completed days")
    end
    box(f,18,522,944,1,slate)
    local guidance=text(f,18,525,944,21,"",gold)
    local normalNote="15% target return   /   5% AH cut + 5% cushion   /   5% of cash per item   /   Prices are estimates. Verify each listing manually."
    local note=text(f,18,546,944,19,normalNote,dim,"GameFontHighlightSmall")
    local picked,notice,untilTime,lastCheck
    local status=text(f,146,573,339,30,"",dim,"GameFontHighlightSmall")
    local scan=button(f,18,573,118,30,"Scan AH",function()
        local ok,msg=ns.requestScan()
        notice,untilTime=not ok and msg or nil,time()+5
        update()
    end)
    local verify=button(f,494,573,103,30,"Verify",function()
        local id=picked.input or picked.id
        local ok,msg=ns.requestVerification(id)
        notice,untilTime=not ok and msg or nil,time()+5
        if ok then
            changeMode(false)
            search:SetText(tostring(id))
        end
        update()
    end)
    local browse=button(f,606,573,108,30,"Browse all",function() ns.showTrade(nil,"buy") end)
    local buy=button(f,723,573,115,30,"Plan buy",function() ns.showTrade(picked.input or picked.id,"buy") end)
    local sell=button(f,847,573,115,30,"Plan sale",function() ns.showTrade(picked.id,"sell") end)
    local function actions()
        local phase,msg,active=renderScanButton(scan)
        local check=ns.verification()
        local waiting=check and check.phase=="waiting"
        local id=picked and (picked.input or picked.id)
        verify.caption:SetText(waiting and "Checking..." or picked and picked.input and "Verify input" or "Verify")
        local book,reason=ns.tradeBook()
        local eligible=book and picked and book.quotes[picked.id]~=nil or false
        buy.caption:SetText(picked and picked.input and "Buy inputs" or "Plan buy")
        local function enable(b,enabled)
            b:SetEnabled(enabled)
            b:SetAlpha(enabled and 1 or 0.45)
        end
        local canVerify=id and ns.items[id] and ns.auctionOpen() and not active and not waiting or false
        enable(verify,canVerify)
        verify.bg:SetColorTexture(unpack(canVerify and picked.state=="Check" and ready or slate))
        enable(browse,book~=nil)
        enable(buy,eligible and book.quotes[picked.input or picked.id]~=nil)
        enable(sell,eligible)
        if notice and time()<untilTime then status:SetText(notice)
        elseif not ns.auctionOpen() then status:SetText("Open the auction house to scan or plan a trade.")
        elseif check and check.id==id then
            if check.phase=="verified" then
                status:SetText("Item checked   /   "..(60-(time()-check.at)).."s left   /   Confirm in the AH.")
            else status:SetText(check.message) end
        elseif active or (phase=="failed" and not book) then status:SetText(msg)
        elseif book then
            status:SetText(#book.ids.." items priced   /   "..(eligible and "Plan a trade for the selected item." or "Select a listed item or browse all."))
        else status:SetText(reason or "Choose Scan AH to load prices.") end
    end
    render=function()
        local now=time()
        local query=search:GetText():lower()
        local counts={All=0}
        subset={}
        for _,r in ipairs(rows) do
            local group=r.group or ns.groups[r.id] or ""
            local hidden=hideHerbs and (group=="Herbs" or group=="Alchemy")
            local kind=r.category or r.state
            if not hidden and (r.name:lower():find(query,1,true) or group:lower():find(query,1,true) or kind:lower():find(query,1,true) or tostring(r.id)==query) then
                counts.All=counts.All+1
                counts[kind]=(counts[kind] or 0)+1
                if filter==1 or filters[filter].title==kind then subset[#subset+1]=r end
            end
        end
        for i,b in ipairs(filters) do
            b.caption:SetText(discovery and (short[b.title] or b.title) or ((b.title or "").."  "..(counts[b.title] or 0)))
            b.caption:SetTextColor(unpack(i==filter and gold or ink))
            b.bg:SetColorTexture(unpack(i==filter and {0.27,0.21,0.12} or slate))
        end
        offset=math.min(offset,math.max(0,#subset-visible))
        local selected=subset[offset+1]
        for i=1,visible do
            local r=subset[offset+i]
            if r and (r.category or "")..r.id==focus then selected=r end
        end
        for i,b in ipairs(slots) do
            local r=subset[offset+i]
            b:SetShown(r~=nil)
            if r then
                b.selection=(r.category or "")..r.id
                b.bg:SetColorTexture(unpack(r==selected and {0.15,0.24,0.29} or
                    (i%2==0 and {0.071,0.097,0.133} or {0.089,0.12,0.162})))
                local values={r.name,short[r.category] or r.category or r.state,coin(r.price),coin(r.cap),
                    r.roi and string.format("%.1f%%",100*r.roi) or "-",discovery and (r.depth or "-") or r.units or "-",r.days or 0}
                for j,v in ipairs(values) do b.cells[j]:SetText(tostring(v)) end
                b.cells[2]:SetTextColor(unpack(colors[r.state]))
                b.cells[4]:SetTextColor(unpack(r.cap and gold or dim))
            end
        end
        empty:SetText(#subset==0 and (discovery and #rows==0 and "No qualifying leads yet. See scan status below." or "No matches. Clear the search or choose All.") or "")
        page:SetText(#subset==0 and "0 items" or string.format("%d - %d of %d",offset+1,math.min(offset+visible,#subset),#subset))
        prev:SetEnabled(offset>0)
        nextPage:SetEnabled(offset+visible<#subset)
        prev:SetAlpha(offset>0 and 1 or 0.4)
        nextPage:SetAlpha(offset+visible<#subset and 1 or 0.4)
        showDetail(selected,now)
        picked=selected
        actions()
    end
    update=function()
        local now,key,cash=time(),getMarket(),GetMoney()
        lastCheck=ns.verification()
        if issecretvalue and issecretvalue(cash) then cash=nil end
        balance=cash
        wallet:SetText("On hand   " .. coin(cash))
        if discovery then
            local at
            rows,report,at=ns.marketLeads(key,now)
            market:SetText((key or "No market").." / "..age(at,now))
            guidance:SetText("Market scan   /   "..report)
            render()
            return
        end
        rows=ns.signals(ForeverGoldLabDB.markets,key,now,cash)
        local latest,days=0,0
        for _,r in ipairs(rows) do
            latest=math.max(latest,r.at or 0)
            days=math.max(days,r.days or 0)
        end
        market:SetText((key or "Unconfirmed market") .. "   /   " .. age(latest>0 and latest or nil,now))
        if not key then guidance:SetText("Goblinomics scans require a confirmed US PvP Alliance character.")
        elseif latest==0 or now-latest>900 then
            guidance:SetText(ns.auctionOpen() and "Choose Scan AH when ready. Quotes expire after 15 minutes." or
                "Open the auction house, then choose Scan AH. Quotes expire after 15 minutes.")
        elseif days<3 then guidance:SetText("Building history. Each item needs three completed market days since Dec 18 before it can qualify.")
        else guidance:SetText("Select an item and choose Verify. Only a complete item check can show Buy. Confirm prices and stacks in the AH.") end
        render()
    end
    changeMode=function(on)
        discovery=on
        offset,focus,filter=0,nil,1
        rows={}
        if research then research:Hide() end
        researchButton.caption:SetText("Research")
        researchButton:SetShown(not on)
        switch.caption:SetText(on and "Watchlist" or "Find deals")
        for i,label in ipairs(labels) do label:SetText(usual[i]) end
        local titles=on and leadFilters or watchFilters
        local step=on and 62 or 85
        for i,b in ipairs(filters) do
            b.title=titles[i]
            b:SetShown(b.title~=nil)
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT",f,"TOPLEFT",18+(i-1)*step,-61)
            for _,obj in ipairs({b,b.bg,b.caption}) do obj:SetSize(step-4,27) end
        end
        headings[2]:SetText(on and "TYPE" or "SIGNAL")
        headings[3]:SetText(on and "COST" or "ASK")
        headings[6]:SetText(on and "DEPTH" or "UNITS")
        note:SetText(on and "Review only. 5% AH fee + 5% cushion. DE = disenchant. Craft cost covers inputs. Verify demand and depth manually." or normalNote)
        search:SetText("")
        update()
    end
    f.setMode=changeMode
    local elapsed,tick=0,0
    f:SetScript("OnUpdate",function(_,dt)
        elapsed,tick=elapsed+dt,tick+dt
        if tick<1 then return end
        tick=0
        local check=ns.verification()
        if elapsed>=5 or (lastCheck and lastCheck.phase)~=(check and check.phase)
            or (check and (check.at~=lastCheck.at or check.id~=lastCheck.id)) then
            elapsed=0
            update()
        else actions() end
    end)
    f:SetScript("OnShow",function()
        f:SetScale(math.min(1,(UIParent:GetWidth()-20)/W,(UIParent:GetHeight()-20)/H))
        changeMode(f.openMarket or false)
    end)
    f:SetScript("OnHide",function() search:ClearFocus() end)
    return f
end

function ns.toggle(getMarket,openMarket)
    ns.closeTrade()
    if not panel then panel=build(getMarket) end
    if openMarket and panel:IsShown() then panel.setMode(true) return end
    panel.openMarket=openMarket
    panel:SetShown(not panel:IsShown())
end

function ns.showTrade(id,side)
    if panel then panel:Hide() end
    ns.openTrade(id,side)
end

