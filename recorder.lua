-- Recording uses a private job folder, never the project transport or track arms.
local r=reaper
local base=debug.getinfo(1,'S').source:match('^@(.+[\\/])')
local C={mode='mic',device=-1}
local now=r.time_precise
local python=... or dofile(base..'python_runtime.lua')
local function read(path)
  local f=io.open(path,'rb')
  if f then local data=f:read('a') f:close() return data end
end
local function write(path,data)
  local f=io.open(path,'wb')
  if not f then error('Cannot write recording data. Check the Codex MIDI folder.',0) end
  local ok=f:write(data or '')
  if not f:close() or not ok then error('Cannot write recording data. Check disk space.',0) end
end
local function clean(dir)
  for _,file in ipairs({'command','result','live','meter','stop','cancel','clip.wav','meter.tmp'}) do
    os.remove(dir..file)
  end
  os.remove(dir:sub(1,-2))
end
local function launch(action,data)
  local command=python.command()
  local token=r.genGuid():gsub('[^a-fA-F0-9]','')
  local dir=base..'jobs\\'..token..'\\'
  r.RecursiveCreateDirectory(dir,0)
  C.task={dir=dir,action=action,started=now(),token=token}
  write(dir..'command',action..'\n'..(data or ''))
  if action=='mic' then write(dir..'live') end
  r.ExecProcess(command..'"'..base..'recorder.py" '..token,-1)
end
function C.cancel()
  local task=C.task
  C.task,C.stage,C.midi,C.open,C.err=nil,nil,nil,false,nil
  if task then
    pcall(write,task.dir..'cancel')
    if r.file_exists(task.dir..'result') then clean(task.dir) end
  end
end
function C.show()
  C.open,C.err=true,nil
  C.inputs={{id=-1,name='Windows default input'}}
  launch('list')
end

