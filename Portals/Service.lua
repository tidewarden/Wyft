-- Team portal bookings. Separate wire kinds keep ordinary rides and Eats orders intact.
local _, W = ...
local P = W.Module("Portals.Service", { "Net.Base", "Net.Transport", "Eats.Order" })
W.TeamPortals = P

-- This service reuses the existing Liminal Passage item/cooldown and inn checks.
function P.Available()
    return W.Eats ~= nil and type(W.Eats.HasScrollReady) == "function" and type(W.Eats.IsResting) == "function"
end

local cities = {
    A = { { name = "Stormwind", map = 1453, spell = 10059 }, { name = "Ironforge", map = 1455, spell = 11416 }, { name = "Darnassus", map = 1457, spell = 11419 } },
    H = { { name = "Orgrimmar", map = 1454, spell = 11417 }, { name = "Undercity", map = 1458, spell = 11418 }, { name = "Thunder Bluff", map = 1456, spell = 11420 } },
}
local providers, booking = {}, nil
local advertising, advertisedMask, lastBeacon = false, 0, -120
local lastRequest, lastAsk, lastReply = -120, -120, -120
local nextBeaconAttempt, lastAttemptMask, advertisedPrice = 0, 0, nil
local DEFAULT_FARE, MAX_FARE = 5000, 99999999
local PORTAL_RUNE, LIMINAL_SCROLL = 17032, 213548
-- Forever Legacy tree 1189, Reagent Economy node 110309 (spell 1225503).
local REAGENT_TREE, REAGENT_NODE = 1189, 110309
local PAYMENT_TTL = 600
local PROTOCOL = "p2"
local status = "Choose a city and an available mage."
local BEACON_INTERVAL, PROVIDER_TTL = 60, 150
local REQUEST_TTL, BOOKING_TTL, PORTAL_TTL = 45, 600, 180
local MAX_PROVIDERS = 50

function P.Cities() return cities[W.Faction()] or {} end
function P.IsMage() return P.Available() and W.Eats.IsMage() == true end
function P.Status() return status end
function P.Advertising() return advertising end
function P.Booking() return booking end
local function copper(value, max)
    local n = tonumber(value)
    if n and n >= 0 and n <= max and n == math.floor(n) then return n end
end
local function fare(value) return copper(value, MAX_FARE) end
function P.Fare()
    local c = W.Char()
    return fare(c.portalFare) or DEFAULT_FARE
end
local function stats()
    local c = W.Char()
    if type(c.portalStats) ~= "table" then c.portalStats = {} end
    return c.portalStats
end
function P.Stats()
    local s = stats()
    return { earnings = tonumber(s.earnings) or 0, tips = tonumber(s.tips) or 0, teams = tonumber(s.teams) or 0 }
end
local function notePayment(b, amount)
    local s = stats()
    s.earnings = (tonumber(s.earnings) or 0) + amount
    s.tips = (tonumber(s.tips) or 0) + math.max(0, b.paid + amount - b.price) - math.max(0, b.paid - b.price)
end
local function noteCompleted(b)
    if b.role ~= "mage" or b.counted then return end
    b.counted = true
    local s = stats()
    s.teams = (tonumber(s.teams) or 0) + 1
end
function P.Due(b)
    b = b or booking
    if not b then return 0 end
    return math.max(0, b.price - math.max(b.paid or 0, b.localPaid or 0))
end
local function clock() return W.Now() end
local function changed(message)
    if message then status = message end
    W.Fire("TEAM_PORTALS")
end
local function peerMessage(address, action, id, city, amount)
    return W.SendTo(address, "TQ", PROTOCOL, action, id, city or "", W.Faction(), W.RealmClaimTag() or "", amount or "") == true
end
local function sameWorld(faction, claim)
    if faction ~= W.Faction() or not cities[faction] then return false end
    local _, other = W.Mod("Net.Beacons").claimType(claim)
    return not other
end
local function hasCity(mask, city)
    return math.floor(mask / (2 ^ (city - 1))) % 2 == 1
