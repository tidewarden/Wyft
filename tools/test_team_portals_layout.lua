-- Check the actual Stack layout with mock game frames, including pills which grow unless locked.
local function region(parent, name)
    local r = { parent = parent, name = name, children = {}, visible = true, width = 0, height = 0 }
    if parent then parent.children[#parent.children + 1] = r end
    function r:SetSize(w,h) self.width,self.height = w,h end
    function r:GetHeight() return self.height end
    function r:GetWidth() return self.width end
    function r:IsShown() return self.visible end
    function r:IsVisible() return self.visible and (not self.parent or self.parent:IsVisible()) end
    function r:Show() self.visible = true end
    function r:Hide() self.visible = false end
    function r:ClearAllPoints() self.point = nil end
    function r:SetPoint(point, _, _, x, y) self.point = {point,x,y} end
    function r:SetScript(_, fn) self.handler = fn end
    function r:HookScript(_, fn) self.hook = fn end
    function r:SetText(text) self.text = text end
    function r:SetStyle() end
    return r
end
CreateFrame = function(_, _, parent) return region(parent) end
local providerList = {{key="mage1",name="A mage with a very long name"},{key="mage2",name="Second mage"},{key="mage3",name="Third mage"},{key="mage4",name="Fourth mage"}}
local state = { mage=false, booking=nil, status="Choose a city and an available mage." }
local P = {}
function P.Available() return true end
function P.Cities() return {{name="Orgrimmar"},{name="Undercity"},{name="Thunder Bluff"}} end
function P.IsMage() return state.mage end
function P.Booking() return state.booking end
function P.Status() return state.status end
function P.Advertising() return false end
function P.Providers() for _,p in ipairs(providerList) do p.price=5000 end; return providerList end
function P.Fare() return 5000 end
function P.Readiness() return {mask=1,runes=state.economy and 0 or 2,reagentEconomy=state.economy,reagentReady=true,scrolls=1,scrollReady=true,cities={{name="Orgrimmar",known=true,ready=true},{name="Undercity",known=false,ready=false},{name="Thunder Bluff",known=nil,ready=false}}} end
function P.Stats() return {earnings=1000,tips=0,teams=1} end
function P.Due(b) return math.max(0,(b.price or 0)-(b.paid or 0)) end
function P.Discover() return true end
local T = {}
function T.Try(r, method, ...) if r[method] then return r[method](r,...) end end
function T.DrawnSize() return 14 end
function T.Spacing() return 2 end
function T.Pill(parent,text,_,width,height)
    local b = region(parent,text)
    b:SetSize(width,height)
    b.label = region(b)
    function b:SetLabel(s)
        self.text = s
        if not self.fixed then self.width = math.max(self.width, #s * 11 + 38) end
    end
    b:SetLabel(text)
    return b
end
function T.Box(_, b, opts) b.fixed = opts.grow == false and opts.min == opts.max end
function T.Para(parent, _, _, width)
    local r = region(parent)
    r.width = width
    function r:SetPara(s) self.text = s; self.paraH = math.ceil(math.max(1,#s)/35)*18; self.height = self.paraH end
    return r
end
function T.Field(parent,w,h,opts) local r=region(parent);r:SetSize(w,h);function r:Sync() self.text=opts.get() end;function r:Text() return self.text end;return r end
function T.Scroll(parent)
    local s = region(parent)
    s.content = region(s)
    function s:SetContentHeight(h) self.content.height = h end
    return s
end
local builder, redraw, notice, toasts, sounds, opened = nil, nil, nil, {}, {}, 0
local W = { TeamPortals=P, Theme=T, db={}, UI={ AddTab=function(_,fn) builder=fn end } }
function W.UI.Toast(text,style,click,direct) toasts[#toasts+1]={text=text,style=style,click=click,direct=direct} end
function W.UI.Toggle() opened=opened+1 end
function W.UI.SelectTab(name) assert(name=="Portals") end
function W.Sound(sound) sounds[#sounds+1]=sound end
function W.Module() return {} end
function W.OnLogin(fn) fn() end
function W.Listen(event,fn) if event=="TEAM_PORTALS" then redraw=fn elseif event=="TEAM_PORTAL_NOTICE" then notice=fn end end
function W.Now() return 100 end
function W.Money(n) return tostring(n or 0) .. " copper" end
function W.Safe(_,fn) fn() end
assert(loadfile("Theme/Stack.lua"))("Wyft",W)
assert(loadfile("Portals/Panel.lua"))("Wyft",W)
local body=region(nil)
body:SetSize(360,544)
builder(body)
local content=body.children[1].content
local function verify()
    local bottom=0
    for _,r in ipairs(content.children) do
        if r:IsShown() then
            assert(r.point and r.point[1]=="TOPLEFT")
            local x,y=r.point[2],-r.point[3]
            assert(x==16 and r.width<=328 and y>=bottom, r.text or r.name or "row overlap")
            bottom=y+r.height
            for _,child in ipairs(r.children) do
                if child:IsShown() and child.fixed then
                    assert(child.width==104 or child.width==160)
                    assert(child.point, "missing row alignment")
                    local left=child.point[1]=="TOPRIGHT" and r.width-child.width+child.point[2] or child.point[2]
                    assert(left>=0 and left+child.width<=r.width)
                end
            end
        end
    end
    assert(content.height>=bottom+12)
end
verify()
-- Every city cell carries its long label without altering the grid width.
local cityRow
for _,r in ipairs(content.children) do if #r.children==3 then cityRow=r end end
assert(cityRow and cityRow.children[1].width==104 and cityRow.children[2].point[2]==112 and cityRow.children[3].point[2]==224)
state.mage=true; redraw(); verify()
state.economy=true; redraw(); verify()
local visibleEconomy=false
for _,r in ipairs(content.children) do if r:IsShown() and r.text and r.text:find("not required: Reagent Economy",1,true) then visibleEconomy=true end end
assert(visibleEconomy)
state.booking={role="team",phase="accepted",city=3,name="An unusually long mage name",addr="Mage-LongRealmName",price=5000,paid=0}
state.status=string.rep("Wait for the mage at the inn. ",8); redraw(); verify()
state.booking.role="mage";state.booking.phase="offered";redraw();verify()
state.booking.phase="accepted";redraw();verify()
state.booking.role="team";state.booking.phase="portal";redraw();verify()
state.booking.phase="paying";redraw();verify()
state.booking.role="mage";state.booking.paid=2500;redraw();verify()
state.booking=nil;providerList={};redraw();verify()
-- Requests get the same clickable, direct toast as driver bookings.
state.booking={role="mage",phase="offered",city=1,name="Team",id="abc123",price=5000,paid=0,expires=145}
notice(state.booking,"request")
assert(#toasts==1 and toasts[1].style=="ask" and toasts[1].direct and toasts[1].text:find("Orgrimmar",1,true))
assert(#sounds==1 and sounds[1]=="found")
toasts[1].click();assert(opened==1)
state.booking.phase="accepted";toasts[1].click();assert(opened==1)
W.db.driverSounds="off";state.booking.phase="offered";notice(state.booking,"request");assert(#toasts==2 and #sounds==1)
local resume
W.UI.WhenMayOpen=function(_,fn) resume=fn end
notice(state.booking,"request");state.booking=nil;resume();assert(#toasts==2)
state.booking={role="team",phase="accepted",city=1,name="Mage",id="xyz789",price=5000,paid=0,expires=145}
notice(state.booking,"accepted");resume();assert(#toasts==3 and toasts[3].style=="found")
state.booking.phase="portal";notice(state.booking,"portal");resume();assert(#toasts==4 and toasts[4].style=="summon")
print("Portal button alignment, dynamic layout and booking toasts passed")
