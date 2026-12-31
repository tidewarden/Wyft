-- The Team Portals tab: explicit booking, arrival and completion controls.
local _, W = ...
local P = W.TeamPortals
local UI, T = W.UI, W.Theme
local Mod = W.Module("Portals.Panel", { "Portals.Service", "UI.Window", "Theme.Stack" })
local body, scroll, stack, selected, page = nil, nil, nil, 1, 1
local widgets = {}
local errorText, errorUntil
local WIDTH, GAP, BUTTON_H = 328, 8, 38
local CITY_WIDTH = (WIDTH - 2 * GAP) / 3
local PAGE_WIDTH = (WIDTH - GAP) / 2
local draw

local function act(fn, ...)
    errorText, errorUntil = nil, nil
    local ok, reason = fn(...)
    if not ok and reason then
        errorText, errorUntil = reason, W.Now() + 8
        W.Print(reason)
    end
    draw()
end

local function makeButton(parent, text, width, handler)
    local b = T.Pill(parent, text, "dark", width, BUTTON_H)
    -- Pill labels normally grow to fit. A fixed grid must wrap the label inside its own cell.
    b:SetSize(width, BUTTON_H)
    b.label:ClearAllPoints()
    b.label:SetPoint("LEFT", b, "LEFT", 8, 0)
    b.label:SetPoint("RIGHT", b, "RIGHT", -8, 0)
    T.Box(b.label, b, { min = width, max = width, pad = 16, lines = 2, grow = false })
    b:SetScript("OnClick", function() W.Safe("team portal", handler) end)
    return b
end

local function show(region, visible)
    if visible then region:Show() else region:Hide() end
end

