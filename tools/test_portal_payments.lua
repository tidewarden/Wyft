-- Exercise the actual driver trade evidence with portal and normal rider payments.
local events, timers, paid, driverPaid = {}, {}, {}, {}
local clock, partner, incoming, outgoing, purse, role = 100, "team", 0, 0, 50000, "mage"
ERR_TRADE_COMPLETE, ERR_TRADE_CANCELLED = "Trade complete.", "Trade cancelled."
GetTargetTradeMoney = function() return incoming end
GetPlayerTradeMoney = function() return outgoing end
GetMoney = function() return purse end
UnitIsPlayer = function() return true end
local W = { db={drive={}}, Drive={customers={}}, TeamPortals={} }
function W.Module() return {} end
function W.Now() return clock end
function W.Plain(v) return v end
function W.Num(v) if type(v)=="number" then return v end end
function W.Str(v) if type(v)=="string" then return v end end
function W.Key(v) if v then return v:lower() end end
function W.UnitName() return partner end
function W.On(name,fn) events[name]=fn end
function W.Listen() end
function W.After(_,fn) timers[#timers+1]=fn end
function W.Print() end
function W.Lf(fmt,...) return string.format(fmt,...) end
function W.Money(n) return tostring(n) end
function W.ShowName(n) return n end
function W.Drive.Mode() return "sell" end
function W.Drive.Changed() end
function W.Drive.opts() return {} end
function W.Drive.Do(_,name,amount) driverPaid[#driverPaid+1]={name,amount} end
function W.TeamPortals.TradeContext(key)
    if key == (role=="mage" and "team" or "mage") then return { id="abc123",role=role,peer=key } end
end
function W.TeamPortals.RecordTrade(context,amount) paid[#paid+1]={context.role,context.peer,amount} end
assert(loadfile("Drive/Trade.lua"))("Wyft",W)
local function emit(name,...) if events[name] then events[name](...) end end
local function flush()
    while #timers>0 do local f=table.remove(timers,1);f() end
end
local function start(name,mine,theirs)
    clock=clock+10;partner=name;incoming=theirs;outgoing=mine
    emit("TRADE_SHOW");emit("TRADE_MONEY_CHANGED")
end
local function complete(beforeClose)
    emit("TRADE_ACCEPT_UPDATE",1,1)
    if beforeClose then emit("UI_INFO_MESSAGE",0,ERR_TRADE_COMPLETE) end
    emit("TRADE_CLOSED")
    if not beforeClose then emit("UI_INFO_MESSAGE",0,ERR_TRADE_COMPLETE) end
    flush()
end
start("team",0,5000);complete(false)
assert(#paid==1 and paid[1][1]=="mage" and paid[1][3]==5000)
emit("TRADE_CLOSED");emit("UI_INFO_MESSAGE",0,ERR_TRADE_COMPLETE);flush();assert(#paid==1)
start("team",100,7000);complete(true);assert(#paid==2 and paid[2][3]==6900)
start("team",0,5000);emit("TRADE_ACCEPT_UPDATE",1,1);emit("TRADE_REQUEST_CANCEL");emit("TRADE_CLOSED");flush();assert(#paid==2)
start("team",0,5000);emit("TRADE_CLOSED");flush();assert(#paid==2)
start("stranger",0,5000);complete(true);assert(#paid==2)
role="team";start("mage",12000,0);complete(true);assert(#paid==3 and paid[3][1]=="team" and paid[3][3]==12000)
-- Trade line may precede close without seeing both acceptances.
start("mage",2500,0);emit("TRADE_ACCEPT_UPDATE",1,0);emit("UI_INFO_MESSAGE",0,ERR_TRADE_COMPLETE);flush();assert(#paid==3);emit("TRADE_CLOSED");flush();assert(#paid==4 and paid[4][3]==2500)
-- Standard Warlock trade still follows its established customer ledger.
W.Drive.customers.rider={name="rider"};start("rider",0,9000);complete(true);assert(#driverPaid==1 and driverPaid[1][2]==9000 and #paid==4)
print("Portal trade tests passed: correct partner, both directions, partials, change, cancelled/duplicate trades and normal ride payments")
