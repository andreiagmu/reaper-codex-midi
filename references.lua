-- One independent analysis per clip, including repeated regions of one file.
local r=reaper
local R={}

function R.files(value)
  local parts={}
  for part in value:gmatch('[^%z]+') do parts[#parts+1]=part end
  if #parts<2 then return parts end
  local folder=table.remove(parts,1):gsub('[\\/]+$','')
  for i,name in ipairs(parts) do parts[i]=folder..'\\'..name end
  return parts
end

function R.used(ref)
  return ref.enabled~=false and (ref.influence or 50)>0
end

-- Readiness, generation and the button count must agree even for an offline file.
function R.status(refs)
  local count,pending,failed=0
  for i,ref in ipairs(refs) do
    if R.used(ref) then
      count=count+1
      if ref.err then failed=failed or i
      elseif not ref.detail then pending=pending or i end
    end
  end
  return count,failed or pending
end

function R.combine(refs)
  local count,missing=R.status(refs)
  if missing or count==0 then return nil,missing end
  local parts={'Only the listed reference IDs are active. Preserve these IDs even when numbers are skipped. '
    ..'Use the prompt to decide which aspects to borrow. By default, melody guides contour and phrasing, '
    ..'and mix guides groove, dynamics and harmonic color. Each influence is independent. '
    ..'At 1% use a trace, at 25% a subtle cue, at 50% balance with the source MIDI, '
    ..'at 75% make the chosen traits prominent, and at 100% let them lead the variation. '
    ..'Interpolate between these anchors. Favor stronger references when cues conflict. '
    ..'Respect the explicit musical instruction, target meter, harmony and boundaries throughout.'}
  for i,ref in ipairs(refs) do
    if R.used(ref) then
      local role=ref.mode=='melody' and 'Melody / hum' or 'Mix / style'
      parts[#parts+1]=('Ref %d (%s) - influence %d%%\n%s'):format(i,role,ref.influence or 50,ref.detail)
    end
  end
  return table.concat(parts,'\n\n')
end

function R.create(E,Wave,player)
  local M={}
  local function cancel(ref,key)
    if ref[key] then pcall(E.cancel,ref[key]) ref[key]=nil end
  end
  function M.cancel(ref)
    cancel(ref,'pending') cancel(ref,'loading')
  end
  function M.invalidate(ref)
    cancel(ref,'pending')
    ref.detail,ref.summary,ref.err=nil,nil,nil
    ref.due=r.time_precise()+.35
  end
  function M.configure(ref,enabled,influence)
    local wasUsed=R.used(ref)
    ref.enabled=enabled
    ref.influence=math.max(0,math.min(100,math.floor(influence+.5)))
    if wasUsed and not R.used(ref) then
      cancel(ref,'pending')
      ref.due=nil
    elseif not wasUsed and R.used(ref) then
      if ref.err or not r.file_exists(ref.path) then M.prepare(ref)
      else M.invalidate(ref) end
    end
  end
  function M.prepare(ref)
    M.cancel(ref)
    ref.wave,ref.waveError,ref.previewError=nil,nil,nil
    M.invalidate(ref)
    ref.needsWave=true
    if not r.file_exists(ref.path) then
      ref.needsWave,ref.due=nil,nil
      ref.err='File missing. Click its name to relink it.'
    end
  end
  function M.change(ref,start,duration,current)
    start,duration=Wave.limit(ref,start,duration)
    if ref.start==start and ref.duration==duration then return end
    if current~=false then player.stop() end
    ref.previewError=nil
    ref.start,ref.duration=start,duration
    M.invalidate(ref)
  end
  local function loadWave(ref,current)
    local reply=E.poll(ref.loading)
    if not reply then return end
    ref.loading=nil
    local wave=Wave.parse(reply)
    local src=r.PCM_Source_CreateFromFile(ref.path)
    if src then
      local duration=r.GetMediaSourceLength(src)
      r.PCM_Source_Destroy(src)
      if duration>=.25 then wave.total=math.min(wave.total,math.floor(duration*100+.00001)) end
    end
    if ref.zoomB and ref.zoomB<=wave.total then wave.zoomA,wave.zoomB=ref.zoomA,ref.zoomB end
    ref.zoomA,ref.zoomB=nil,nil
    ref.wave=wave
    M.change(ref,ref.start,ref.duration,current)
  end
  local function analyze(ref)
    local reply=E.poll(ref.pending)
    if reply then
      ref.pending=nil
      ref.summary,ref.detail=E.features(reply)
    end
  end
  function M.update(refs,selected)
    local busy=0
    for _,ref in ipairs(refs) do
      if ref.loading then
        local ok,msg=pcall(loadWave,ref,ref==selected)
        if not ok then cancel(ref,'loading') ref.waveError=tostring(msg) end
      end
      if ref.pending then
        local ok,msg=pcall(analyze,ref)
        if not ok then cancel(ref,'pending') ref.err=tostring(msg) end
      end
      if ref.loading or ref.pending then busy=busy+1 end
    end
    -- Bound concurrent decoders. Resolve the actual file length before analysis.
    local function schedule(ref)
      if busy>=2 or ref.loading or ref.pending then return end
      if ref.needsWave then
        ref.needsWave=nil
        local ok,result=pcall(E.waveform,ref.path)
        if ok then ref.loading=result busy=busy+1 else ref.waveError=tostring(result) end
      elseif R.used(ref) and ref.due and r.time_precise()>=ref.due and not (ref.wave and ref.wave.drag) then
        ref.due=nil
        local ok,result=pcall(E.analyze,ref.path,ref.mode,ref.start,ref.duration)
        if ok then ref.pending=result busy=busy+1 else ref.err=tostring(result) end
      end
    end
    if selected then schedule(selected) end
    for _,ref in ipairs(refs) do if ref~=selected then schedule(ref) end end
  end
  return M
end
return R