draw = function()
    if not body or not body:IsVisible() then return end
    local b = P.Booking()
    local cities = P.Cities()
    local message = P.Status()
    if not b and #message > 75 then message = P.Advertising() and "Offering team portals." or "Select a mage to request a portal." end
    local showingError = errorText and W.Now() < errorUntil
    if showingError then message = errorText end
    widgets.status:SetPara(message)
    local mage = P.IsMage()
    local readiness
    local showReadiness = mage and (not b or (b.role == "mage" and (b.phase == "offered" or b.phase == "accepted" or b.phase == "arrived")))
    show(widgets.readiness, showReadiness)
    if showReadiness then
        readiness = P.Readiness()
        local function count(value) return value == nil and "unknown" or tostring(value) end
        local runeNote = readiness.reagentEconomy == true and " (not required: Reagent Economy)"
            or (readiness.reagentEconomy == nil and " (Legacy status unknown)" or "")
        local lines = { "Runes of Portals: " .. count(readiness.runes) .. runeNote,
            "Liminal Passage scrolls: " .. count(readiness.scrolls) .. (readiness.scrollReady and " (ready)" or " (not ready)") }
        for _, city in ipairs(readiness.cities) do
            local state = city.known == true and ((not b and city.ready) and "Ready to offer" or "Learned")
                or (city.known == false and "Not learned" or "Spellbook unavailable")
            lines[#lines + 1] = city.name .. " — " .. state
        end
        if b then
            if not readiness.reagentReady then lines[#lines + 1] = "Portal needs a rune or Reagent Economy." end
        elseif readiness.reason then lines[#lines + 1] = readiness.reason end
        widgets.readiness:SetPara(table.concat(lines, "\n"))
    end
    widgets.advertise:SetLabel(P.Advertising() and ((readiness and readiness.mask == 0) and "Stop offering (paused)" or "Stop offering portals") or "Offer team portals")
    show(widgets.advertise, mage and not b)
    show(widgets.fareLabel, P.IsMage() and not b)
    show(widgets.fare, P.IsMage() and not b)
    show(widgets.saveFare, P.IsMage() and not b)
    show(widgets.earnings, P.IsMage() and not b)
    if P.IsMage() and not b then
        widgets.fare:Sync()
        local totals = P.Stats()
        widgets.earnings:SetPara("Portal earnings: " .. W.Money(totals.earnings) .. " · Tips: " .. W.Money(totals.tips) .. " · Teams: " .. totals.teams)
    end
    show(widgets.refresh, not b)
    show(widgets.cityRow, not b and #cities > 0)
    for i, cityButton in ipairs(widgets.cities) do
        local city = cities[i]
        show(cityButton, city ~= nil)
        if city then
            cityButton:SetLabel(city.name)
            cityButton:SetStyle(i == selected and "primary" or "dark")
        end
    end
    local list = not b and not showingError and P.Providers(selected) or {}
    local maxPage = math.max(1, math.ceil(#list / 3))
    page = math.min(page, maxPage)
    widgets.heading:SetPara(b and (cities[b.city].name .. " — " .. b.name) or (cities[selected] and "Available mages for " .. cities[selected].name or "Choose a faction city"))
    for i, row in ipairs(widgets.rows) do
        local provider = list[(page - 1) * 3 + i]
        row.key = provider and provider.key or nil
        show(row, provider ~= nil)
        if provider then row:SetLabel("Book " .. provider.name .. " · " .. W.Money(provider.price)) end
    end
    show(widgets.pageRow, not b and maxPage > 1)
    show(widgets.previous, page > 1)
    show(widgets.next, page < maxPage)
    show(widgets.empty, not b and not showingError and #list == 0)
    show(widgets.quote, b ~= nil)
    if b then widgets.quote:SetPara("Team fare: " .. W.Money(b.price) .. " · Pay after arrival") end
    show(widgets.accept, b and b.role == "mage" and b.phase == "offered")
    show(widgets.arrival, b and b.role == "mage" and b.phase == "accepted")
    show(widgets.complete, b and b.role == "team" and b.phase == "portal")
    local paying = b and b.phase == "paying"
    show(widgets.payment, paying)
    show(widgets.trade, paying and P.Due(b) > 0 and not b.settled)
    show(widgets.tip, paying and b.role == "team" and P.Due(b) > 0)
    show(widgets.markPaid, paying and b.role == "mage" and not b.settled)
    show(widgets.cancel, b ~= nil and not b.settled)
    if paying then
        local due = P.Due(b)
        local paid = math.max(b.paid or 0, b.localPaid or 0)
        local detail = "Paid: " .. W.Money(paid) .. " · Fare remaining: " .. W.Money(due)
        if b.role == "team" then
            local pct = UI.TipPct and UI.TipPct() or 0
            local tip = UI.TipFor and UI.TipFor(b.price, pct) or 0
            widgets.tip:SetLabel("Tip: " .. pct .. "% (change)")
            detail = detail .. "\nType " .. W.Money(math.max(0, b.price + tip - paid)) .. " into the trade with " .. b.name .. "."
        else
            detail = detail .. "\nTrade with " .. b.name .. " at the destination. Confirm when the gold is correct."
        end
        widgets.payment:SetPara(detail)
    end
    show(widgets.invite, b and b.role == "team" and b.phase == "accepted")
    if b and b.role == "team" and b.phase == "accepted" then
        widgets.invite:SetPara("Invite manually: /invite " .. b.addr .. "\nStay at the inn until the mage arrives.")
    end
    scroll:SetContentHeight(stack:Layout() + 12)
end

local function build(frame)
    body = frame
    scroll = T.Scroll(body)
    scroll:SetPoint("TOPLEFT", body, "TOPLEFT", 0, -60)
    scroll:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", 0, 0)
    local content = scroll.content
    stack = T.Stack(content, { x = 16, top = 8 })
    local function add(region, gap)
        return stack:Add(region, { gap = gap or GAP })
    end
    local function button(text, handler)
        return add(makeButton(content, text, WIDTH, handler))
    end
    local title = add(T.Para(content, "title", "white", WIDTH, "bold"))
    title:SetPara("Team portals")
    local intro = add(T.Para(content, "sub", "muted", WIDTH))
    intro:SetPara("Gather at an inn, book a mage with Liminal Passage, then take a faction-city portal together.")
    widgets.readiness = add(T.Para(content, "body", "white", WIDTH))
    widgets.fareLabel = add(T.Para(content, "sub", "muted", WIDTH))
    widgets.fareLabel:SetPara("Portal fare for the entire team (0 = free)")
    widgets.fare = add(T.Field(content, WIDTH, 34, { max = 16,
        get = function() return P.Fare() == 0 and "0" or W.Money(P.Fare()) end,
        onCommit = function(text) act(P.SetFare, W.ParseMoney(text)) end }))
    widgets.saveFare = button("Save portal fare", function() act(P.SetFare, W.ParseMoney(widgets.fare:Text())) end)
    widgets.advertise = button("Offer team portals", function() act(P.SetAdvertising, not P.Advertising()) end)
    widgets.earnings = add(T.Para(content, "sub", "muted", WIDTH))
    widgets.cityRow = add(CreateFrame("Frame", nil, content))
    widgets.cityRow:SetSize(WIDTH, BUTTON_H)
    widgets.cities = {}
    for i = 1, 3 do
        local index = i
        local city = makeButton(widgets.cityRow, "", CITY_WIDTH, function() selected, page = index, 1; draw() end)
        city:SetPoint("TOPLEFT", widgets.cityRow, "TOPLEFT", (i - 1) * (CITY_WIDTH + GAP), 0)
        widgets.cities[i] = city
    end
    widgets.refresh = button("Find mages", function() act(P.Discover) end)
    widgets.heading = add(T.Para(content, "body", "white", WIDTH, "medium"), 12)
    widgets.status = add(T.Para(content, "sub", "white", WIDTH))
    widgets.quote = add(T.Para(content, "body", "white", WIDTH, "medium"))
    widgets.rows = {}
    for i = 1, 3 do
        local row
        row = button("Book mage", function() if row.key then act(P.Request, row.key, selected) end end)
        widgets.rows[i] = row
    end
    widgets.empty = add(T.Para(content, "sub", "muted", WIDTH))
    widgets.empty:SetPara("No mages listed. Ask a mage with this Wyft update to offer team portals.")
    widgets.pageRow = add(CreateFrame("Frame", nil, content))
    widgets.pageRow:SetSize(WIDTH, BUTTON_H)
    widgets.previous = makeButton(widgets.pageRow, "Previous", PAGE_WIDTH, function() page = page - 1; draw() end)
    widgets.previous:SetPoint("TOPLEFT", widgets.pageRow, "TOPLEFT", 0, 0)
    widgets.next = makeButton(widgets.pageRow, "Next", PAGE_WIDTH, function() page = page + 1; draw() end)
    widgets.next:SetPoint("TOPRIGHT", widgets.pageRow, "TOPRIGHT", 0, 0)
    widgets.invite = add(T.Para(content, "sub", "white", WIDTH))
    widgets.accept = button("Accept team booking", function() act(P.Accept) end)
    widgets.arrival = button("I reached the team's inn", function() act(P.AtInn) end)
    widgets.complete = button("Everyone has travelled", function() act(P.ConfirmTeam) end)
    widgets.payment = add(T.Para(content, "body", "white", WIDTH))
    widgets.tip = button("Tip: 0% (change)", function()
        local stops = UI.TIP_STOPS or { 0, 10, 20 }
        local pct = UI.TipPct and UI.TipPct() or 0
        for i, value in ipairs(stops) do
            if value == pct then UI.SetTipPct(stops[i % #stops + 1]); break end
        end
        draw()
    end)
    widgets.trade = button("Open trade", function() act(P.OpenTrade) end)
    widgets.markPaid = button("Mark paid manually", function() act(P.MarkPaid) end)
    widgets.cancel = button("Cancel booking", function() act(P.Cancel) end)
    body:HookScript("OnShow", function() if not P.Booking() then P.Discover() end; draw() end)
    draw()
end

function Mod.Open()
    if not P.Available() then W.Print("Team portals are unavailable in this build."); return end
    UI.Toggle(true)
    UI.SelectTab("Portals")
end
W.OnLogin(function() if P.Available() then UI.AddTab("Portals", build) end end)
W.Listen("TEAM_PORTALS", draw)

-- Use the ordinary ride toast style and driver sound preference for time-sensitive requests.
-- A held notification must still refer to the active booking when displayed or clicked.
local function portalNotice(b, kind)
    if not b or not UI.Toast then return end
    local phase = b.phase
    local function current()
        return P.Booking() == b and b.phase == phase and W.Now() < b.expires
    end
    if not current() then return end
    local city = P.Cities()[b.city]
    if not city then return end
    local name = W.ShowName and W.ShowName(b.name, b.role == "mage" and "rider" or "driver", "as") or b.name
    local text, style
    if kind == "request" then
        text, style = name .. " requested a portal to " .. city.name .. " · " .. W.Money(b.price), "ask"
        if not (W.db and (W.db.driverSounds == "fares" or W.db.driverSounds == "off")) then
            if W.Sound then W.Sound("found") end
            if type(FlashClientIcon) == "function" then pcall(FlashClientIcon) end
        end
    elseif kind == "accepted" then
        text, style = name .. " accepted your portal to " .. city.name .. ".", "found"
    elseif kind == "portal" then
        text, style = "Portal to " .. city.name .. " is open!", "summon"
    else return end
    local function showNotice()
        if current() then
            UI.Toast(text, style, function() if current() then Mod.Open() end end, true)
        end
    end
    if UI.WhenMayOpen then
        UI.WhenMayOpen("toastnow", showNotice, { key = "team-portal:" .. b.id .. ":" .. phase, max = math.max(0, b.expires - W.Now()) })
    else showNotice() end
end
W.Listen("TEAM_PORTAL_NOTICE", portalNotice)
