local MAJOR_VERSION = "LibGetFrame-1.0"
local MINOR_VERSION = 26
if not LibStub then error(MAJOR_VERSION .. " requires LibStub.") end
local lib = LibStub:NewLibrary(MAJOR_VERSION, MINOR_VERSION)
if not lib then return end

lib.callbacks = lib.callbacks or LibStub("CallbackHandler-1.0"):New(lib)
local callbacks = lib.callbacks

local GetPlayerInfoByGUID, UnitExists, IsAddOnLoaded, UnitIsUnit, SecureButton_GetUnit = GetPlayerInfoByGUID, UnitExists, IsAddOnLoaded, UnitIsUnit, SecureButton_GetUnit
local tinsert, CopyTable, wipe = tinsert, CopyTable, wipe

local maxDepth = 50

local defaultFramePriorities = {
    -- raid frames
    "^Vd1", -- vuhdo
    "^Vd2", -- vuhdo
    "^Vd3", -- vuhdo
    "^Vd4", -- vuhdo
    "^Vd5", -- vuhdo
    "^Vd", -- vuhdo
    "^HealBot", -- healbot
    "^GridLayout", -- grid
    "^Grid2Layout", -- grid2
    "^PlexusLayout", -- plexus
    "^ElvUF_RaidGroup", -- elv
    "^oUF_bdGrid", -- bdgrid
    "^oUF_.-Raid", -- generic oUF
    "^LimeGroup", -- lime
    "^SUFHeaderraid", -- suf
    -- party frames
    "^AleaUI_GroupHeader", -- Alea
    "^SUFHeaderparty", --suf
    "^ElvUF_PartyGroup", -- elv
    "^oUF_.-Party", -- generic oUF
    "^PitBull4_Groups_Party", -- pitbull4
    "^CompactRaid", -- blizz
    "^PartyMemberFrame", -- blizz
    -- player frame
    "^SUFUnitplayer",
    "^PitBull4_Frames_Player",
    "^ElvUF_Player",
    "^oUF_.-Player",
    "^PlayerFrame",
}

local defaultPlayerFrames = {
    "SUFUnitplayer",
    "PitBull4_Frames_Player",
    "ElvUF_Player",
    "oUF_.-Player",
    "oUF_PlayerPlate",
    "PlayerFrame",
}
local defaultTargetFrames = {
    "SUFUnittarget",
    "PitBull4_Frames_Target",
    "ElvUF_Target",
    "oUF_.-Target",
    "TargetFrame",
}
local defaultTargettargetFrames = {
    "SUFUnittargetarget",
    "PitBull4_Frames_Target's target",
    "ElvUF_TargetTarget",
    "oUF_.-TargetTarget",
    "oUF_ToT",
    "TargetTargetFrame",
}
local defaultPartyFrames = {
    "^AleaUI_GroupHeader",
    "^SUFHeaderparty",
    "^ElvUF_PartyGroup",
    "^oUF_.-Party",
    "^PitBull4_Groups_Party",
    "^PartyMemberFrame",
}
local defaultPartyTargetFrames = {
    "SUFChildpartytarget%d",
}
local defaultRaidFrames = {
    "^Vd",
    "^HealBot",
    "^GridLayout",
    "^Grid2Layout",
    "^PlexusLayout",
    "^ElvUF_RaidGroup",
    "^oUF_.-Raid",
    "^LimeGroup",
    "^SUFHeaderraid",
    "^RaidPullout",
}

local GetFramesCache = {}
local FrameToFrameName = {data = GetFramesCache}
local FrameToUnit = {data = {}}

