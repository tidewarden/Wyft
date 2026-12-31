-- Loads every file in the toc against a stub WoW API, then checks that drivers rank by price alone.
-- usage: lua5.1 tools/test.lua [addonDir] [tocName]
local dir, toc = arg[1] or ".", arg[2] or "Wyft.toc"
local stub
stub = setmetatable({}, {
	__index = function() return stub end, __call = function() return stub end, __newindex = function() end,
	__concat = function() return "" end, __add = function() return 0 end, __sub = function() return 0 end,
	__mul = function() return 0 end, __div = function() return 0 end, __unm = function() return 0 end,
	__lt = function() return false end, __le = function() return false end, __len = function() return 0 end,
})
local api = { CreateFrame = true, hooksecurefunc = true, C_Timer = true, C_AddOns = true, C_ChatInfo = true, Enum = true }
setmetatable(_G, { __index = function(_, k)
	if api[k] or k:match("^C_") or k == "UIParent" or k == "GameTooltip" then return stub end
end })
unpack = unpack or table.unpack
bit = { band = function() return 0 end, bor = function() return 0 end, bxor = function() return 0 end, lshift = function() return 0 end, rshift = function() return 0 end }
strsplit = function(sep, s) return s end
strtrim = function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
GetTime = function() return 1000 end
time, date = os.time, os.date
GetLocale = function() return "enUS" end
tinsert, wipe = table.insert, function(t) for k in pairs(t) do t[k] = nil end return t end
UISpecialFrames, SlashCmdList, StaticPopupDialogs = {}, {}, {}
format, floor, max, min, abs = string.format, math.floor, math.max, math.min, math.abs
strlower, strupper, strfind, strsub, strlen, strmatch, gsub = string.lower, string.upper, string.find, string.sub, string.len, string.match, string.gsub

local W, failed = {}, 0
for line in io.lines(dir .. "/" .. toc) do
	local file = line:gsub("\r", ""):match("^([^#].-%.lua)$")
	if file then
		local chunk, err = loadfile(dir .. "/" .. file:gsub("\\", "/"))
		local ok = chunk ~= nil
		if chunk then ok, err = pcall(chunk, "Wyft", W) end
		if not ok then failed = failed + 1 print("LOAD FAIL " .. file .. ": " .. tostring(err)) end
	end
