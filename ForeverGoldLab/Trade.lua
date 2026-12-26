local _,ns=...
local panel
local W,H,PAGE=888,552,11
local ink,gold,dim={.93,.95,1},{1,.8,.4},{.65,.73,.83}
local mint,warn,slate={.35,.91,.75},{1,.6,.52},{.12,.17,.23}
local focus,surface,dark={.15,.24,.29},{.08,.11,.16},{.043,.062,.093,.99}
local rarity={[3]={.34,.67,1},[4]={.83,.52,1}}

local function coin(copper)
    local n=math.ceil(copper)
    local g,s,c=math.floor(n/10000),math.floor(n/100)%100,n%100
    local parts={}
    if g>0 then parts[#parts+1]=string.format("%.0fg",g) end
    if s>0 then parts[#parts+1]=s.."s" end
    if c>0 or n==0 then parts[#parts+1]=c.."c" end
    return table.concat(parts," ")
end

local function readCount(fn,...)
    if not fn then return end
    local ok,v=pcall(fn,...)
    if ok and not (issecretvalue and issecretvalue(v)) and type(v)=="number" and v>=0 then return v end
end

local function position(obj,parent,x,y,w,h)
    obj:SetPoint("TOPLEFT",parent,"TOPLEFT",x,-y)
    obj:SetSize(w,h)
    return obj
end

local function box(p,x,y,w,h,color)
    local bg=position(p:CreateTexture(nil,"BACKGROUND"),p,x,y,w,h)
    bg:SetColorTexture(unpack(color))
    return bg
end

local function label(p,x,y,w,h,text,color,align,font)
    local t=position(p:CreateFontString(nil,"OVERLAY",font or "GameFontHighlight"),p,x,y,w,h)
    t:SetJustifyH(align or "LEFT")
    t:SetTextColor(unpack(color or ink))
    t:SetText(text)
    return t
end

local function button(p,x,y,w,h,caption,action)
    local b=position(CreateFrame("Button",nil,p),p,x,y,w,h)
    b.bg=box(b,0,0,w,h,slate)
    b.text=label(b,0,0,w,h,caption,ink,"CENTER")
    local hover=b:CreateTexture(nil,"HIGHLIGHT")
    hover:SetAllPoints()
    hover:SetColorTexture(1,1,1,.09)
    b:SetScript("OnClick",action)
    return b
end

local function input(p,x,y,w,limit,numeric)
    local bg=box(p,x,y,w,29,slate)
    local e=position(CreateFrame("EditBox",nil,p),p,x+7,y,w-14,29)
    e:SetAutoFocus(false)
    e:SetFontObject(GameFontHighlight)
    e:SetMaxLetters(limit)
    if numeric then e:SetNumeric(true) end
    e:SetScript("OnEditFocusGained",function(self) bg:SetColorTexture(unpack(focus)) self:HighlightText() end)
    e:SetScript("OnEditFocusLost",function() bg:SetColorTexture(unpack(slate)) end)
    e:SetScript("OnEnterPressed",function(self) self:ClearFocus() end)
    e:SetScript("OnEscapePressed",function(self) self:ClearFocus() end)
    return e
end

local function tooltip(b)
    b:SetScript("OnEnter",function(self)
        if self.item and GameTooltip and GameTooltip.SetItemByID then
            GameTooltip:SetOwner(self,"ANCHOR_RIGHT")
            GameTooltip:SetItemByID(self.item)
            GameTooltip:Show()
        end
    end)
    b:SetScript("OnLeave",function() if GameTooltip then GameTooltip:Hide() end end)
end

local function number(edit)
    local value=edit:GetText()
    if value:match("^%d+$") then return tonumber(value) end
end

local function estimate(q,n,limit,owned,asking)
    if not n or n<1 then return nil,"Enter a quantity of at least one." end
    if asking then
        if not owned then return nil,"Inventory unavailable. Check your bags." end
        if owned<n then return nil,"Only "..owned.." in bags. Reduce the quantity." end
        local g,s,c=number(asking.g),number(asking.s),number(asking.c)
        if not g or not s or not c or s>99 or c>99 then return nil,"Enter gold, silver and copper as whole numbers." end
        local price=g*10000.0+s*100+c
        if price==0 then return nil,"Enter a positive unit price." end
        local gross=price*n
        if gross>90071992547409 then return nil,"Reduce price or quantity." end
        local net=math.floor(gross*95/100)
        return {price=price,total=net},"Gross "..coin(gross).."   /   Est. 5% fee "..coin(gross-net).."   /   Before deposits"
    end
    if q.stack and n%q.stack~=0 then return nil,"Use whole stacks of "..q.stack.." units." end
    local left,spent,last=n,0.0
    for i=1,math.min(5,#(q.levels or {})) do
        local tier=q.levels[i]
        local take=math.min(left,tier[2])
        spent=spent+tier[1]*take
        left=left-take
        last=tier[1]
        if left==0 then break end
    end
    if q.stack then spent=math.floor(spent+0.5) end
    if left>0 then return nil,"Only "..(n-left).." units priced in these tiers. Reduce the quantity." end
    if limit and last>limit then return nil,"Above the unit price cap at "..coin(last)..". Reduce the quantity.",spent end
    local money=readCount(GetMoney)
    if money and spent>money then return nil,"Insufficient funds for "..coin(spent).."." end
    local note=limit and "Within unit price cap" or "No watchlist cap"
    return {price=last,total=spent},note.."   /   Last unit "..coin(last).."   /   "..(money and ("Wallet "..coin(money)) or "Check wallet")
end

local function build()
    local f=CreateFrame("Frame","GoblinomicsTrade",UIParent)
    f:Hide()
    f:SetFrameStrata("DIALOG")
    f:SetMovable(true)
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart",f.StartMoving)
    f:SetScript("OnDragStop",f.StopMovingOrSizing)
    table.insert(UISpecialFrames,"GoblinomicsTrade")
    local main=position(CreateFrame("Frame",nil,f),f,0,0,W,H)
    local guide=position(CreateFrame("Frame",nil,f),f,0,0,316,246)
    local function chrome(part,w,h,title)
        box(part,0,0,w,h,dark)
        box(part,0,0,w,2,gold)
        label(part,16,10,242,28,title,gold,"LEFT","GameFontNormalLarge")
        button(part,w-44,10,28,26,"X",function() f:Hide() end)
    end
    chrome(main,W,H,"Goblinomics   /   Trade")
    chrome(guide,316,246,"Goblinomics   /   Guide")
    local stamp=label(main,244,10,270,28,"",dim)
    button(main,520,10,110,27,"Dashboard",function() ns.toggle(ns.marketKey) end)
    local search=input(main,16,59,288,64)
    local hint=label(main,24,59,268,29,"Find an item by name or ID",dim)
    local pager=label(main,16,498,154,28,"",dim)
    local empty=label(main,337,168,510,160,"",dim,"CENTER")
    local d=position(CreateFrame("Frame",nil,main),main,320,53,552,483)
    box(d,0,0,552,483,surface)
    local portrait=position(CreateFrame("Button",nil,d),d,16,14,40,40)
    portrait.icon=position(portrait:CreateTexture(nil,"ARTWORK"),portrait,0,0,40,40)
    tooltip(portrait)
    local name=label(d,67,10,466,28,"",gold,"LEFT","GameFontNormalLarge")
    local stats=label(d,67,37,472,21,"",dim)
    local cap=label(d,14,61,515,24,"",gold)
    local cols={{10,130,"Unit price"},{145,70,"Units"},{219,85,"Through"},{309,120,"Total cost"},{437,75,""}}
    local function cell(p,j,y,text,color)
        local col=cols[j]
        return label(p,col[1],y,col[2],26,text,color,j==1 and "LEFT" or "RIGHT","GameFontHighlightSmall")
    end
    local head=position(CreateFrame("Frame",nil,d),d,14,87,524,26)
    for j,col in ipairs(cols) do cell(head,j,0,col[3],dim) end
    local note=label(d,17,258,518,23,"",dim,"LEFT","GameFontHighlightSmall")
    label(d,17,289,73,29,"Quantity",dim)
    local qty=input(d,91,289,82,7,true)
    local asking=position(CreateFrame("Frame",nil,d),d,191,289,350,29)
    label(asking,0,0,70,29,"Unit ask",dim)
    local edits={g=input(asking,70,0,94,8,true),s=input(asking,187,0,55,2,true),c=input(asking,265,0,55,2,true)}
    label(asking,168,0,18,29,"g",gold)
    label(asking,246,0,18,29,"s",dim)
    label(asking,324,0,18,29,"c",warn)
    local totalLabel=label(d,17,335,170,28,"",dim)
    local total=label(d,187,335,348,28,"",mint,"RIGHT","GameFontNormalLarge")
    local status=label(d,17,365,520,42,"",dim)
    local help=label(d,17,418,355,48,"",dim,"LEFT","GameFontHighlightSmall")
    local copy=input(guide,15,49,286,160)
    local order=label(guide,16,83,285,54,"",mint)
    local directions=label(guide,16,135,285,66,"",ink)
    local tip=label(guide,16,203,196,33,"",dim,"LEFT","GameFontHighlightSmall")

    local book,id,side,plan
    local items,matches,offset={}, {},0
    local slots,tiers={},{}
    local prev,nextPage
    local sync,selectItem,filter,refresh,changeSide
    local function layout(compact)
        for _,e in ipairs({search,copy,qty,edits.g,edits.s,edits.c}) do e:ClearFocus() end
        guide:SetShown(compact)
        main:SetShown(not compact)
        f:ClearAllPoints()
        if compact then
            f:SetSize(316,246)
            f:SetPoint("RIGHT",UIParent,"RIGHT",-12,0)
        else
            f:SetSize(W,H)
            f:SetPoint("CENTER")
        end
        f:SetScale(math.min(1,(UIParent:GetWidth()-24)/f:GetWidth(),(UIParent:GetHeight()-24)/f:GetHeight()))
    end
    local function setAsk(price)
        local amount=math.ceil(price)
        edits.g:SetText(string.format("%.0f",math.floor(amount/10000)))
        edits.s:SetText(tostring(math.floor(amount/100)%100))
        edits.c:SetText(tostring(amount%100))
    end
    local buy=button(main,640,10,90,27,"Buy",function() changeSide("buy") end)
    local sell=button(main,736,10,90,27,"Sell",function() changeSide("sell") end)
    local show=button(d,391,423,144,36,"Show guide",function()
        if not sync() or not plan then return end
        layout(true)
        copy:SetText(book.quotes[id].name)
        copy:SetFocus()
        copy:HighlightText()
    end)
    button(guide,222,204,79,28,"Back",function() layout(false) sync() end)
    copy:SetScript("OnMouseUp",function(self) self:HighlightText() end)
    copy:SetScript("OnTextChanged",function(self,user)
        if user and book and id then self:SetText(book.quotes[id].name) self:HighlightText() end
    end)
    for i=1,5 do
        local b=button(d,14,113+(i-1)*29,524,27,"",function(self)
            if not sync() or not id or not self.price then return end
            if side=="sell" then setAsk(self.price) else qty:SetText(tostring(self.units)) end
            refresh()
        end)
        b.cells={}
        for j=1,#cols do b.cells[j]=cell(b,j,0,"",j==5 and mint or ink) end
        tiers[i]=b
    end
    local function guideText(n)
        local selling=side=="sell"
        order:SetText(string.format("%s %d   /   %s %s\n%s %s",selling and "Sell" or "Buy",n,
            selling and "Unit ask" or "Up to",coin(plan.price),selling and "Est. net" or "Est. cost",coin(plan.total)))
        directions:SetText(selling and "Open Sell. Drag the item from your bags. Verify the unit price, quantity, deposit and duration before posting." or
            "Copy the name with Ctrl+C. Paste it in Buy and search. Check each stack, unit price and final total before confirming.")
        tip:SetText((book.quotes[id].verified and "Item check" or "Scan estimate").."   /   #"..id)
    end
    refresh=function()
        if not book or not id then return end
        local q=book.quotes[id]
        local owned=readCount((C_Item and C_Item.GetItemCount) or GetItemCount,id,false,false,false,false)
        stats:SetText("#"..id.."    /    Listed "..q.qty.."    /    Owned "..(owned or "?"))
        local n=number(qty)
        local msg,blockedCost
        plan,msg,blockedCost=estimate(q,n,book.caps and book.caps[id],owned,side=="sell" and edits)
        total:SetText(plan and coin(plan.total) or blockedCost and coin(blockedCost) or "-")
        total:SetTextColor(unpack(plan and mint or warn))
        status:SetText(msg)
        status:SetTextColor(unpack(plan and dim or warn))
        show:SetEnabled(plan~=nil)
        show:SetAlpha(plan and 1 or .42)
        if plan then guideText(n) elseif guide:IsShown() then layout(false) end
    end
    for _,e in ipairs({qty,edits.g,edits.s,edits.c}) do
        e:SetScript("OnTextChanged",function(_,user) if user then sync() end end)
    end
    changeSide=function(mode,opening)
        side=mode
        local selling=side=="sell"
        buy.bg:SetColorTexture(unpack(selling and slate or focus))
        sell.bg:SetColorTexture(unpack(selling and focus or slate))
        buy.text:SetTextColor(unpack(selling and ink or gold))
        sell.text:SetTextColor(unpack(selling and gold or ink))
        asking:SetShown(selling)
        totalLabel:SetText(selling and "Estimated proceeds" or "Estimated cost")
        help:SetText(selling and "Confirm sellable stock and the deposit in the AH." or "Choose your own quantity. Confirm stack sizes and prices in the AH.")
        for _,b in ipairs(tiers) do b.cells[5]:SetText(selling and "Match" or "Fill") end
        if not opening then sync() end
    end
    local function paintList()
        for i,b in ipairs(slots) do
            local row=matches[i+offset]
            b:SetShown(row~=nil)
            b.item=row and row.id
            if row then
                b.bg:SetColorTexture(unpack(id==row.id and focus or surface))
                b.name:SetText(row.q.name)
                b.name:SetTextColor(unpack(rarity[row.q.quality] or ink))
                local icon=C_Item and C_Item.GetItemIconByID
                b.icon:SetTexture(icon and icon(row.id) or 134400)
            end
        end
        pager:SetText(#matches==0 and "0 items" or string.format("%d to %d of %d",offset+1,math.min(offset+PAGE,#matches),#matches))
        prev:SetEnabled(offset>0)
        prev:SetAlpha(offset>0 and 1 or .4)
        nextPage:SetEnabled(offset+PAGE<#matches)
        nextPage:SetAlpha(offset+PAGE<#matches and 1 or .4)
    end
    selectItem=function(selected)
        id,plan=selected,nil
        paintList()
        d:SetShown(id~=nil)
        empty:SetShown(id==nil)
        if not id then
            empty:SetText(#matches==0 and "No matches. Try an item name or ID." or "Item unavailable. Select another item.")
            return
        end
        local q=book.quotes[id]
        local limit=book.caps and book.caps[id]
        name:SetText(q.name)
        name:SetTextColor(unpack(rarity[q.quality] or gold))
        portrait.item=id
        local icon=C_Item and C_Item.GetItemIconByID
        portrait.icon:SetTexture(icon and icon(id) or 134400)
        cap:SetText("Lowest ask   "..coin(q.min).."      /      Watchlist cap per unit   "..(limit and coin(limit) or "Unavailable"))
        local units,cost=0,0.0
        for i,b in ipairs(tiers) do
            local t=q.levels and q.levels[i]
            b:SetShown(t~=nil)
            b.price=t and t[1]
            if t then
                units,cost=units+t[2],cost+t[1]*t[2]
                b.units=units
                b.cells[1]:SetText(coin(t[1]))
                b.cells[1]:SetTextColor(unpack(limit and t[1]>limit and warn or ink))
                b.cells[2]:SetText(tostring(t[2]))
                b.cells[3]:SetText(tostring(units))
                b.cells[4]:SetText(coin(cost))
            end
        end
        note:SetText(units>0 and "Up to five tiers. Through and total are cumulative. Prices round up to copper." or
            "Quantity at this price is unknown. Run a listing scan.")
        qty:SetText(tostring(side=="buy" and q.stack or 1))
        setAsk(q.min)
        refresh()
    end
    for i=1,PAGE do
        local b=button(main,16,99+(i-1)*35,288,33,"",function(self)
            if sync() then selectItem(self.item) end
        end)
        b.icon=position(b:CreateTexture(nil,"ARTWORK"),b,5,4,25,25)
        b.name=label(b,39,1,242,31,"",ink)
        b.name:SetWordWrap(false)
        tooltip(b)
        slots[i]=b
    end
    local function page(step)
        if not sync() then return end
        if step>0 and offset+PAGE>=#matches then return end
        offset=math.max(0,math.min(offset+step,#matches-1))
        paintList()
    end
    prev=button(main,171,498,63,28,"Prev",function() page(-PAGE) end)
    nextPage=button(main,240,498,64,28,"Next",function() page(PAGE) end)
    main:EnableMouseWheel(true)
    main:SetScript("OnMouseWheel",function(_,delta) page(-3*delta) end)
    filter=function(wanted)
        local query=search:GetText():lower()
        matches,offset={},0
        local selected
        for _,row in ipairs(items) do
            if query=="" or tostring(row.id)==query or row.lower:find(query,1,true) then
                matches[#matches+1]=row
                if row.id==wanted then
                    selected=wanted
                    offset=math.floor((#matches-1)/PAGE)*PAGE
                end
            end
        end
        if not wanted and matches[1] then selected=matches[1].id end
        selectItem(selected)
        if wanted and not selected and book and ns.quoteRetired and ns.quoteRetired(book.key,wanted,book.at) then
            empty:SetText("Price changed or expired. Verify "..ns.items[wanted].." again in the dashboard.")
        end
    end
    search:SetScript("OnTextChanged",function(self,user)
        hint:SetShown(self:GetText()=="")
        if user and sync() then filter() end
    end)
    sync=function(open,wanted)
        local latest,reason=ns.tradeBook()
        local changed=not book or not latest or book.at~=latest.at or book.key~=latest.key or book.quotes~=latest.quotes
        if open or changed then
            if guide:IsShown() then layout(false) end
            items,book={},latest
            if latest then
                for _,itemID in ipairs(book.ids) do
                    local q=book.quotes[itemID]
                    if q and q.name and not q.ambiguous and (q.classID~=2 and q.classID~=4 or rarity[q.quality]) then
                        items[#items+1]={id=itemID,q=q,lower=q.name:lower()}
                    end
                end
                table.sort(items,function(a,b)
                    if a.lower==b.lower then return a.id<b.id end
                    return a.lower<b.lower
                end)
            end
            if open then filter(wanted) else filter(id) end
        end
        if not book then
            stamp:SetText("No active scan")
            empty:SetText(reason or "Open the auction house and run a fresh scan.")
            return false
        end
        local at=id and book.quotes[id].verified
        stamp:SetText(book.key.."    /    "..(at and "Verified "..(time()-at).."s ago" or
            "Scan "..math.floor((time()-book.at)/60).."m ago"))
        if not changed and not open then refresh() end
        return not changed
    end
    local elapsed=0
    f:SetScript("OnUpdate",function(_,dt)
        elapsed=elapsed+dt
        if elapsed>=1 then elapsed=0 sync() end
    end)
    f:RegisterEvent("AUCTION_HOUSE_CLOSED")
    f:SetScript("OnEvent",function() f:Hide() end)
    f:SetScript("OnHide",function()
        layout(false)
        book,id,items,matches,plan=nil,nil,{},{},nil
    end)
    function f:Open(wanted,mode)
        layout(false)
        search:SetText("")
        changeSide(mode=="sell" and "sell" or "buy",true)
        sync(true,wanted)
        self:Show()
    end
    return f
end

function ns.openTrade(id,side)
    if not panel then panel=build() end
    panel:Open(id,side)
end

function ns.closeTrade()
    if panel then panel:Hide() end
end