-- No coroutine or recursive sibling/parent walk. Only complete jobs publish.
local scannerFrame = CreateFrame("Frame")
scannerFrame:Hide()
local Scanner = {
  state = "IDLE", generation = 0, worldEpoch = 0, faults = 0,
  -- Keep a single native multiple-return call below Lua 5.1 C-stack limits.
  limits = { depth = maxDepth, nodes = 65536, children = 6000, references = 131072,
    parentFields = 262144, nameDepth = 50, nameLength = 4096, ops = 128, sliceMS = 1 },
  stats = { requests = 0, started = 0, completed = 0, aborted = 0, retries = 0,
    operations = 0, maxSliceMS = 0, slowSlices = 0, maxCallbackMS = 0,
    callbackErrors = 0, maxNodes = 0, maxReferences = 0 },
  trace = {}, frame = scannerFrame,
}
local function now() return GetTime and GetTime() or 0 end
local function clock() return debugprofilestop and debugprofilestop() end
local function elapsed(start) local finish = clock(); return start and finish and math.max(0, finish - start) or 0 end
local function message(value) return type(value) == "string" and value:sub(1, 200) or type(value) end
function Scanner:Record(kind, detail)
  local index = (self.traceIndex or 0) % 32 + 1
  self.traceIndex = index
  self.trace[index] = { event = kind, detail = detail, generation = self.generation, at = now() }
end
function Scanner:Diagnostics()
  local out = { revision = "2026.12.05.3", state = self.state, generation = self.generation,
    worldEpoch = self.worldEpoch, faults = self.faults, lastComplete = self.lastComplete,
    lastError = self.lastError, pending = self.pending and true or false, superseded = self.superseded }
  for key, value in pairs(self.stats) do out[key] = value end
  return out