local function pollMidi()
  local m=C.midi
  local elapsed=math.min(60,now()-m.start)
  local events,previous={},m.last
  for i=0,4095 do
    local seq,msg,offset,device=r.MIDI_GetRecentInputEvent(i)
    if seq==0 or seq==previous then break end
    if i==0 then m.last=seq end
    if device&0x10000==0 and #msg>=3 then
      events[#events+1]={msg=msg,t=math.max(0,elapsed+offset/m.rate),device=device&0xffff}
    end
  end
  local function release(key,t)
    local n=m.down[key]
    if n then n.b=math.min(60,math.max(t,n.a+.01)) m.down[key]=nil end
  end
  for i=#events,1,-1 do
    local ev=events[i]
    local status,k,v=ev.msg:byte(1,3)
    local kind,channel=status&0xf0,ev.device*16+(status&15)
    local key=channel*128+k
    if kind==0x90 and v>0 and ev.t<60 then
      if #m.notes>=2048 then error('Too many notes. Try a shorter performance.',0) end
      release(key,ev.t)
      local n={a=ev.t,pitch=k,v=v}
      m.down[key]=n m.notes[#m.notes+1]=n
      m.lastPitch=k
    elseif kind==0x80 or kind==0x90 then
      if m.pedal[channel] and m.down[key] then m.down[key].sustained=true
      else release(key,ev.t) end
    elseif kind==0xb0 and (k==64 or k==123 or k==120) then
      m.pedal[channel]=k==64 and v>=64
      if not m.pedal[channel] then
        for id,n in pairs(m.down) do
          if id//128==channel and (n.sustained or k~=64) then release(id,ev.t) end
        end
      end
    end
  end
  C.seconds=elapsed
end
function C.start()
  if not C.open or C.task or C.stage then return end
  C.err,C.seconds,C.peak=nil,0,0
  if C.mode=='mic' then
    C.stage='starting'
    launch('mic',tostring(C.device))
  else
    local _,rate=r.GetAudioDeviceInfo('SRATE')
    rate=tonumber(rate)
    C.midi={start=now(),last=r.MIDI_GetRecentInputEvent(0),rate=rate and rate>0 and rate or 48000,
      notes={},pedal={},down={}}
    C.stage='recording'
  end
end
function C.stop()
  if C.stage~='recording' then return end
  if C.midi then
    pollMidi()
    local notes=C.midi.notes
    if #notes==0 then error('No MIDI notes received. Play a keyboard enabled in REAPER or use its virtual keyboard.',0) end
    local lines={}
    -- Remove lead-in while preserving the intervals and chords exactly.
    local first=notes[1].a
    for i,n in ipairs(notes) do
      local a=math.min(59999,math.max(0,math.floor((n.a-first)*1000+.5)))
      local b=math.max(a+1,math.floor(((n.b or C.seconds)-first)*1000+.5))
      lines[i]=('%d %d %d %d'):format(a,math.min(60000,b),n.pitch,n.v)
    end
    C.midi=nil
    launch('midi',table.concat(lines,'\n'))
  else
    write(C.task.dir..'stop')
  end
  C.stage='saving'
end

local function tick()
  if C.midi then
    pollMidi()
    if C.seconds>=60 then C.stop() end
    return
  end
  local task=C.task
  if not task then return end
  local dir=task.dir
  local result=read(dir..'result')
  if result then
    if result:match('^ERROR') then error(result:match('^ERROR%s+(.+)') or 'Recording failed.',0) end
    if task.action=='list' then
      local found=false
      for id,name in result:gmatch('(%d+) ([^\r\n]+)') do
        C.inputs[#C.inputs+1]={id=tonumber(id),name=name}
        if tonumber(id)==C.device and name==C.deviceName then found=true end
      end
      if not found then C.device=-1 end
      C.task=nil clean(dir)
      return
    end
    if result~='OK' then error('Unexpected recording result.',0) end
    local path=base..'Recordings\\'
    r.RecursiveCreateDirectory(path,0)
    path=path..(task.action=='mic' and 'Audio ' or 'MIDI ')..os.date('%Y-%m-%d %H%M%S ')..task.token:sub(1,6)..'.wav'
    if not os.rename(dir..'clip.wav',path) then
      C.task=nil
      error('Could not move recording. Recover clip.wav from '..dir,0)
    end
    C.task,C.open,C.stage=nil,false,nil
    clean(dir)
    return path
  end
  local t=now()
  if task.action=='mic' then
    if not task.beat or t-task.beat>.25 then
      write(dir..'live') task.beat=t
    end
    if C.stage~='saving' then
      local ms,peak=(read(dir..'meter') or ''):match('^(%d+) (%d+)')
      if ms then
        C.stage='recording'
        C.seconds=tonumber(ms)/1000
        C.peak=math.max(C.peak*.84,tonumber(peak)/10000)
      end
    end
  end
  if t-task.started>((task.action=='mic' and C.stage~='starting') and 70 or 12) then
    error('Recorder timed out. Check Python and your audio input.',0)
  end
end
function C.try(fn)
  local ok,result=pcall(fn)
  if ok then return result end
  C.cancel()
  C.open,C.err=true,tostring(result)
end
function C.update() return C.try(tick) end

local red,mint,dim=0xFF918CFF,0x78E3C4FF,0xABBBCDFF
local names={'C','C#','D','D#','E','F','F#','G','G#','A','A#','B'}
function C.draw(I,ctx,width,button,tint)
  local half=(width-8)/2
  local isMic=C.mode=='mic'
  if not C.stage then
    if button('Audio',half,isMic) then C.mode='mic' C.err=nil end
    I.SameLine(ctx)
    if button('MIDI',half,not isMic) then C.mode='midi' C.err=nil end
    isMic=C.mode=='mic'
    if isMic then
      local choice=C.inputs[1].name
      for _,input in ipairs(C.inputs) do if input.id==C.device then choice=input.name end end
      I.SetNextItemWidth(ctx,-1)
      if I.BeginCombo(ctx,'##recordInput',choice) then
        for _,input in ipairs(C.inputs) do
          if I.Selectable(ctx,input.name..'###dev'..input.id,input.id==C.device) then
            C.device,C.deviceName=input.id,input.name
          end
        end
        I.EndCombo(ctx)
      end
      tint(dim,'Hum or play into this input. Use headphones if the project is playing.')
    else
      tint(dim,'Play a MIDI input enabled in REAPER or use the virtual keyboard. No track needs to be armed.')
    end
    I.BeginDisabled(ctx,C.task~=nil)
    I.PushStyleColor(ctx,I.Col_Text,red)
    local start=button(isMic and 'Record audio' or 'Record MIDI',width-90,false)
    I.PopStyleColor(ctx)
    I.EndDisabled(ctx)
    I.SameLine(ctx)
    if button('Back',-1,false) then C.cancel() return end
    if start then C.try(C.start) end
    if not C.stage then tint(dim,'Up to 60 seconds. Saved locally as a new reference.') end
  else
    local text=C.stage=='starting' and 'Opening audio input...' or C.stage=='saving' and 'Preparing reference...'
      or ('REC    %.1f / 60 s'):format(C.seconds)
    I.TextColored(ctx,red,text)
    if C.midi then
      local k=C.midi.lastPitch
      local info=k and ('%d notes    /    %s%d'):format(#C.midi.notes,names[k%12+1],k//12-1) or 'Waiting for MIDI notes...'
      tint(mint,info)
    elseif isMic and C.stage=='recording' then
      local db=20*math.log(math.max(.0001,C.peak),10)
      I.PushStyleColor(ctx,I.Col_PlotHistogram,db>-1 and red or mint)
      I.ProgressBar(ctx,math.max(0,1+db/60),-1,8,'')
      I.PopStyleColor(ctx)
      tint(dim,db>-1 and 'Near clipping. Lower the input level.' or db< -60 and 'Very quiet. Check your input.' or ('Input peak   %.1f dB'):format(db))
    end
    I.BeginDisabled(ctx,C.stage~='recording')
    local stop=button('Stop & add',half,true)
    I.EndDisabled(ctx)
    I.SameLine(ctx)
    if button('Discard',-1,false) then C.cancel() return end
    if stop then C.try(C.stop) end
  end
  if not isMic and C.stage~='saving' then
    if button('Toggle virtual MIDI keyboard',-1,false) then
      r.Main_OnCommand(40377,0)
      return true
    end
  end
  if C.err then tint(0xFFBD86FF,C.err) end
end
return C