end
-- Count only items the Mage is carrying, never items left in their bank.
local function countItem(id)
    local item = W.Plain(rawget(_G, "C_Item"))
    local fn = type(item) == "table" and W.Plain(item.GetItemCount) or nil
    if type(fn) ~= "function" then fn = W.Plain(rawget(_G, "GetItemCount")) end
    if type(fn) ~= "function" then return nil end
    local ok, count = pcall(fn, id, false, false)
    return ok and W.Num(count) or nil
end

-- IsPlayerSpell and IsSpellKnown can differ across clients. Only an explicit true
-- from a spellbook API proves a learned portal; generic spell information does not.
local function knownPortal(spell)
    local read = false
    for _, api in ipairs({ "IsPlayerSpell", "IsSpellKnown" }) do
        local fn = W.Plain(rawget(_G, api))
        if type(fn) == "function" then
            local ok, value = pcall(fn, spell)
            if ok then
                local answer = W.Plain(value)
                if answer == true then return true end
                if answer == false then read = true end
            end
        end
    end
    if read then return false end
    return nil
end
-- The Legacy tree is separate from class talents. Read the active rank, not
-- staged purchases or PvP preparation buffs, and do not infer it from the player's level.
local function reagentEconomy()
    local traits = W.Plain(rawget(_G, "C_Traits"))
    if type(traits) ~= "table" then return nil end
    local getConfig, getNode = W.Plain(traits.GetConfigIDByTreeID), W.Plain(traits.GetNodeInfo)
    if type(getConfig) ~= "function" or type(getNode) ~= "function" then return nil end
    local ok, config = pcall(getConfig, REAGENT_TREE)
    config = ok and W.Num(config) or nil
    if not config or config <= 0 then return nil end
    local read, node = pcall(getNode, config, REAGENT_NODE)
    node = read and W.Plain(node) or nil
    if type(node) ~= "table" or W.Num(node.ID) ~= REAGENT_NODE then return nil end
    local rank = W.Num(node.activeRank)
    if rank ~= nil then return rank > 0 end
    return nil
end
local function portalReagent()
    local runes, economy = countItem(PORTAL_RUNE), reagentEconomy()
    return runes, economy, economy == true or (runes ~= nil and runes > 0)
end
local function reagentReason(runes, economy)
    if economy == nil then return "Reagent Economy status unavailable. Wait for Legacy data or carry a Rune of Portals." end
    if runes == nil then return "Rune of Portals count unavailable; check your bags." end
    return "You need a Rune of Portals or the Reagent Economy Legacy perk."
end
local function otherJob()
    local ride = W.ride
    if ride and not W.RIDE_ENDED[ride.state] then return true end
    if W.Drive and W.Drive.IsOpen and W.Drive.IsOpen() then return true end
    if W.Eats then
        local order = W.Eats.MyOrder and W.Eats.MyOrder()
        if order and (order.state == "waiting" or order.state == "accepted") then return true end
        if W.Eats.Offers and #W.Eats.Offers() > 0 then return true end
    end
    return false
