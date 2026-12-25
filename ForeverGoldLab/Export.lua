local _, ns = ...
local MARKET, DAY, PAGE_ROWS = "PvP Alliance", 86400, 500
local HEADER = "FGL1\tUS\t" .. MARKET
local panel

local function inMarket(getMarket)
    local region = GetCurrentRegion and GetCurrentRegion()
    local name = GetCurrentRegionName and GetCurrentRegionName()
    if getMarket() == MARKET and (region == 1 or name == "US")
        and (not region or region == 1) and (not name or name == "" or name == "US") then
        return true
    end
    if panel then panel:Hide() end
    print("Goblinomics: export requires a confirmed US PvP Alliance market.")
end

local function positive(n)
    return type(n) == "number" and n > 0 and n < math.huge
end

local function quantity(n)
    return positive(n) and n % 1 == 0 and n or 0
end

-- Keep the original row references as the collector replaces daily rows and rotates scans.
-- Only the requested page is converted to text.
local function snapshot(markets, epoch, now)
    local market = markets[MARKET] or {}
    local daily, scans = market.daily or {}, market.scans or {}
    epoch = epoch or next(daily) or 0
    local first = now - (now - epoch) % DAY - 30 * DAY
    local pages, count = {}, 0
    local function add(kind, at, rows)
        local group
        for id, row in pairs(rows) do
            local valid
            if kind == "daily" then
                valid = positive(row.low) and positive(row.high) and row.high >= row.low
            else
                valid = positive(row.min)
            end
            if ns.items[id] and valid and not row.lowerBound and not row.partial then
                if count == 0 then
                    pages[#pages + 1] = {}
                    group = nil
                end
                if not group then
                    group = {kind = kind, at = at, rows = {}}
                    local page = pages[#pages]
                    page[#page + 1] = group
                end
                group.rows[id] = row
                count = (count + 1) % PAGE_ROWS
            end
        end
    end
    for day = first, now, DAY do
        if daily[day] then add("daily", day, daily[day]) end
    end
    local function collect(kind, list)
        for _, scan in ipairs(list or {}) do
            local matched = scan.observedMarket == MARKET or (kind ~= "fojji" and not scan.observedMarket)
            if matched and not scan.partial and not scan.lowerBound and positive(scan.at)
                and scan.at % 1 == 0 and scan.at >= first and scan.at <= now and scan.rows then
                add(kind, scan.at, scan.rows)
            end
        end
    end
    collect("listings", scans.listings)
    collect("summary", scans.summary)
    for _, store in pairs(markets) do
        collect("fojji", store.scans and store.scans.fojji)
    end
    return pages
end

local function encode(page)
    local lines = {HEADER}
    for _, group in ipairs(page) do
        for id, row in pairs(group.rows) do
            local price, qty, extra = row.min, quantity(row.qty), 0
            if group.kind == "daily" then
                price, qty, extra = row.low, quantity(row.peakQty), row.high
            elseif group.kind == "listings" then
                local level = row.levels and row.levels[1]
                if level and level[1] == price then
                    extra = quantity(level[2])
                    if extra > qty then extra = 0 end
                end
            end
            lines[#lines + 1] = string.format("%s\t%.0f\t%d\t%.15g\t%.0f\t%.15g",
                group.kind, group.at, id, price, qty, extra)
        end
    end
    return table.concat(lines, "\n")
end

local function build(getMarket)
    local f = CreateFrame("Frame", "ForeverGoldLabExport", UIParent)
    f:Hide()
    f:SetSize(640, 410)
    f:SetPoint("CENTER")
    f:SetFrameStrata("FULLSCREEN_DIALOG")
    f:EnableMouse(true)
    table.insert(UISpecialFrames, "ForeverGoldLabExport")
    local bg = f:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(0.043, 0.062, 0.093, 0.99)
    local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 18, -16)
    local hint = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    hint:SetPoint("TOPLEFT", 18, -42)
    hint:SetText("Press Ctrl+C to copy. Paste each page in order before moving to the next.")

    local scroll = CreateFrame("ScrollFrame", nil, f)
    scroll:SetPoint("TOPLEFT", 18, -70)
    scroll:SetPoint("BOTTOMRIGHT", -18, 56)
    local edit = CreateFrame("EditBox", nil, scroll)
    edit:SetSize(598, 20)
    edit:SetFontObject(GameFontHighlight)
    edit:SetAutoFocus(false)
    edit:SetMultiLine(true)
    edit:SetMaxLetters(0)
    scroll:SetScrollChild(edit)
    scroll:EnableMouseWheel(true)
    scroll:SetScript("OnMouseWheel", function(self, delta)
        self:SetVerticalScroll(math.max(0, math.min(self:GetVerticalScrollRange(), self:GetVerticalScroll() - delta * 40)))
    end)

    local pages, index, value
    local function button(x, label)
        local b = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
        b:SetSize(96, 26)
        b:SetPoint("BOTTOMLEFT", x, 14)
        b:SetText(label)
        return b
    end
    local prev, nextPage, close = button(16, "Previous"), button(120, "Next"), button(528, "Close")
    local function showPage(i)
        if not inMarket(getMarket) or not pages[i] then return end
        index, value = i, encode(pages[i])
        title:SetText(string.format("Goblinomics    /    US PvP Alliance    /    Page %d of %d", i, #pages))
        prev:SetEnabled(i > 1)
        nextPage:SetEnabled(i < #pages)
        edit:SetText(value)
        edit:SetCursorPosition(0)
        scroll:SetVerticalScroll(0)
        edit:SetFocus()
        edit:HighlightText()
    end
    prev:SetScript("OnClick", function() showPage(index - 1) end)
    nextPage:SetScript("OnClick", function() showPage(index + 1) end)
    close:SetScript("OnClick", function() f:Hide() end)
    edit:SetScript("OnEscapePressed", function() f:Hide() end)
    edit:SetScript("OnMouseUp", function(self) self:HighlightText() end)
    edit:SetScript("OnTextChanged", function(self, user)
        if user then self:SetText(value) self:HighlightText() end
    end)
    f:SetScript("OnHide", function()
        edit:ClearFocus()
        edit:SetText("")
        pages, index, value = nil, nil, nil
    end)
    function f:Open(data)
        pages = data
        self:Show()
        showPage(1)
    end
    return f
end

function ns.export(getMarket)
    if not inMarket(getMarket) then return end
    local epoch = ns.dayEpoch()
    local pages = snapshot(ForeverGoldLabDB.markets, epoch, time())
    if #pages == 0 then
        if panel then panel:Hide() end
        print("Goblinomics: no matching history to export in the last 30 days or today.")
        return
    end
    if not panel then panel = build(getMarket) end
    panel:Open(pages)
end
