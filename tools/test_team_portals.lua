-- Run with LuaJIT from the addon root: luajit tools/test_team_portals.lua
local clients, outbox = {}, {}
local time = 100
local function mock(name, faction, mage)
    local c = { name = name, faction = faction, mage = mage, group = mage and 0 or 3, resting = not mage,
        ready = true, rune = 1, scroll = 1, leader = not mage, member = false, combat = false, handlers = {} }
    local W = { RIDE_ENDED = { done = true, timeout = true }, Eats = {} }
    c.W = W
    local settings = {}
    function W.Char() return settings end
    function W.Money(n) return tostring(n) .. " copper" end
    function W.Module() return {} end
    function W.Mod() return { claimType = function(tag) return nil, tag == "foreign" end } end
    function W.Faction() return faction end
    function W.Now() return time end
    function W.MyPosition() return c.map end
    c.notices = {}
    function W.Fire(event, b, kind) if event == "TEAM_PORTAL_NOTICE" then c.notices[#c.notices+1] = { phase=b.phase, kind=kind } end end
    function W.Print() end
    function W.Plain(v) return v end
    function W.Num(v) if type(v) == "number" then return v end end
    function W.InCombat() return c.combat end
    function W.InGroup() return c.group > 0 end
    function W.InGroupWith(peer) return c.member and clients[peer] ~= nil end
    function W.NewRideId() return name == "team" and "ABCdef" or "FEDcba" end
    function W.RealmClaimTag() return "A123" end
    function W.NetKind(kind, _, fn) c.handlers[kind] = fn end
    function W.On(name, fn) c.events = c.events or {}; c.events[name] = fn end
    function W.OnLogin() end
    function W.SendChannel(kind, ...) outbox[#outbox+1] = { sender = name, kind = kind, fields = {...} }; return true end
    function W.SendTo(target, kind, ...) if c.sendFailed then return false end; outbox[#outbox+1] = { sender = name, target = target, kind = kind, fields = {...} }; return true end
    function W.Eats.IsMage() return mage end
    function W.Eats.HasScrollReady() return c.ready end
    function W.Eats.IsResting() return c.resting end
    function W.Eats.MyOrder() return c.eats end
    function W.Eats.Offers() return {} end
    local env = setmetatable({
        GetNumGroupMembers = function() return c.group end,
        UnitIsGroupLeader = function() return c.leader end,
        UnitIsGroupAssistant = function() return false end,
        IsInRaid = function() return false end,
        IsPlayerSpell = function(spell) return c.onlySpell == nil or spell == c.onlySpell end,
        GetItemCount = function(id, bank) assert(bank == false); if id == 17032 then return c.rune end; return c.scroll end,
    }, { __index = _G })
    env._G = env
    c.env = env
    local loader = assert(loadfile("Portals/Service.lua"))
    setfenv(loader, env)("Wyft", W)
    clients[name] = c
    return c, W.TeamPortals
end
local function deliver()
    while #outbox > 0 do
        local msg = table.remove(outbox, 1)
        for name, c in pairs(clients) do
            if name ~= msg.sender and (not msg.target or msg.target == name) then
                c.handlers[msg.kind](msg.sender, msg.sender, msg.sender, msg.fields, msg.target and "WHISPER" or "CHANNEL", false)
            end
        end
    end
end
for _, faction in ipairs({"A", "H"}) do
    for city = 1, 3 do
        clients, outbox = {}, {}
        time = time + 1000
        local team, T = mock("team", faction, false)
        local mage, M = mock("mage", faction, true)
        local enemy, E = mock("enemy", faction == "A" and "H" or "A", true)
        assert(#T.Cities() == 3 and #M.Cities() == 3)
        local expected = faction == "A" and {"Stormwind", "Ironforge", "Darnassus"} or {"Orgrimmar", "Undercity", "Thunder Bluff"}
        for i, name in ipairs(expected) do assert(T.Cities()[i].name == name) end
        assert(not T.SetAdvertising(true))
        mage.ready = false; assert(not M.SetAdvertising(true)); mage.ready = true
        mage.rune = 0; assert(not M.SetAdvertising(true)); mage.rune = 1
        mage.onlySpell = M.Cities()[city].spell
        local readiness=M.Readiness(); assert(readiness.cities[city].known==true and readiness.cities[city].ready and readiness.runes==1 and readiness.scrolls==1)
        assert(readiness.cities[city % 3+1].known==false and not readiness.cities[city % 3+1].ready)
        assert(M.Fare()==5000); assert(not M.SetFare(-1)); assert(M.SetFare(city == 1 and 0 or 12500));
        assert(M.SetAdvertising(true)); assert(E.SetAdvertising(true)); deliver()
        assert(#T.Providers(city) == 1 and T.Providers(city)[1].key == "mage")
        assert(T.Providers(city)[1].price == M.Fare())
        assert(#T.Providers(city % 3 + 1) == 0)
        team.resting = false; assert(not T.Request("mage", city)); team.resting = true
        team.group = 5; assert(not T.Request("mage", city)); team.group = 3
        team.leader = false; assert(not T.Request("mage", city)); team.leader = true
        team.eats = {state="waiting"}; assert(not T.Request("mage", city)); team.eats = nil
        assert(T.Request("mage", city)); deliver()
        assert(M.Booking().phase == "offered" and T.Booking().phase == "waiting")
        assert(#mage.notices==1 and mage.notices[1].kind=="request")
        mage.handlers.TQ("team", "team", "team", {"p2", "request", T.Booking().id, tostring(city), faction, "A123", M.Fare()})
        assert(#mage.notices==1)
        assert(not T.Request("mage", city))
        local id = T.Booking().id
        team.handlers.TQ("enemy", "enemy", "enemy", {"p2", "accept", id, tostring(city), faction, "A123", M.Fare()})
        assert(T.Booking().phase == "waiting")
        assert(not M.SetFare(1)); assert(M.Accept()); deliver()
        assert(T.Booking().price == M.Booking().price and T.Booking().price == M.Fare())
        assert(T.Booking().phase == "accepted")
        assert(#team.notices==1 and team.notices[1].kind=="accepted")
        assert(not M.AtInn())
        mage.group, mage.member, mage.resting = 4, true, true
        mage.ready=false; mage.scroll=0; mage.rune=0; assert(not M.AtInn()); mage.rune=1
        assert(M.AtInn()); deliver()
        assert(T.Booking().phase == "arrived" and not T.ConfirmTeam())
        M.SpellSucceeded("player", nil, M.Cities()[city % 3 + 1].spell)
        assert(M.Booking().phase == "arrived")
        M.SpellSucceeded("party1", nil, M.Cities()[city].spell)
        assert(M.Booking().phase == "arrived")
        M.SpellSucceeded("player", nil, M.Cities()[city].spell); deliver()
        assert(T.Booking().phase == "portal" and M.Booking().phase == "portal")
        assert(#team.notices==2 and team.notices[2].kind=="portal")
        assert(not M.TradeContext("team")); team.map=1411; assert(not T.ConfirmTeam()); team.map=T.Cities()[city].map; assert(T.ConfirmTeam()); deliver()
        if city ~= 1 then
            assert(T.Booking().phase=="paying" and M.Booking().phase=="paying")
            assert(T.Due()==12500 and M.Due()==12500)
            mage.map=1411; assert(not M.TradeContext("team")); mage.map=M.Cities()[city].map; assert(not M.TradeContext("enemy"))
            local buyerTrade, mageTrade = T.TradeContext("mage"), M.TradeContext("team")
            assert(buyerTrade and mageTrade)
            assert(T.RecordTrade(buyerTrade,5000)); assert(M.RecordTrade(mageTrade,5000)); deliver()
            assert(T.Due()==7500 and M.Due()==7500)
            assert(T.RecordTrade(buyerTrade,8500)); assert(M.RecordTrade(mageTrade,8500)); deliver()
            assert(T.Status():find("tip",1,true) and M.Status():find("tip",1,true))
        end
        assert(not T.Booking() and not M.Booking())
        assert(M.Stats().teams==1 and M.Stats().earnings==(city==1 and 0 or 13500) and M.Stats().tips==(city==1 and 0 or 1000))
        assert(#T.Providers(city) == 0)
    end
end
clients, outbox = {}, {}
local team, T = mock("team", "A", false)
local mage, M = mock("mage", "A", true)
assert(M.SetAdvertising(true)); deliver()
assert(T.Request("mage", 1)); deliver()
assert(M.Cancel()); deliver()
assert(not T.Booking() and not M.Booking())
time = time + 20
assert(T.Request("mage", 1)); deliver()
time = time + 46
T.Tick(); M.Tick(); deliver()
assert(not T.Booking() and not M.Booking())
-- A price changed after the buyer saw the listing: reject the stale quote instead of charging more.
clients,outbox={},{}
team,T=mock("team","A",false); mage,M=mock("mage","A",true)
assert(M.SetAdvertising(true)); deliver(); assert(M.SetFare(7000))
-- Deliver the buyer's request before the new listing reaches them.
local listing=table.remove(outbox,1); assert(T.Request("mage",1)); deliver(); assert(not M.Booking() and not T.Booking()); outbox[#outbox+1]=listing; deliver()
-- Live bag/spell changes immediately update listings; unknown/false never advertises.
clients,outbox={},{}
team,T=mock("team","A",false); mage,M=mock("mage","A",true)
mage.onlySpell=10059; assert(M.SetAdvertising(true)); deliver(); assert(#T.Providers(1)==1 and #T.Providers(2)==0)
mage.rune=0; mage.events.BAG_UPDATE_DELAYED(); deliver(); assert(#T.Providers(1)==0 and M.Readiness().runes==0)
mage.rune=nil; mage.events.BAG_UPDATE_DELAYED(); deliver(); assert(#T.Providers(1)==0 and M.Readiness().runes==nil)
mage.rune=2; mage.events.BAG_UPDATE_DELAYED(); deliver(); assert(#T.Providers(1)==1)
mage.onlySpell=11416; mage.events.SPELLS_CHANGED(); deliver(); assert(#T.Providers(1)==0 and #T.Providers(2)==1)
mage.env.IsPlayerSpell=function() return false end; mage.env.IsSpellKnown=function(id) return id==11419 end
mage.events.SPELLS_CHANGED(); deliver(); assert(#T.Providers(2)==0 and #T.Providers(3)==1)
mage.env.IsSpellKnown=nil; mage.env.IsPlayerSpell=function() return nil end
mage.events.SPELLS_CHANGED(); deliver(); assert(#T.Providers(3)==0 and M.Readiness().cities[3].known==nil)
-- Reagent Economy is on the Legacy tree, not the class spellbook. Only an active rank waives the rune.
clients,outbox={},{}
team,T=mock("team","A",false); mage,M=mock("mage","A",true)
mage.rune=0; mage.onlySpell=10059
local activeRank, stagedRank, configReady = 0, 1, true
mage.env.C_Traits={
    GetConfigIDByTreeID=function(tree) assert(tree==1189); if configReady then return 123 end end,
    GetNodeInfo=function(config,node) assert(config==123 and node==110309); return {ID=node,activeRank=activeRank,ranksPurchased=stagedRank} end,
}
assert(M.Readiness().reagentEconomy==false and not M.Readiness().reagentReady)
assert(not M.SetAdvertising(true)) -- a staged purchase is not active
activeRank=1
assert(M.Readiness().reagentEconomy and M.Readiness().reagentReady and M.Readiness().runes==0)
assert(M.SetAdvertising(true));deliver();assert(#T.Providers(1)==1 and #T.Providers(2)==0)
activeRank=0;mage.events.TRAIT_CONFIG_UPDATED();deliver();assert(#T.Providers(1)==0)
activeRank=1;mage.events.TRAIT_CONFIG_UPDATED();deliver();assert(#T.Providers(1)==1)
mage.ready=false;M.Tick();deliver();assert(#T.Providers(1)==0) -- perk does not replace the travel scroll
mage.ready=true;M.Tick();deliver();assert(#T.Providers(1)==1)
configReady=false;M.Tick();deliver();assert(#T.Providers(1)==0 and M.Readiness().reagentEconomy==nil)
mage.rune=1;mage.events.BAG_UPDATE_DELAYED();deliver();assert(#T.Providers(1)==1) -- ordinary rune works without loaded traits
configReady=true;mage.rune=0;mage.events.TRAIT_CONFIG_UPDATED();deliver();assert(#T.Providers(1)==1)
assert(T.Request("mage",1));deliver();assert(M.Accept());deliver()
mage.group,mage.member,mage.resting,mage.ready=4,true,true,false
activeRank=0;assert(not M.AtInn()) -- perk removed while travelling, no rune remaining
activeRank=1;assert(M.AtInn());deliver();assert(T.Booking().phase=="arrived")
print("Team portal booking tests passed for all six faction cities, Reagent Economy, free fares, locked prices, partial payments, tips, cancellation and timeouts")