end
-- Readiness is also used by the UI, so the listing and its explanation cannot disagree.
function P.Readiness()
    local out = { cities = {}, mask = 0, knownMask = 0, runes = nil, reagentEconomy = nil, reagentReady = false, scrolls = nil, scrollReady = false }
    if not P.IsMage() then return out end
    out.runes, out.reagentEconomy, out.reagentReady = portalReagent()
    out.scrolls = countItem(LIMINAL_SCROLL)
    out.scrollReady = W.Eats.HasScrollReady() == true
    local spellbookReadable = false
    for i, city in ipairs(P.Cities()) do
        local known = knownPortal(city.spell)
        if known ~= nil then spellbookReadable = true end
        local entry = { name = city.name, known = known }
        out.cities[i] = entry
        if known == true then out.knownMask = out.knownMask + 2 ^ (i - 1) end
    end
    if not spellbookReadable then out.reason = "Portal spellbook unavailable; wait for your spells to load."
    elseif out.knownMask == 0 then out.reason = "Learn at least one faction-city portal spell."
    elseif not out.reagentReady then out.reason = reagentReason(out.runes, out.reagentEconomy)
    elseif not out.scrollReady then out.reason = "You need a ready Scroll of Liminal Passage."
    elseif W.InCombat() then out.reason = "Finish combat first."
    elseif W.InGroup() then out.reason = "Leave your current group before offering portals."
    elseif otherJob() or (W.Eats.Delivering and W.Eats.Delivering()) then out.reason = "Finish other bookings and stop food deliveries first."
    elseif W.Eats.PauseReason and W.Eats.PauseReason() then out.reason = "You are marked away."
    end
    if not out.reason then out.mask = out.knownMask end
    for _, entry in ipairs(out.cities) do
        entry.ready = entry.known == true and out.reason == nil
    end
    return out
end
local function readyMask() return P.Readiness().mask end

-- The scroll is consumed or on cooldown after arrival; only the portal spell and
-- its reagent are required at the inn. Recheck both before marking the Mage ready to cast.
local function portalRequirements(city)
    local destination = P.Cities()[city]
    if not destination or knownPortal(destination.spell) ~= true then return false, "The requested portal spell is not currently confirmed as learned." end
    local runes, economy, ready = portalReagent()
    if not ready then return false, reagentReason(runes, economy) end
    return true
end
local function beacon(mask)
    nextBeaconAttempt, lastAttemptMask = clock() + 15, mask
    local price = P.Fare()
    if W.SendChannel("TP", PROTOCOL, "list", W.Faction(), mask, W.RealmClaimTag() or "", price) then
        lastBeacon, advertisedMask, advertisedPrice = clock(), mask, price
        return true
    end
    return false
end
local function refreshBeacon(force)
    local mask = advertising and not booking and readyMask() or 0
    if force or mask ~= lastAttemptMask or (clock() >= nextBeaconAttempt and (mask ~= advertisedMask or (mask > 0 and (advertisedPrice ~= P.Fare() or clock() - lastBeacon >= BEACON_INTERVAL)))) then
        -- Retry a failed queue attempt on the next scheduled tick, but do not advertise repeatedly.
        beacon(mask)
    end
end
function P.SetFare(copper)
    if not P.IsMage() or booking then return false, "Set your fare before accepting a booking." end
    local price = fare(copper)
    if not price then return false, "Enter a fare such as 2g 50s, 50s, or 0 for free." end
    local previous = P.Fare()
    W.Char().portalFare = price
    if advertising and price ~= previous then refreshBeacon(true) end
    changed("Team portal fare saved: " .. W.Money(price) .. ".")
    return true
end
function P.SetAdvertising(on)
    if on then
        if booking then return false, "Finish your current portal booking first." end
        local readiness = P.Readiness()
        if readiness.mask == 0 then return false, readiness.reason or "Only Mages can offer portals." end
    end
    advertising = on == true
    refreshBeacon(true)
    changed(advertising and "Available for team portal bookings." or "Portal availability is off.")
    return true
end
local function prune()
    for key, provider in pairs(providers) do
        if clock() - provider.at >= PROVIDER_TTL then providers[key] = nil end
    end