end
function Scanner:Context()
  local raid = GetNumRaidMembers and GetNumRaidMembers() or 0
  local party = GetNumPartyMembers and GetNumPartyMembers() or 0
  local values = { tostring(raid), tostring(party) }
  if UnitGUID then
    values[#values + 1] = UnitGUID("player") or ""
    for i = 1, math.min(raid > 0 and raid or party, 40) do
      values[#values + 1] = UnitGUID((raid > 0 and "raid" or "party") .. i) or ""
    end
  end
  return table.concat(values, ":")
end
function Scanner:Request(delay, force)
  if self.disposed or not self:CheckOwner() then return end
  self.stats.requests = self.stats.requests + 1
  local context = self:Context()
  if force or self.context ~= context then
    self.context = context; self.faults = 0; self.warned = nil
    if self.state == "DEGRADED" or self.state == "BACKOFF" then self.state = "IDLE" end
  end
  if self.state == "DEGRADED" then return end
  if self.job or self.state == "COMMITTING" then self.pending = true; return end
  local due = now() + (delay or 0)
  if self.state == "IDLE" then self.state = "DEBOUNCING"; self.due = due
  elseif self.state == "DEBOUNCING" then self.due = math.min(self.due, due) end
  scannerFrame:Show()
end
function Scanner:WorldChanged()
  if self.disposed then return end
  self.worldEpoch = self.worldEpoch + 1; self.generation = self.generation + 1
  self.faults = 0; self.warned = nil; self.pending = nil
  if self.state == "COMMITTING" then self.pending = true; return end
  self.job = nil; self.state = "IDLE"; self:Record("world")
  self:Request(0)
end
function Scanner:Begin()
  self.generation = self.generation + 1
  self.job = { generation = self.generation, epoch = self.worldEpoch,
    stack = { { frame = UIParent, depth = 0, phase = "enter" } },
    visited = {}, names = {}, units = {}, parentIndexes = {}, nodes = 0,
    references = 1, fields = 0, added = {}, updated = {}, removed = {} }
  self.state = "SCANNING"; self.due = nil; self.pending = nil
  self.stats.started = self.stats.started + 1; self:Record("begin")
end
function Scanner:Abort(problem)
  self.stats.aborted = self.stats.aborted + 1
  self.lastError = message(problem); self.faults = self.faults + 1
  self:Record("abort", self.lastError)
  self.job = nil; self.pending = nil
  if self.faults <= 2 then
    self.state = "BACKOFF"; self.due = now() + (self.faults == 1 and 1 or 4)
    self.stats.retries = self.stats.retries + 1
  else
    self.state = "DEGRADED"; self.due = nil; scannerFrame:Hide()
    if not self.warned and DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.AddMessage then
      self.warned = true
      pcall(DEFAULT_CHAT_FRAME.AddMessage, DEFAULT_CHAT_FRAME,
        "WeakAuras: unit-frame scan paused after repeated errors. Existing valid frames remain available; inspect LibGetFrame scan diagnostics.")
    end
  end
end
function Scanner:Pop(job)
  job.stack[#job.stack] = nil
end
function Scanner:ScanStep(job)
  local cursor = job.stack[#job.stack]
  if not cursor then self.state = "DIFFING"; job.diffPhase = "new"; return end
  local frame = cursor.frame
  if cursor.phase == "enter" then
    if not frame or cursor.depth >= self.limits.depth or job.visited[frame] then self:Pop(job); return end
    job.visited[frame] = true; job.nodes = job.nodes + 1
    if job.nodes > self.limits.nodes then error("LGF node capacity") end
    self.stats.maxNodes = math.max(self.stats.maxNodes, job.nodes)
    if (frame.IsForbidden and frame:IsForbidden()) or (frame.CanBeAccessedInContext and not frame:CanBeAccessedInContext()) then self:Pop(job); return end
    cursor.kind = frame:GetObjectType(); cursor.phase = "leave"
    if cursor.kind == "Frame" or cursor.kind == "Button" then
      local count = frame.GetNumChildren and frame:GetNumChildren()
      if count and count > self.limits.children then error("LGF child capacity") end
      local children = { frame:GetChildren() }
      if #children > self.limits.children then error("LGF child capacity") end
      job.references = job.references + #children
      if job.references > self.limits.references then error("LGF reference capacity") end
      self.stats.maxReferences = math.max(self.stats.maxReferences, job.references)
      cursor.children = children; cursor.count = #children; cursor.index = 1; cursor.phase = "children"
    end
  elseif cursor.phase == "children" then
    if cursor.index <= cursor.count then
      local child = cursor.children[cursor.index]
      cursor.children[cursor.index] = nil; cursor.index = cursor.index + 1
      if child then job.stack[#job.stack + 1] = { frame = child, depth = cursor.depth + 1, phase = "enter" } end
    else
      job.references = job.references - cursor.count
      cursor.children = nil; cursor.phase = "leave"
    end
  else
    if cursor.kind == "Button" then
      local unit = SecureButton_GetUnit(frame)
      if unit and frame:IsVisible() then
        local name = frame:GetName()
        if name then job.names[frame] = name; job.units[frame] = unit end
      end
    end
    self:Pop(job)
  end
end
function Scanner:DiffStep(job)
  if job.diffPhase == "new" then
    local frame, unit = next(job.units, job.diffCursor); job.diffCursor = frame
    if frame then
      local previous = FrameToUnit.data[frame]
      if previous == nil then job.added[#job.added + 1] = { frame, unit }
      elseif previous ~= unit then job.updated[#job.updated + 1] = { frame, unit, previous } end
    else job.diffPhase = "old"; job.diffCursor = nil end
  else
    local frame, unit = next(FrameToUnit.data, job.diffCursor); job.diffCursor = frame
    if frame then
      if job.units[frame] == nil then job.removed[#job.removed + 1] = { frame, unit } end
    else self:Commit(job) end
  end
end
function Scanner:Commit(job)
  if self.job ~= job or job.generation ~= self.generation or job.epoch ~= self.worldEpoch then return end
  self.state = "COMMITTING"
  FrameToFrameName.data = job.names; GetFramesCache = job.names; FrameToUnit.data = job.units
  self.lastComplete = now(); self.stats.completed = self.stats.completed + 1
  self.faults = 0; self.lastError = nil
  local started = clock()
  local function fire(event, ...)
    local ok = pcall(callbacks.Fire, callbacks, event, ...)
    if not ok then self.stats.callbackErrors = self.stats.callbackErrors + 1 end
  end
  fire("GETFRAME_REFRESH")
  for _, row in ipairs(job.added) do fire("FRAME_UNIT_UPDATE", row[1], row[2]) end
  for _, row in ipairs(job.updated) do fire("FRAME_UNIT_UPDATE", row[1], row[2]) end
  for _, row in ipairs(job.removed) do fire("FRAME_UNIT_REMOVED", row[1], row[2]) end
  local callbackMS = elapsed(started)
  self.sliceCallbackMS = (self.sliceCallbackMS or 0) + callbackMS
  self.stats.maxCallbackMS = math.max(self.stats.maxCallbackMS, callbackMS)
  self:Record("complete", job.nodes)
  self.job = nil
  if self.disposed then self.state = "DISPOSED"; scannerFrame:Hide(); return end
  local pending = self.pending; self.pending = nil; self.state = "IDLE"; scannerFrame:Hide()
  if pending then self:Request(0.1) end
end
function Scanner:Step()
  if self.disposed or not self:CheckOwner() then return end
  if not self.job then
    if self.state ~= "DEBOUNCING" and self.state ~= "BACKOFF" then scannerFrame:Hide(); return end
    if now() < self.due then return end
    self:Begin()
  end
  local job = self.job; local started = clock(); local ops = 0
  while self.job == job and ops < self.limits.ops do
    if ops > 0 and started and elapsed(started) >= self.limits.sliceMS then break end
    if job.generation ~= self.generation or job.epoch ~= self.worldEpoch then return end
    ops = ops + 1
    self.stats.operations = self.stats.operations + 1
    if self.state == "SCANNING" then self:ScanStep(job)
    elseif self.state == "DIFFING" then self:DiffStep(job)
    else break end
  end
end
function Scanner:Dispose()
  self.disposed = true; self.job = nil; self.pending = nil; self.state = "DISPOSED"
  scannerFrame:SetScript("OnUpdate", nil); scannerFrame:Hide()
  if self.listener and self.listener.UnregisterAllEvents then self.listener:UnregisterAllEvents() end
end
function Scanner:CheckOwner()
  local selected, minor = LibStub:GetLibrary(MAJOR_VERSION, true)
  if selected == lib and minor == MINOR_VERSION then return true end
  self.superseded = minor or "missing"; self:Record("superseded", self.superseded)
  self:Dispose()
  if DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.AddMessage then
    pcall(DEFAULT_CHAT_FRAME.AddMessage, DEFAULT_CHAT_FRAME,
      "WeakAuras: LibGetFrame scan fix superseded by another library. Check the selected implementation before raid testing.")
  end
  return false
end
scannerFrame:SetScript("OnUpdate", function()
  local started = clock(); Scanner.sliceCallbackMS = 0
  local ok, problem = pcall(Scanner.Step, Scanner)
  local spent = math.max(0, elapsed(started) - Scanner.sliceCallbackMS)
  Scanner.stats.maxSliceMS = math.max(Scanner.stats.maxSliceMS, spent)
  if spent > 2 then Scanner.stats.slowSlices = Scanner.stats.slowSlices + 1 end
  if not ok then Scanner:Abort(problem) end
end)
local function ScanForUnitFrames(noDelay) Scanner:Request(noDelay and 0 or 1) end
function lib.ScanForUnitFrames() Scanner:Request(0, true) end

local function isFrameFiltered(name, ignoredFrames)
    for _, filter in pairs(ignoredFrames) do
        if name:find(filter) then
            return true
        end
    end
    return false
end

local function GetUnitFrames(target, ignoredFrames)
    if not UnitExists(target) then
        if type(target) ~= "string" then return end
        local B = tonumber(target:sub(5, 5), 16)
        if B and B % 8 == 0 then
            target = select(6, GetPlayerInfoByGUID(target))
        else
            target = target:gsub(" .*", "")
        end
        if not UnitExists(target) then
            return
        end
    end

    local frames
    for frame, frameName in pairs(GetFramesCache) do
        local unit = SecureButton_GetUnit(frame)
        if unit and UnitIsUnit(unit, target)
        and not isFrameFiltered(frameName, ignoredFrames)
        then
            frames = frames or {}
            frames[frame] = frameName
        end
    end
    return frames
end

local function ElvuiWorkaround(frame)
    if IsAddOnLoaded("ElvUI") and frame and frame:GetName():find("^ElvUF_") and frame.Health then
        return frame.Health
    else
        return frame
    end
end

local defaultOptions = {
    framePriorities = defaultFramePriorities,
    ignorePlayerFrame = true,
    ignoreTargetFrame = true,
    ignoreTargettargetFrame = true,
    ignorePartyFrame = false,
    ignorePartyTargetFrame = true,
    ignoreRaidFrame = false,
    playerFrames = defaultPlayerFrames,
    targetFrames = defaultTargetFrames,
    targettargetFrames = defaultTargettargetFrames,
    partyFrames = defaultPartyFrames,
    partyTargetFrames = defaultPartyTargetFrames,
    raidFrames = defaultRaidFrames,
    ignoreFrames = {
        "PitBull4_Frames_Target's target's target",
        "ElvUF_PartyGroup%dUnitButton%dTarget",
        "ElvUF_FocusTarget",
        "RavenButton"
    },
    returnAll = false,
}

local GetFramesCacheListener
local function Init(noDelay)
    GetFramesCacheListener = CreateFrame("Frame")
    Scanner.listener = GetFramesCacheListener
    GetFramesCacheListener:RegisterEvent("PLAYER_REGEN_DISABLED")
    GetFramesCacheListener:RegisterEvent("PLAYER_REGEN_ENABLED")
    GetFramesCacheListener:RegisterEvent("PLAYER_ENTERING_WORLD")
    GetFramesCacheListener:RegisterEvent("PARTY_MEMBERS_CHANGED")
    GetFramesCacheListener:RegisterEvent("RAID_ROSTER_UPDATE")
    GetFramesCacheListener:SetScript("OnEvent", function(self,event)
        if event == "PLAYER_ENTERING_WORLD" then Scanner:WorldChanged() end
        ScanForUnitFrames(false)
    end)
    ScanForUnitFrames(noDelay)
end

function lib.GetUnitFrame(target, opt)
    if type(GetFramesCacheListener) ~= "table" then Init(true) end
    opt = opt or {}
    setmetatable(opt, { __index = defaultOptions })

    if not target then return end

    local ignoredFrames = CopyTable(opt.ignoreFrames)
    if opt.ignorePlayerFrame then
        for _,v in pairs(opt.playerFrames) do
            tinsert(ignoredFrames, v)
        end
    end
    if opt.ignoreTargetFrame then
        for _,v in pairs(opt.targetFrames) do
            tinsert(ignoredFrames, v)
        end
    end
    if opt.ignoreTargettargetFrame then
        for _,v in pairs(opt.targettargetFrames) do
            tinsert(ignoredFrames, v)
        end
    end
    if opt.ignorePartyFrame then
        for _,v in pairs(opt.partyFrames) do
            tinsert(ignoredFrames, v)
        end
    end
    if opt.ignorePartyTargetFrame then
        for _,v in pairs(opt.partyTargetFrames) do
            tinsert(ignoredFrames, v)
        end
    end
    if opt.ignoreRaidFrame then
        for _,v in pairs(opt.raidFrames) do
            tinsert(ignoredFrames, v)
        end
    end

    local frames = GetUnitFrames(target, ignoredFrames)
    if not frames then return end

    if not opt.returnAll then
        for i = 1, #opt.framePriorities do
            for frame, frameName in pairs(frames) do
                if frameName:find(opt.framePriorities[i]) then
                    return ElvuiWorkaround(frame)
                end
            end
        end
        local next = next
        return ElvuiWorkaround(next(frames))
    else
        for frame in pairs(frames) do
            frames[frame] = ElvuiWorkaround(frame)
        end
        return frames
    end
end
lib.GetFrame = lib.GetUnitFrame -- compatibility
-- A retained LibStub table/marker alone is not proof of the selected implementation.
do
  local expected = lib.GetUnitFrame
  local expectedWorker = scannerFrame:GetScript("OnUpdate")
  lib.MortoizeScanFix = {
    revision = "2026.12.05.3", upstreamMinor = MINOR_VERSION,
    GetDiagnostics = function() return Scanner:Diagnostics() end,
    IsCurrent = function()
      local selected, minor = LibStub:GetLibrary(MAJOR_VERSION, true)
      return selected == lib and minor == MINOR_VERSION and lib.GetUnitFrame == expected
        and lib.GetFrame == expected and scannerFrame:GetScript("OnUpdate") == expectedWorker
        and not Scanner.disposed
    end,
    Dispose = function() Scanner:Dispose() end,
  }
end