end
print("load failures: " .. failed)
local problems = W.CheckModules()
print("module problems: " .. #problems)
for _, p in ipairs(problems) do print("  " .. p) end

W.db = { bookMaxGold = 10, favs = {}, hidden = {}, chars = {} }
-- hostile setup: pretend the dearest driver holds a VIG key and we are on the founders' ruleset
W.IsVig = function(k) return W.Key(k) == W.Key("Anita Lift") end
W.OnFounderRuleset = function() return true end
W.myKey = "test rider-1"
local function driver(name, price) return { key = W.Key(name), name = name, price = price, state = "open", queue = 0, ahead = 0, seats = 4, team = 3, dest = "Ratchet" } end
local names = { "Anita Lift", "Cheap Charlie", "Mid Molly", "Farra Way" }
local prices = { 90000, 5000, 40000, 80000 }
W.drivers = {}
for i, n in ipairs(names) do local d = driver(n, prices[i]) d.creator = W.IsCreator(d.key) W.drivers[d.key] = d end
for _, order in ipairs({ "price", "ready", "best", "offer" }) do
	local ok, list = pcall(W.DriverList.Sorted, order)
	if not ok then
		failed = failed + 1 print(order .. " FAIL " .. tostring(list))
	else
		local got = {}
		for i, d in ipairs(list) do got[i] = d.name end
		got = table.concat(got, ", ")
		local good = got == "Cheap Charlie, Mid Molly, Farra Way, Anita Lift"
		if not good then failed = failed + 1 end
		print((good and "ok   " or "FAIL ") .. order .. ": " .. got)
	end
end
-- fares close together: the cheapest is still picked, for every rider
W.drivers = {}
for i, p in ipairs({ 20000, 30000, 25000, 21000 }) do local d = driver("Close Lock" .. i, p) W.drivers[d.key] = d end
local dearer = 0
for r = 1, 40 do
	W.myKey = "test rider-" .. r
	if W.DriverList.Sorted("offer")[1].price ~= 20000 then dearer = dearer + 1 end
end
if dearer > 0 then failed = failed + 1 end
print((dearer == 0 and "ok   " or "FAIL ") .. "close fares: " .. dearer .. " of 40 riders offered a dearer driver")
-- cheapest free first: nothing but being free beats price (screen list, every order, one-tap booking)
do
	W.drivers = {}
	local function put(name, price, extra)
		local d = driver(name, price) d.lastHeard = time and time() or os.time() d.raw = nil
		for k, v in pairs(extra or {}) do d[k] = v end
		W.drivers[d.key] = d
		return d
	end
	put("Told Cheap", 10000, { told = true })
	put("Lowered Lock", 11000, { orderPrice = 90000 })
	put("Refused Lock", 12000)
	put("Plain Lock", 13000)
	put("Fav Lock", 14000)
	put("Hour Lock", 15000, { wuberHour = true })
	put("Queued Lock", 100, { ahead = 1 })
	put("Busy Lock", 100, { state = "busy" })
	local letDown, isFav = W.LetDown, W.IsFav
	W.LetDown = function(k) return k == W.Key("Refused Lock") end
	W.IsFav = function(k) return k == W.Key("Fav Lock") end
	local want = "Told Cheap, Lowered Lock, Plain Lock, Fav Lock, Hour Lock, Refused Lock"
	local function check(label, list)
		local got = {}
		for i = 1, 6 do got[i] = list[i] and list[i].name or "-" end
		got = table.concat(got, ", ")
		if got ~= want then failed = failed + 1 end
		print((got == want and "ok   " or "FAIL ") .. "cheapest " .. label .. ": " .. got)
	end
	for _, order in ipairs({ "price", "ready", "best", "offer" }) do check(order, W.DriverList.Sorted(order)) end
	check("beacons", W.DriversSorted())
	if W.UI and W.UI.Drivers then check("screen", W.UI.Drivers()) else failed = failed + 1 print("FAIL screen list not loaded") end
	-- booking asks a favourite first, and never asks a driver only named by others, so the next cheapest comes first
	want = "Fav Lock, Lowered Lock, Plain Lock, Hour Lock, Refused Lock, Queued Lock"
	check("booking", W.DriverList.OpenFor("Ratchet"))
	W.LetDown, W.IsFav = letDown, isFav
end
-- a fare of 0: allowed, said as FREE, first in the list, and nothing is ever owed for it
do
	local function ok(label, good) if not good then failed = failed + 1 end print((good and "ok   " or "FAIL ") .. label) end
	ok("free: no price floor", W.MIN_PRICE == 0)
	ok("free: said as FREE", W.Money(0) == "FREE")
	ok("free: '0' is typed as a price", W.ParseMoney("0") == 0)
	W.drivers = {}
	for i, p in ipairs({ 5000, 0 }) do local d = driver("Free Lock" .. i, p) d.raw = nil W.drivers[d.key] = d end
	ok("free: listed first", W.DriversSorted()[1].price == 0)
	local DR = W.Drive
	if DR and DR.SetState and DR.customers then
		local c = { key = "free rider-1", name = "Free Rider", price = 0, state = "summoning" }
		DR.customers[c.key] = c
		local fine, err = pcall(DR.SetState, c, "arrived")
		ok("free: driver waits for no money " .. tostring(err or ""), fine and c.gifted == true)
		DR.customers[c.key] = nil
	else
		ok("free: driver code loaded", false)
	end
end
-- channels: Wyft speaks on its own, and only listens on Wuber's
do
	local function ok(label, good) if not good then failed = failed + 1 end print((good and "ok   " or "FAIL ") .. label) end
	local C = W.Mod("Net.Channels")
	ok("chan: own walk", C.Name(1, "H") == "WyftRideH")
	ok("chan: own start name", W.CHANNEL == "WyftNet")
	ok("chan: Wuber's name is not one Wyft speaks on", not C.isName("WuberRideH") and not C.isName("WuberNet"))
	local joins, leaves, on, id = {}, {}, true, {}
	W.Faction = function() return "Horde" end
	W.OnNetwork = function() return on end
	W.InBattleground = function() return false end
	GetChannelName = function(n) return id[n] or 0 end
	JoinTemporaryChannel = function(n) joins[#joins + 1] = n id[n] = 4 end
	LeaveChannelByName = function(n) leaves[#leaves + 1] = n id[n] = nil end
	C_AddOns = { IsAddOnLoaded = function() return false end }
	ok("chan: listens to Wuber's", W.ListenWuber and W.WuberChannel() == "WuberRideH")
	if W.ListenWuber then
		W.ListenWuber() W.ListenWuber() W.ListenWuber() W.ListenWuber()
		ok("chan: its first two names, each joined once", table.concat(joins, ",") == "WuberRideH,WuberLiftH")
		on = false W.ListenWuber()
		ok("chan: left when off the network", table.concat(leaves, ",") == "WuberRideH,WuberLiftH")
	end
end
-- a Wuber driver's word never moves a Wyft rider to another of Wyft's channels
do
	local S = W.Mod("Net.ChannelSlots")
	local mine = driver("Wyft Lock", 100) mine.chanOn = { wyftrideh = {} }
	local theirs = driver("Wuber Lock", 100) theirs.chanOn = { wuberrideh = {} }
	W.drivers = { [mine.key] = mine, [theirs.key] = theirs }
	S.noteNamed(mine.key, 1) S.noteNamed(theirs.key, 2)
	local counts, total = S.named()
	local good = total == 1 and counts[1] == 1 and not counts[2]
	if not good then failed = failed + 1 end
	print((good and "ok   " or "FAIL ") .. "chan: only Wyft drivers name a channel (" .. tostring(total) .. ")")
end
-- both channels: what goes on Wyft's channel is said once on Wuber's too, inside the same limit
do
	local function ok(label, good) if not good then failed = failed + 1 end print((good and "ok   " or "FAIL ") .. label) end
	local C, S, T, Sc, B = W.Mod("Net.Channels"), W.Mod("Net.ChannelSlots"), W.Mod("Net.Transport"), W.Mod("Net.ChannelScale"), W.Mod("Net.Base")
	local clock, sent, answer = 5000, {}, {}
	GetTime = function() return clock end
	GetChannelList = function() return 3, "WyftRideH", false, 4, "WuberRideH", false end
	GetChannelName = function(n) return ({ WyftRideH = 3, WuberRideH = 4 })[n] or 0 end
	C_ChatInfo = { SendAddonMessage = function(_, text, chan, target)
		sent[#sent + 1] = { kind = text:match("^(%a+)"), text = text, on = target, chan = chan }
		return answer[target] or 0
	end }
	W.CHANNEL, W.net.cantSend = "WyftRideH", false
	W.OnNetwork, W.ChannelIndex = function() return true end, function() return 3 end
	local maySend = S.maySend
	S.maySend = function() return true end
	local function say(...) sent = {} clock = clock + 61 local r = W.SendChannel(...) for _ = 1, 5 do clock = clock + 2 W.FlushQueue() end return r end
	local function on(id) local n = 0 for _, m in ipairs(sent) do if m.on == id then n = n + 1 end end return n end
	local f = {} for i = 1, 27 do f[i] = "" end f[1], f[7], f[27] = "Ratchet", "open", "2"
	say("D", unpack(f, 1, 27))
	ok("both: driver heard on both (" .. on(3) .. "+" .. on(4) .. ")", on(3) == 1 and on(4) == 1)
	local copy for _, m in ipairs(sent) do if m.on == 4 then copy = m end end
	local _, _, g = W.Decode(copy and copy.text or "")
	ok("both: Wuber's copy names Wuber's first channel", g and g[27] == "1")
	say("Q", "", "", "", "", "", "", "2.9.31", "ab12")
	ok("both: rider asks on both", on(3) == 1 and on(4) == 1)
	say("X")
	ok("both: closing is told on both", on(3) == 1 and on(4) == 1)
	clock = clock + 61 sent = {}
	for i = 1, 12 do f[5] = tostring(i) W.SendChannel("D", unpack(f, 1, 27)) clock = clock + 2 W.FlushQueue() clock = clock + 2 W.FlushQueue() end
	ok("both: at most 6 a minute together (" .. #sent .. ")", #sent <= 6 and on(4) > 0)
	answer[4] = 8 say("D", unpack(f, 1, 27))
	ok("both: Wuber's channel full does not stop ours", on(4) == 1 and C.room())
	clock = clock + 30 sent = {}
	W.SendChannel("D", unpack(f, 1, 27)) clock = clock + 2 W.FlushQueue()
	ok("both: ... and gets no copy for a minute (" .. on(3) .. "+" .. on(4) .. ")", on(3) == 1 and on(4) == 0)
	answer = {} clock = clock + 2000
	-- a refusal on Wuber's channel says nothing about ours
	local refused = W.net.chanRefused or 0
	B.channelSent(false, "WuberRideH", true)
	ok("both: refused there is no fault of ours", (W.net.chanRefused or 0) == refused)
	S.maySend = maySend
	-- drivers heard on Wuber's channel say they are still there every 5 min: their row must live that long
	local d = driver("Far Lock", 100) d.heard = clock
	W.Mod("Net.Beacons").scaleHeard(d, {}, "CHANNEL")
	S.heard("D", "far lock", { [7] = "open" }, "WuberRideH", 4)
	d.chanAt, d.chanOn = nil, nil
	W.Mod("Net.Beacons").scaleHeard(d, { [27] = "1" }, "CHANNEL")
	ok("both: a Wuber driver stays listed 10 min", Sc.lives(d, clock + 600) == true and not Sc.lives(d, clock + 700))
	-- a Wyft driver heard on both is still a Wyft driver
	local two = driver("Two Lock", 100) two.chanOn = { wyftrideh = {}, wuberrideh = {} }
	W.drivers = { [two.key] = two } S.noteNamed(two.key, 1)
	ok("both: heard on both is still Wyft's", select(2, S.named()) == 1)
end
-- a price under 1g tells the driver once that Wuber users may not book it
do
	local function ok(label, good) if not good then failed = failed + 1 end print((good and "ok   " or "FAIL ") .. label) end
	local DR, shown, text = W.Drive, 0, nil
	local keep = { DR.char, DR.SendConfig, DR.Changed, rawget(_G, "StaticPopup_Show") }
	local ch = { price = 20000 }
	DR.char, DR.SendConfig, DR.Changed = function() return ch end, function() end, function() end
	StaticPopup_Show = function(name) shown = shown + 1 text = StaticPopupDialogs[name].text return {} end
	local function set(copper) shown = 0 DR.SetPrice(copper) return shown end
	ok("low price: 1g says nothing", set(10000) == 0)
	ok("low price: 99s warns", set(9900) == 1 and text:find("Wuber", 1, true) ~= nil and text:find("1g", 1, true) ~= nil)
	ok("low price: the price is kept as typed", ch.price == 9900)
	ok("low price: saving the same price again says nothing", set(9900) == 0)
	ok("low price: free warns", set(0) == 1 and ch.price == 0)
	DR.char, DR.SendConfig, DR.Changed, StaticPopup_Show = keep[1], keep[2], keep[3], keep[4]
end
-- Wuber's channel is followed: a name that refuses the player, never answers or swallows messages is passed over for the next
do
	local function ok(label, good) if not good then failed = failed + 1 end print((good and "ok   " or "FAIL ") .. label) end
	local S, B, Sc = W.Mod("Net.ChannelSlots"), W.Mod("Net.Base"), W.Mod("Net.Beacons")
	local keep = { GetTime, GetChannelName, JoinTemporaryChannel, LeaveChannelByName, S.tester, W.OnNetwork, B.fb.qAt, GetChannelList }
	local clock, id, shut, on, driving = 90000, {}, {}, true, true
	GetTime = function() return clock end
	GetChannelList = function() end
	GetChannelName = function(n) return id[n] or 0 end
	JoinTemporaryChannel = function(n) if not shut[n] then id[n] = 4 end end
	LeaveChannelByName = function(n) id[n] = nil end
	W.OnNetwork = function() return on end
	S.tester = function() return driving end
	local function tick(s) clock = clock + (s or 10) W.ListenWuber() end
	local function where() local n = W.WuberChannel() return id[n] and n or "" end -- (the one it speaks on; the second one: tools/test_stops.lua)
	local function fresh() on = false W.ListenWuber() clock, id, shut, on = clock + 100000, {}, {}, true W.ListenWuber() end
	fresh()
	ok("follow: starts on the first name (" .. where() .. ")", where() == "WuberRideH")
	id.WuberRideH = 4 W.WuberRefused("4. WuberRideH") tick(0)
	ok("follow: refused, on to the next (" .. where() .. ")", where() == "WuberLiftH" and W.WuberChannel() == "WuberLiftH")
	ok("follow: a late refusal of the old name moves nothing", not W.WuberRefused("WuberRideH") and W.WuberChannel() == "WuberLiftH")
	ok("follow: messages on either name are Wuber's", W.IsWuberChannel("WuberRideH") and W.IsWuberChannel("4. WuberLiftH") and not W.IsWuberChannel("WyftLiftH") and not W.IsWuberChannel("WuberLiftA") and not W.IsWuberChannel("WuberFooH"))
	tick(400)
	ok("follow: back to the first name after a while (" .. where() .. ")", where() == "WuberRideH")
	fresh() on = false W.ListenWuber() id, shut = {}, { WuberRideH = true, WuberLiftH = true } clock = clock + 100000 on = true
	tick(0) tick(2) ok("follow: a join gets time to be answered", W.WuberChannel() == "WuberRideH")
	tick(10) tick(10) tick(10)
	ok("follow: no answer, past both (" .. where() .. ")", where() == "WuberRoadH")
	fresh()
	W.WuberSent("WuberRideH", true) clock = clock + 5 W.WuberHeard("WuberRideH") W.WuberSent("WuberRideH", true) tick(20)
	ok("follow: one unheard message is no reason to leave", where() == "WuberRideH")
	W.WuberSent("WuberRideH", true) tick(20)
	ok("follow: two that nobody hears are (" .. where() .. ")", where() == "WuberLiftH")
	fresh() B.channelSent(false, "WuberRideH", true) ok("follow: a send before the join is answered counts for nothing", W.WuberChannel() == "WuberRideH")
	clock = clock + 30 B.channelSent(false, "WuberRideH", true) tick(0)
	ok("follow: 'not in that channel' moves on (" .. where() .. ")", where() == "WuberLiftH")
	-- a rider goes where Wuber's drivers say they speak; a driver keeps to the first name that works, as Wuber's do
	local function says(name, place, ver)
		local d = driver(name, 100) d.heard = clock B.fb.qAt = B.fb.qAt or {} B.fb.qAt[d.key] = clock
		local f = {} for i = 1, 27 do f[i] = "" end f[11], f[27] = ver, tostring(place)
		Sc.scaleHeard(d, f, "WHISPER")
	end
	driving = false fresh()
	says("Named One", 4, "3.0.3") tick()
	ok("follow: one driver's word moves nobody", where() == "WuberRideH")
	says("Named Wyft", 4, W.VERSION) tick()
	ok("follow: a Wyft driver's place is on Wyft's own list", where() == "WuberRideH")
	says("Named Two", 4, "3.0.2") tick()
	ok("follow: a rider goes where two say (" .. where() .. ")", where() == "WuberTripH")
	driving = true tick()
	ok("follow: an open driver is on the first name (" .. where() .. ")", where() == "WuberRideH")
	-- every name shut: never more than one join a look, and never another channel left behind
	fresh() on = false W.ListenWuber() id = {} for _, w in ipairs(W.Mod("Net.Channels").CHK.WORDS) do shut["Wuber" .. w .. "H"] = true end
	on = true local joins = 0 JoinTemporaryChannel = function() joins = joins + 1 end
	for _ = 1, 30 do tick() end
	ok("follow: all shut, at most a join a look (" .. joins .. ")", joins <= 30 and joins >= 12 and where() == "")
	on = false W.ListenWuber()
	GetTime, GetChannelName, JoinTemporaryChannel, LeaveChannelByName, S.tester, W.OnNetwork, B.fb.qAt, GetChannelList = unpack(keep, 1, 8)
end
-- Public advert content and consent: verify the actual text and macro that leave the client.
do
	local function ok(label, good) if not good then failed = failed + 1 end print((good and "ok   " or "FAIL ") .. label) end
	local function unbranded(text)
		if type(text) ~= "string" then return false end
		local low = text:lower()
		return not low:find("wuber", 1, true) and not low:find("wyft", 1, true) and not low:find("sells for you", 1, true)
	end
	local line = W.AdvertText("Ratchet", 12500)
	ok("advert: default is a service line, not an addon pitch", unbranded(line) and line:find("Ratchet", 1, true) and line:find("/w me", 1, true))
	ok("advert: free fare still works", unbranded(W.AdvertText("Ratchet", 0)) and W.AdvertText("Ratchet", 0):find("FREE", 1, true))
	ok("advert: discounted fare has no brand", unbranded(W.AdvertText("Ratchet", 6700, true)))
	ok("advert: rider thanks does not promote the addon", W.Heard.THANKS == "Thanks for the summon!")
	local custom = "Kodi Kargo - summons to Ratchet. Whisper me!"
	ok("advert: custom words are not prefixed or suffixed", W.AdvertOwnText(custom) == custom)
	ok("advert: old leading tags are removed", W.AdvertOwnText("[Wuber] [wuber] " .. custom) == custom)
	local stock = "Selling summons to Ratchet, 1g. Pay after you land. /w me"
	for _, name in ipairs({"Wuber", "Wyft"}) do
		local old = stock .. " or get the " .. name .. " addon. Warlocks: it sells for you too."
		ok("advert: prior " .. name .. " default pitch is removed", W.AdvertOwnText("[Wuber] " .. old) == stock .. ".")
	end
	local big = string.rep("summons ", 30)
	local clipped = W.AdvertOwnText(big)
	ok("advert: outgoing text stays within 200 bytes", type(clipped) == "string" and #clipped <= 200)
	local savedCombat, savedWait, savedBeacon, savedChannels = W.InCombat, W.AdvertWait, W.DriverBeacon, GetChannelList
	W.InCombat = function() return false end
	W.AdvertWait = function() return 0 end
	W.DriverBeacon = function() return nil end
	GetChannelList = function() return 2, "Trade", false end
	local savedLegacyTag = W.db.advertLegacyTag
	W.db.advertLegacyTag = nil
	local plan = W.AdvertPlan("Ratchet", 12500, { text = custom })
	ok("advert: manual macro sends exactly custom text", plan and plan.text == custom and plan.macro == "/2 " .. custom)
	plan = W.AdvertPlan("Ratchet", 12500)
	ok("advert: default macro is unbranded", plan and unbranded(plan.text) and plan.macro == "/2 " .. plan.text)
	W.db.advertLegacyTag = true
	plan = W.AdvertPlan("Ratchet", 12500, { text = custom })
	ok("advert: explicit legacy discovery opt-in adds exactly one marker", plan and plan.text == "[Wuber] " .. custom and plan.macro == "/2 [Wuber] " .. custom)
	plan = W.AdvertPlan("Ratchet", 12500)
	ok("advert: opt-in default adds marker but no recruitment", plan and plan.text == "[Wuber] " .. line)
	W.db.advertLegacyTag = false
	plan = W.AdvertPlan("Ratchet", 12500, { text = custom })
	ok("advert: turning legacy tag off restores the unbranded macro", plan and plan.text == custom)
	W.db.advertLegacyTag = savedLegacyTag
	ok("advert: shared addon message prefix stays compatible", W.PREFIX == "WUBER")
	local legacy = driver("Legacy Lock", 10000)
	W.drivers[legacy.key] = legacy
	local heard = W.HeardChatLine("[Wuber] Selling summons to Ratchet, 1g.", legacy.name, "Trade", "trade")
	ok("advert: incoming legacy tagged adverts are still recognised", heard == legacy.key)
	W.drivers[legacy.key] = nil
	W.AdvertWait = function() return 60 end
	local blocked, why = W.AdvertPlan("Ratchet", 12500, { text = custom })
	ok("advert: shared cooldown is unchanged", blocked == nil and why == "wait")
	W.InCombat = function() return true end
	blocked, why = W.AdvertPlan("Ratchet", 12500, { text = custom })
	ok("advert: no macro in combat", blocked == nil and why == "combat")
	W.InCombat, W.AdvertWait, W.DriverBeacon, GetChannelList = savedCombat, savedWait, savedBeacon, savedChannels
	if W.Eats then
		local fee = W.Eats.Fee
		W.Eats.Fee = function() return 5000 end
		ok("advert: mage service advert is unbranded", unbranded(W.Eats.AdvertText()))
		W.Eats.Fee = fee
	end
	local isOn = W.Mod("UI.Driver.State").advertOn
	if type(isOn) == "function" then
		local saved = W.db.advertOnline
		W.db.advertOnline = nil ok("advert: missing setting is off", not isOn())
		W.db.advertOnline = false ok("advert: disabled setting stays off", not isOn())
		W.db.advertOnline = true ok("advert: explicit opt-in is honoured", isOn())
		W.db.advertOnline = saved
	end
end
if W.lastError then failed = failed + 1 print("lastError: " .. tostring(W.lastError)) end
os.exit((failed == 0 and #problems == 0) and 0 or 1)