end
function P.Providers(city)
    if not P.Cities()[city] then return {} end
    prune()
    local result = {}
    for _, provider in pairs(providers) do
        if hasCity(provider.mask, city) then result[#result + 1] = provider end
    end
    table.sort(result, function(a, b)
        if a.price ~= b.price then return a.price < b.price end
        return a.name < b.name
    end)
    return result
end
function P.Discover()
    if clock() - lastAsk < BEACON_INTERVAL then return true end
    if not W.SendChannel("TP", PROTOCOL, "ask", W.Faction(), 0, W.RealmClaimTag() or "") then
        return false, "Wyft network is unavailable. Try again shortly."
    end
    lastAsk = clock()
    return true
end
local function groupSize()
    return W.Num(GetNumGroupMembers and GetNumGroupMembers()) or 0
end
local function canBook()
    if W.InCombat() then return false, "Finish combat first." end
    if otherJob() then return false, "Finish your current ride or delivery first." end
    if not P.Available() or not W.Eats.IsResting() then return false, "Your team must be at an inn or resting area." end
    if not W.InGroup() or groupSize() < 2 then return false, "Form your team first." end
    if groupSize() >= ((IsInRaid and W.Plain(IsInRaid()) == true) and 40 or 5) then return false, "Make room for the mage in your group first." end
    if not (UnitIsGroupLeader and W.Plain(UnitIsGroupLeader("player")) == true) and not (UnitIsGroupAssistant and W.Plain(UnitIsGroupAssistant("player")) == true) then
        return false, "Ask your group leader or raid assistant to book the mage."
    end
    return true
end
function P.Request(key, city)
    if booking then return false, "You already have a portal booking." end
    if not P.Cities()[city] then return false, "Choose a valid faction city." end
    local ok, reason = canBook()
    if not ok then return false, reason end
    if clock() - lastRequest < 15 then return false, "Wait a few seconds before requesting again." end
    prune()
    local mage = providers[key]
    if not mage or not hasCity(mage.mask, city) then return false, "That mage is no longer listed for this city." end
    local id = W.NewRideId()
    if not peerMessage(mage.addr, "request", id, city, mage.price) then return false, "Could not send the booking request. Try again." end
    lastRequest = clock()
    booking = { id = id, role = "team", peer = key, name = mage.name, addr = mage.addr, city = city, price = mage.price, paid = 0, phase = "waiting", expires = clock() + REQUEST_TTL }
    refreshBeacon(false)
    changed("Waiting for " .. mage.name .. " to accept.")
    return true
end
local function finish(message)
    booking = nil
    refreshBeacon(false)
    changed(message)
    W.Print(message)
end
function P.Accept()
    local b = booking
    if not b or b.role ~= "mage" or b.phase ~= "offered" then return false, "No pending request." end
    if clock() >= b.expires then return false, "This request has expired." end
    local readiness = P.Readiness()
    if not hasCity(readiness.mask, b.city) then return false, readiness.reason or "You no longer know the requested portal spell." end
    if not peerMessage(b.addr, "accept", b.id, b.city, b.price) then return false, "Could not send acceptance. Try again." end
    b.phase, b.expires = "accepted", clock() + BOOKING_TTL
    changed("Accepted. Wait for the team's invitation. Use your Liminal Passage scroll to reach the member at the inn.")
    return true
end
function P.Cancel()
    local b = booking
    if not b then return false, "No active booking." end
    local sent = peerMessage(b.addr, "cancel", b.id, b.city)
    finish(sent and "Portal booking cancelled." or "Portal booking cancelled locally. The other player may need to wait for their booking to expire.")
    return true
end
function P.AtInn()
    local b = booking
    if not b or b.role ~= "mage" or b.phase ~= "accepted" or clock() >= b.expires then return false, "No accepted mage booking." end
    if not W.Eats or not W.InGroupWith(b.peer) or not W.Eats.IsResting() then return false, "Join the team and reach their inn first." end
    if W.InCombat() then return false, "Finish combat first." end
    local ready, reason = portalRequirements(b.city)
    if not ready then return false, reason end
    if not peerMessage(b.addr, "arrived", b.id, b.city) then return false, "Could not send arrival. Try again." end
    b.phase = "arrived"
    changed("At the inn. Cast Portal: " .. P.Cities()[b.city].name .. " from your spellbook.")
    return true
end
local function notifyPayment(b)
    if not b or b.role ~= "mage" then return end
    local action = b.settled and "settled" or "payment"
    b.paymentPending = not peerMessage(b.addr, action, b.id, b.city, b.paid)
    if b.settled then noteCompleted(b) end
    if b.settled and not b.paymentPending then
        local tip = math.max(0, b.paid - b.price)
        if b.paid < b.price then finish("Team portal settled manually. Recorded payment: " .. W.Money(b.paid) .. ".")
        else finish("Team portal completed. Received " .. W.Money(b.paid) .. (tip > 0 and (" (tip " .. W.Money(tip) .. ")") or "") .. ".") end
    else
        changed(b.settled and "Payment settled. Waiting to notify the team." or ("Received " .. W.Money(b.paid) .. "; " .. W.Money(P.Due(b)) .. " remaining."))
    end
end
local function atDestination(b)
    local city = P.Cities()[b.city]
    if not city then return false end
    local map = W.MyPosition and W.MyPosition()
    -- A map may be unavailable during loading. The player's arrival confirmation then supplies the check.
    if not map or map == city.map then return true end
    local name = W.DestHere and W.DestHere()
    return name == city.name
end
function P.ConfirmTeam()
    local b = booking
    if not b or b.role ~= "team" or b.phase ~= "portal" or clock() >= b.expires then return false, "Wait for the booked portal to open." end
    if not atDestination(b) then return false, "Reach " .. P.Cities()[b.city].name .. " before confirming arrival." end
    if not peerMessage(b.addr, "travelled", b.id, b.city) then return false, "Could not send arrival. Try again." end
    if b.price == 0 then finish("Free team portal completed.")
    else
        b.phase, b.expires = "paying", clock() + PAYMENT_TTL
        changed("Your team has travelled. Pay " .. W.Money(b.price) .. " to " .. b.name .. " by trade at the destination.")
    end
    return true
end

-- Drive.Trade calls this at trade open and records only the booked player's completed trade.
function P.TradeContext(key)
    local b = booking
    if not b or b.phase ~= "paying" or b.settled or b.peer ~= key or clock() >= b.expires or not atDestination(b) then return nil end
    return { id = b.id, role = b.role, peer = b.peer }
end
function P.WarnOtherTrade(key)
    local b = booking
    if not key or not b or b.role ~= "team" or b.phase ~= "paying" or (b.peer == key and atDestination(b)) then return end
    local message = "For this portal fare, trade with " .. b.name .. " after reaching " .. P.Cities()[b.city].name .. "."
    W.Print(message)
    if W.UI and W.UI.Toast then W.Safe("portal trade warning", W.UI.Toast, message, "warn") end
end
function P.RecordTrade(context, amount)
    local b = booking
    if not b or not context or b.id ~= context.id or b.role ~= context.role or b.peer ~= context.peer or b.phase ~= "paying" or b.settled then return false end
    amount = tonumber(amount)
    if not amount or amount <= 0 or amount ~= math.floor(amount) then return false end
    if b.role == "mage" then
        notePayment(b, amount)
        b.paid = b.paid + amount
        local opts = W.Drive and W.Drive.opts and W.Drive.opts()
        b.settled = b.paid >= b.price or (opts and opts.acceptUnder == true)
        notifyPayment(b)
    else
        b.localPaid = (b.localPaid or 0) + amount
        if b.localPaid >= b.price then
            local tip = b.localPaid - b.price
            finish("Team portal completed. Paid " .. W.Money(b.localPaid) .. (tip > 0 and (" (tip " .. W.Money(tip) .. ")") or "") .. ".")
        else changed("Trade sent: " .. W.Money(b.localPaid) .. ". Waiting for the mage's payment confirmation.") end
    end
    return true
end
function P.MarkPaid()
    local b = booking
    if not b or b.role ~= "mage" or b.phase ~= "paying" or b.settled then return false, "No portal fare to settle." end
    b.settled = true -- a manual settlement does not invent gold or tips
    notifyPayment(b)
    return true
end
function P.OpenTrade()
    local b = booking
    if not b or b.phase ~= "paying" or b.settled or P.Due(b) == 0 then return false, "There is no unpaid portal fare." end
    if not atDestination(b) then return false, "Travel to " .. P.Cities()[b.city].name .. " before opening trade." end
    if W.InCombat() or W.tradeOpen or (W.Drive and W.Drive.trade) or W.IsBlocked("trade-open") or type(InitiateTrade) ~= "function" then
        return false, "Right-click the booked player's portrait and choose Trade."
    end
    for _, prefix in ipairs({ "party", "raid" }) do
        for i = 1, prefix == "party" and 4 or 40 do
            local unit = prefix .. i
            if W.Key(W.UnitName(unit)) == b.peer and CheckInteractDistance and W.Plain(CheckInteractDistance(unit, 2)) == true then
                if W.Try("trade-open", InitiateTrade, unit) then return true end
                return false, "Right-click the booked player's portrait and choose Trade."
            end
        end
    end
    return false, "Meet your booked player at the destination, then open a trade."
end
local function heardBeacon(addr, name, key, f, chan, viaComm)
    if not P.Available() or f[1] ~= PROTOCOL or not sameWorld(f[3], f[5]) or viaComm then return end
    if f[2] == "ask" then
        if advertising and not booking and clock() - lastReply >= 15 then
            local mask = readyMask()
            if mask > 0 and W.SendTo(addr, "TP", PROTOCOL, "list", W.Faction(), mask, W.RealmClaimTag() or "", P.Fare()) then lastReply = clock() end
        end
        return
    end
    local mask = tonumber(f[4])
    local price = fare(f[6])
    if f[2] ~= "list" or not mask or mask < 0 or mask > 7 or mask ~= math.floor(mask) or price == nil then return end
    if mask == 0 then providers[key] = nil
    else
        prune()
        local n = 0
        for _ in pairs(providers) do n = n + 1 end
        if n >= MAX_PROVIDERS and not providers[key] then return end
        providers[key] = { key = key, name = name, addr = addr, mask = mask, price = price, at = clock() }
    end
    changed()
end
local function heardBooking(addr, name, key, f)
    if not P.Available() then return end
    local action, id, city = f[2], f[3], tonumber(f[4])
    local amount = copper(f[7], 99999999999)
    if f[1] ~= PROTOCOL or type(id) ~= "string" or not id:match("^%a%a%a%a%a%a$") or not P.Cities()[city or 0] or not sameWorld(f[5], f[6]) then return end
    if action == "request" then
        if booking and booking.id == id and booking.peer == key then return end
        if not advertising or booking then return end
        if not hasCity(readyMask(), city) then return end
        if amount == nil or amount ~= P.Fare() then
            peerMessage(addr, "pricechanged", id, city)
            return
        end
        booking = { id = id, role = "mage", peer = key, name = name, addr = addr, city = city, price = amount, paid = 0, phase = "offered", expires = clock() + REQUEST_TTL }
        refreshBeacon(false)
        changed(name .. " requested a team portal to " .. P.Cities()[city].name .. ".")
        W.Print(status .. " Open /wyft portal to respond.")
        W.Fire("TEAM_PORTAL_NOTICE", booking, "request")
        return
    end
    local b = booking
    if not b or b.id ~= id or b.peer ~= key or b.city ~= city or clock() >= b.expires then return end
    if action == "cancel" then finish(name .. " cancelled the portal booking.")
    elseif action == "pricechanged" and b.role == "team" and b.phase == "waiting" then
        providers[b.peer] = nil
        finish("The mage changed their fare. Choose a new listing.")
    elseif action == "accept" and b.role == "team" and b.phase == "waiting" and amount == b.price then
        b.phase, b.expires = "accepted", clock() + BOOKING_TTL
        changed(name .. " accepted. Invite the mage to your team and stay at the inn for Liminal Passage.")
        W.Print(status)
        W.Fire("TEAM_PORTAL_NOTICE", b, "accepted")
    elseif action == "arrived" and b.role == "team" and b.phase == "accepted" then
        b.phase = "arrived"
        changed("Your mage is at the inn. Wait for Portal: " .. P.Cities()[city].name .. ".")
    elseif action == "portal" and b.role == "team" and (b.phase == "accepted" or b.phase == "arrived") then
        b.phase, b.expires = "portal", clock() + PORTAL_TTL
        changed("Portal to " .. P.Cities()[city].name .. " is open. Have the entire team use it, then confirm.")
        W.Print(status)
        W.Fire("TEAM_PORTAL_NOTICE", b, "portal")
    elseif action == "travelled" and b.role == "mage" and b.phase == "portal" then
        if b.price == 0 then noteCompleted(b); finish("Free team portal completed.")
        else
            b.phase, b.expires = "paying", clock() + PAYMENT_TTL
            changed("The team has arrived. Take the portal and collect " .. W.Money(b.price) .. " from " .. b.name .. " at the destination.")
        end
    elseif (action == "payment" or action == "settled") and b.role == "team" and b.phase == "paying" and amount ~= nil and amount >= b.paid then
        b.paid = amount
        if action == "settled" then
            local tip = math.max(0, amount - b.price)
            if amount < b.price then finish("Mage settled the portal fare. Recorded payment: " .. W.Money(amount) .. ".")
            else finish("Team portal completed. Mage confirmed " .. W.Money(amount) .. (tip > 0 and (" (tip " .. W.Money(tip) .. ")") or "") .. ".") end
        else changed("Mage confirmed " .. W.Money(amount) .. "; " .. W.Money(P.Due(b)) .. " remaining.") end
    end
end
function P.SpellSucceeded(unit, _, spell)
    local b = booking
    if unit ~= "player" or not b or b.role ~= "mage" or b.phase ~= "arrived" or clock() >= b.expires or not W.InGroupWith(b.peer) then return end
    if W.Num(spell) ~= P.Cities()[b.city].spell then return end
    b.phase, b.expires = "portal", clock() + PORTAL_TTL
    b.portalSent = peerMessage(b.addr, "portal", b.id, b.city)
    changed("Portal is open. Wait for the team to confirm everyone has travelled.")
end
function P.Tick()
    if booking and clock() >= booking.expires then
        local b = booking
        if b.settled then finish("Payment settled locally. The confirmation message could not be sent.")
        else
            peerMessage(b.addr, "cancel", b.id, b.city)
            finish("Portal booking timed out.")
        end
    elseif booking and booking.role == "mage" and booking.phase == "portal" and not booking.portalSent then
        booking.portalSent = peerMessage(booking.addr, "portal", booking.id, booking.city)
    end
    if booking and booking.role == "mage" and booking.paymentPending then notifyPayment(booking) end
    -- Same opt-out and spacing as normal driver trade requests. Fall back to a manual trade if blocked.
    local b = booking
    if b and b.role == "mage" and b.phase == "paying" and P.Due(b) > 0 and not b.settled and not W.tradeOpen then
        local opts = W.Drive and W.Drive.opts and W.Drive.opts()
        if opts and opts.autoTrade ~= false and (b.tradeTries or 0) < 2 and clock() - (b.tradeAt or -100) >= 20 then
            b.tradeAt = clock()
            if P.OpenTrade() then b.tradeTries = (b.tradeTries or 0) + 1 end
        end
    end
    refreshBeacon(false)
    prune()
    changed()
end
W.NetKind("TP", { channel = true, whisperToo = true }, heardBeacon)
W.NetKind("TQ", {}, heardBooking)
W.On("UNIT_SPELLCAST_SUCCEEDED", P.SpellSucceeded)
-- React as soon as a rune is used or a new portal is trained. The periodic tick
-- also catches scroll cooldown completion and other readiness changes.
local function readinessChanged()
    if P.IsMage() then refreshBeacon(false); changed() end
end
W.On("BAG_UPDATE_DELAYED", readinessChanged)
W.On("SPELLS_CHANGED", readinessChanged)
W.On("TRAIT_CONFIG_UPDATED", readinessChanged)
W.OnLogin(function() if P.Available() then W.Every(5, P.Tick) end end)
