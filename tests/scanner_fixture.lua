T = { time = 0, frames = {}, callbacks = {}, events = {}, units = {player="P", raid1="P", raid2="Q"}, addons = {} }
tinsert=table.insert
function GetTime() return T.time end
function GetNumRaidMembers() return T.raid or 2 end
function GetNumPartyMembers() return 0 end
function UnitGUID(unit) return T.units[unit] end
function UnitExists(unit) return T.units[unit] ~= nil end
function UnitIsUnit(a,b) return T.units[a] and T.units[a] == T.units[b] end
function SecureButton_GetUnit(frame) if frame.badUnit then error("unit query fault")end;T.unitReads=T.unitReads or{};T.unitReads[#T.unitReads+1]=frame.name or"?";return frame.unit end
function IsAddOnLoaded(name) return T.addons[name] end
function GetPlayerInfoByGUID() end
function wipe(t) for k in pairs(t) do t[k]=nil end end
function CopyTable(t) local o={};for k,v in pairs(t)do o[k]=type(v)=="table"and CopyTable(v)or v end;return o end
local methods = {}
function methods:GetObjectType() if self.broken then error("broken node")end;return self.kind end
function methods:GetName() return self.name end
function methods:GetParent() return self.parent end
function methods:GetChildren() self.childReads=(self.childReads or 0)+1;return unpack(self.children) end
function methods:GetNumChildren() return self.fakeCount or #self.children end
function methods:IsVisible() return self.visible and(not self.parent or self.parent:IsVisible())end
function methods:IsShown() return self.visible end
function methods:Show() self.visible=true end
function methods:Hide() self.visible=false end
function methods:SetScript(event,fn) self.handlers[event]=fn end
function methods:GetScript(event) return self.handlers[event]end
function methods:RegisterEvent(event) self.registered[event]=true end
function methods:UnregisterAllEvents() self.registered={}end
function methods:DoPositionChildren() T.positions=(T.positions or 0)+1 end
function make(name,kind,parent,unit)
 local f=setmetatable({name=name,kind=kind or"Frame",parent=parent,unit=unit,children={},visible=true,handlers={},registered={}},{__index=methods})
 T.frames[#T.frames+1]=f
 if parent then parent.children[#parent.children+1]=f end
 return f
end
UIParent=make("UIParent")
function CreateFrame(kind,name,parent)return make(name,kind,parent)end
LibStub={libs={},minors={}}
function LibStub:NewLibrary(name,minor)
 if self.minors[name]and self.minors[name]>=minor then return end
 self.minors[name]=minor;self.libs[name]=self.libs[name]or{};return self.libs[name]
end
function LibStub:GetLibrary(name,silent)
 if not self.libs[name]and not silent then error("missing library "..name)end
 return self.libs[name],self.minors[name]
end
setmetatable(LibStub,{__call=LibStub.GetLibrary})
LibStub.libs["CallbackHandler-1.0"]={New=function(_,lib)
 lib.RegisterCallback=function(owner,event,fn)
  T.callbacks[event]=T.callbacks[event]or{};T.callbacks[event][owner]=fn
 end
 return {Fire=function(_,event,...)
  T.events[#T.events+1]={event,...}
  for _,fn in pairs(T.callbacks[event]or{})do fn(event,...)end
 end}
end}
DEFAULT_CHAT_FRAME={AddMessage=function(_,text)T.warning=text;T.warnings=(T.warnings or 0)+1 end}
function event(name,...)
 for _,f in ipairs(T.frames)do if f.registered[name]and f.handlers.OnEvent then f.handlers.OnEvent(f,name,...)end end
end
function tick(n,dt)
 for i=1,n do
  T.time=T.time+(dt or .016)
  for _,f in ipairs(T.frames)do if f.visible and f.handlers.OnUpdate then f.handlers.OnUpdate(f,dt or .016)end end
 end
end
function engine()
 for _,f in ipairs(T.frames)do
  local fn=f.handlers.OnUpdate
  if fn then for i=1,20 do
   local n,v=debug.getupvalue(fn,i);if not n then break end
   if n=="Scanner"then return v end
  end end
 end
end
function finish()
 for i=1,100000 do
  local s=LGF.MortoizeScanFix.GetDiagnostics().state
  if s=="IDLE"or s=="DEGRADED"or s=="DISPOSED"then return s end
  tick(1)
 end
 error("scanner failed to terminate")
end
function start() LGF.GetUnitFrame("raid1");return finish()end
function rescan()LGF.ScanForUnitFrames();return finish()end
function namedButtons(n)
 for i=1,n do make("ElvUF_RaidGroup1UnitButton"..i,"Button",UIParent,i%2==0 and"raid1"or"raid2")end
end
function actionGlowStart(_,frame,id)T.glows=T.glows or{};T.glows[id]=frame end
function actionGlowStop(_,frame,id)if T.glows then T.glows[id]=nil end end
Private={dyngroup_unitframe_monitor={},AnchorFrame=function(data,region,parent)T.anchored=(T.anchored or 0)+1 end}
WeakAuras={HiddenFrames={}}
glow_frame_monitor={}
anchor_unitframe_monitor={}

function IsInRaid()return GetNumRaidMembers()>0 end
function GetNumGroupMembers()return GetNumRaidMembers()end
function GetNumSubgroupMembers()return GetNumPartyMembers()end

function Mixin(object,...)for i=1,select("#",...)do for k,v in pairs(select(i,...))do object[k]=v end end;return object end

function methods:IsForbidden()return false end
