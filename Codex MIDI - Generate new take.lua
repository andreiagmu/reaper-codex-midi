-- @description Codex MIDI - Generate new take
-- @version 2.7.0
local r=reaper
local base=debug.getinfo(1,'S').source:match('^@(.+[\\/])')
local python=dofile(base..'python_runtime.lua')
local E=assert(loadfile(base..'engine.lua'))(python)
local player=dofile(base..'preview.lua')
local recorder=assert(loadfile(base..'recorder.lua'))(python)
local Wave=dofile(base..'waveform.lua')
local State=dofile(base..'project_state.lua')
local References=dofile(base..'references.lua')
local guide=dofile(base..'listening.lua').create(E,Wave,player)
local audio=References.create(E,Wave,player)
local title='Codex MIDI'
local version='v2.7.0'
if not r.ImGui_GetBuiltinPath then r.MB('ReaImGui 0.10 is required.',title,0) return end
package.path=r.ImGui_GetBuiltinPath()..'/?.lua;'..package.path
local I=require 'imgui' '0.10'
local ctx=I.CreateContext(title)
local input=dofile(base..'prompt.lua').create(I,ctx)
local section='Codex MIDI assistant'
local key='heartbeat'
local function now() return r.time_precise() end
local previous=tonumber(r.GetExtState(section,key))
if previous and math.abs(now()-previous)<1.0 then
  r.SetExtState(section,'focus','yes',false)
  return
end
local _,_,sec,cmd=r.get_action_context()
local mode,prompt,context='Auto','',true
local job,pair,status,warning,dock,target,problem
local reference,refs,active=nil,{},0
local project,comparison,resetInput,saveWarning
local pausedJobs={}
local serial=0
-- Restore the chosen docker after a script reload. Docker 2 is the user's
-- right-hand side panel. Reserve 0 for an explicitly floating window.
local lastDock=tonumber(r.GetExtState(section,'lastDock')) or -2
dock=tonumber(r.GetExtState(section,'placement')) or lastDock
local placement=dock
local refresh=0
local audition
local function same(a,b) return math.abs(a-b)<0.000001 end
local function range(p,loop)
  return r.GetSet_LoopTimeRange2(p,false,loop,0,0,false)
end
local function setRange(p,loop,a,b)
  r.GetSet_LoopTimeRange2(p,true,loop,a,b,false)
end
local function projectExists(p)
  local i=0
  while true do
    local tab=r.EnumProjects(i,'')
    if not tab then return false end
    if tab==p then return true end
    i=i+1
  end
end
local function finishLoop()
  local l=audition
  if not l then return end
  audition=nil
  local p=l.p
  if not projectExists(p) then return end
  local state=r.GetPlayStateEx(p)
  if state&4~=0 then return end
  local a,b=range(p,true)
  local s,e=range(p,false)
  local cursor=r.GetCursorPositionEx(p)
  if l.started and state&3~=0 then r.OnStopButtonEx(p) end
  -- Do not overwrite a new loop or time selection drawn during playback.
  if same(a,l.a) and same(b,l.b) then
    setRange(p,true,l.oldA,l.oldB)
    if same(s,l.s) and same(e,l.e) and (not same(s,l.oldS) or not same(e,l.oldE)) then
      setRange(p,false,l.oldS,l.oldE)
    end
  end
  if r.GetSetRepeatEx(p,-1)==1 then r.GetSetRepeatEx(p,l.repeatMode) end
  if same(cursor,l.a) then r.SetEditCurPos2(p,l.cursor,false,false) end
  r.UpdateArrange()
  refresh=0
end
local function startLoop(x)
  local fresh=E.capture(mode)
  if fresh.t~=x.t or fresh.mode~=x.mode or not same(x.first,fresh.first) or not same(x.finish,fresh.finish) then
    refresh=0 error('Selection changed. Check the preview and click Loop again.',0)
  end
  local p=fresh.p
  local state=r.GetPlayStateEx(p)
  if state&4~=0 then error('Stop recording before looping.',0) end
  local l={p=p,it=fresh.it,oldA=0,oldB=0,cursor=r.GetCursorPositionEx(p),
    repeatMode=r.GetSetRepeatEx(p,-1),started=state&1==0,range=fresh.range}
  l.oldA,l.oldB=range(p,true)
  l.oldS,l.oldE=range(p,false)
  l.a,l.b=fresh.first,fresh.finish
  l.s,l.e=l.oldS,l.oldE
  audition=l
  local ok,err=pcall(function()
    setRange(p,true,l.a,l.b)
    l.a,l.b=range(p,true)
    l.s,l.e=range(p,false)
    if l.b<=l.a or not same(l.a,fresh.first) or not same(l.b,fresh.finish) then
      error('REAPER could not set this loop. Check your loop lock settings.',0)
    end
    r.GetSetRepeatEx(p,1)
    r.SetEditCurPos2(p,l.a,false,true)
    if l.started then r.OnPlayButtonEx(p) end
    r.UpdateArrange()
  end)
  if not ok then finishLoop() error(err,0) end
end
local initial=true
-- Recover the comparison on a panel restart only if the two roles are unambiguous.
local function resumeComparison(x)
  if r.CountTakes(x.it)~=2 then return end
  local a,b=r.GetTake(x.it,0),r.GetTake(x.it,1)
  if not a or not b or not r.TakeIsMIDI(a) or not r.TakeIsMIDI(b) then return end
  if r.GetTakeName(b)~='Codex   /   Variation 1' then return end
  return {p=x.p,it=x.it,t=a,copy=b,name=x.name,range='Selected item'}
end
local function toggle(v)
  if cmd and cmd>0 and (sec==0 or sec==32060) then
    r.SetToggleCommandState(sec,cmd,v) r.RefreshToolbar2(sec,cmd)
  end
end
local function report(msg,bad)
  status=msg warning=bad
end
local function selectRef(i)
  guide.close()
  player.stop()
  if reference and reference.wave then reference.wave.drag=nil end
  active,reference=i,refs[i]
  if reference then player.setVolume(reference.volume) end
end
local function removeRef()
  audio.cancel(reference)
  table.remove(refs,active)
  selectRef(math.min(active,#refs))
  status=nil
end
local function attach(paths,replace,recorded)
  if #paths==0 then return end
  if replace and reference then
    local old=reference
    audio.cancel(old)
    local ref={path=paths[1],mode=old.mode,volume=old.volume,enabled=old.enabled,influence=old.influence,
      start=old.err and old.start or 0,duration=old.err and old.duration or 20}
    if old.err then
      local z=old.wave or old
      ref.zoomA,ref.zoomB=z.zoomA,z.zoomB
    end
    if old.path==ref.path or not r.file_exists(old.path) then
      ref.chats=old.chats
    end
    refs[active]=ref
    selectRef(active)
    audio.prepare(ref)
  else
    if #refs+#paths>State.limit then
      report(('Up to %d references. Choose fewer files or remove one first.'):format(State.limit),true)
      return
    end
    local first=#refs+1
    for _,path in ipairs(paths) do
      local ref={path=path,mode=recorded and 'melody' or 'mix',start=0,duration=recorded and 60 or 20,volume=player.volume,enabled=true,influence=50}
      refs[#refs+1]=ref
      audio.prepare(ref)
    end
    selectRef(first)
  end
  status=nil
end

local function snapshot(full)
  return State.encode(project.key,{mode=mode,prompt=prompt,context=context,
    refs=refs,active=active,volume=player.volume,comparison=comparison,model=E.settings.model,effort=E.settings.effort},not full)
end
local function persist(force)
  if not project then return end
  local data=snapshot()
  if data~=project.last then
    project.last=data
    project.due=now()+.4
  end
  if project.due and (force or now()>=project.due) then
    if State.save(project.key,snapshot(true)) then
      project.due=nil saveWarning=nil
    else
      project.due=now()+5 saveWarning='Cannot save local settings. Check the Codex MIDI folder.'
    end
  end
end
local function closeRefs()
  guide.close()
  recorder.cancel()
  player.stop()
  for _,ref in ipairs(refs) do audio.cancel(ref) end
end
local function syncProject()
  local p,id,master=State.identity()
  if project and project.p==p and project.master==master then
    if project.key~=id then
      -- Save As while the panel is open starts an independent draft.
      persist(true)
      project.key=id project.last=nil
      persist(true)
    end
    return
  end
  if project then
    persist(true)
    closeRefs()
    finishLoop()
    if job then pausedJobs[project.p]={job=job,master=project.master} job=nil end
  end
  for tab,entry in pairs(pausedJobs) do
    if not projectExists(tab) or (tab==p and master~=entry.master) then
      pcall(E.cancel,entry.job) pausedJobs[tab]=nil
    end
  end
  if pausedJobs[p] then job=pausedJobs[p].job pausedJobs[p]=nil end
  local state,err=State.load(id)
  project={p=p,key=id,master=master}
  serial=serial+1
  resetInput=true
  E.settings.select(state.model,state.effort)
  mode,prompt,context=state.mode,state.prompt,state.context
  refs,reference=state.refs,nil
  player.setVolume(state.volume)
  selectRef(state.active)
  for _,ref in ipairs(refs) do audio.prepare(ref) end
  comparison=state.comparison
  pair=State.restorePair(p,comparison)
  target,problem,refresh=nil,nil,0
  initial=not pair
  saveWarning=err
  status,warning=nil,false
  if pair and comparison.description~='' then report(comparison.description,false) end
  project.last=snapshot()
end
toggle(1)
r.atexit(function()
  if E.settings.job then pcall(E.cancel,E.settings.job) end
  pcall(persist,true)
  closeRefs()
  pcall(finishLoop)
  toggle(0) r.DeleteExtState(section,key,false)
  if job then pcall(E.cancel,job) end
  for _,entry in pairs(pausedJobs) do pcall(E.cancel,entry.job) end
end)

local function update()
  syncProject()
  E.settings.update(E)
  if recorder.open then
    local path=recorder.update()
    if path then
      attach({path},false,true)
      report(('Recorded Ref %d. Preview it or trim the waveform.'):format(active),false)
    end
  end
  player.update()
  audio.update(refs,reference)
  guide.update()
  if audition then
    local p=audition.p
    if r.EnumProjects(-1,'')~=p or not r.ValidatePtr2(p,audition.it,'MediaItem*') then
      finishLoop()
    elseif r.GetPlayStateEx(p)&4~=0 then
      audition=nil
    else
      local a,b=range(p,true)
      if not same(a,audition.a) or not same(b,audition.b) or r.GetSetRepeatEx(p,-1)~=1 then
        -- Manual changes to REAPER's own loop controls take priority.
        audition.started=false
        finishLoop()
      end
    end
  end
  if job then
    local answer=E.poll(job)
    if answer then
      local new,desc=E.parse(job.x,answer)
      pair=E.commit(job.x,new)
      comparison=State.pairIDs(pair,desc)
      report(desc,false) job=nil refresh=0
    end
  end
  if not job and now()>=refresh then
    local ok,val=pcall(E.capture,mode)
    target,problem=nil,nil
    if ok then target=val else problem=tostring(val) end
    if initial and target then
      pair=resumeComparison(target)
      if pair then comparison=State.pairIDs(pair,'') end
    end
    initial=false
    refresh=now()+.32
  end
end
local mint=0x78E3C4FF
local dim=0xABBBCDFF
local snow=0xF1F5F9FF
local function tint(color,txt)
  I.PushStyleColor(ctx,I.Col_Text,color)
  I.TextWrapped(ctx,txt)
  I.PopStyleColor(ctx)
end
local function button(label,w,on)
  if on then
    I.PushStyleColor(ctx,I.Col_Button,0x326C65FF)
    I.PushStyleColor(ctx,I.Col_ButtonHovered,0x408479FF)
  end
  local click=I.Button(ctx,label,w,reference and 25 or 28)
  if on then I.PopStyleColor(ctx,2) end
  return click
end
local function preview(x)
  local w=math.max(95,(I.GetContentRegionAvail(ctx)))
  local px,py=I.GetCursorScreenPos(ctx)
  local h=reference and 40 or 70
  local dl=I.GetWindowDrawList(ctx)
  I.DrawList_AddRectFilled(dl,px,py,px+w,py+h,0x101923FF,6)
  local lo,hi=127,0
  for _,n in ipairs(x.target) do lo=math.min(lo,n.k) hi=math.max(hi,n.k) end
  if hi-lo<10 then local pad=(10-hi+lo)/2 lo=lo-pad hi=hi+pad end
  local step=math.max(1,math.ceil(18*x.len/w/x.ppq))
  for i=0,x.len-1,x.ppq*step do
    local at=px+6+(w-12)*i/x.len
    I.DrawList_AddLine(dl,at,py+6,at,py+h-6,0x2D4053FF,1)
  end
  for _,n in ipairs(x.target) do
    local a=px+6+(w-12)*(n.s-x.left)/x.len
    local b=px+6+(w-12)*(n.e-x.left)/x.len
    local y=py+8+(h-20)*(hi-n.k)/(hi-lo)
    I.DrawList_AddRectFilled(dl,a,y,math.max(a+2,b-1),y+4,mint,1.5)
  end
  I.Dummy(ctx,w,h)
end
local function guard(fn)
  local ok,err=pcall(fn)
  if not ok then
    if job then pcall(E.cancel,job) job=nil end
    report(tostring(err),true) refresh=0
  end
end
local function browse(replace)
  player.stop()
  local ok,path
  local label=replace and 'Replace reference audio' or 'Choose reference audio'
  if r.JS_Dialog_BrowseForOpenFiles then
    local filters='Audio files\0*.wav;*.wave;*.mp3;*.flac;*.m4a;*.ogg;*.aif;*.aiff;*.opus;*.aac;*.wma;*.wv\0All files\0*.*\0\0'
    ok,path=r.JS_Dialog_BrowseForOpenFiles(label,'','',filters,not replace)
  else
    ok,path=r.GetUserFileNameForRead('',label,'')
  end
  if ok and ok~=0 and path and path~='' then attach(References.files(path),replace) end
end
local function dropFiles()
  if not job and I.BeginDragDropTarget(ctx) then
    local accepted,count=I.AcceptDragDropPayloadFiles(ctx)
    local paths={}
    if accepted then
      for i=0,count-1 do
        local ok,path=I.GetDragDropPayloadFile(ctx,i)
        if ok then paths[#paths+1]=path end
      end
    end
    I.EndDragDropTarget(ctx)
    if #paths>0 and #refs<State.limit then guard(function() attach(paths,false) end) end
  end
end
local function audioControls(width)
  if recorder.open then
    local keepFocus=recorder.draw(I,ctx,width,button,tint)
    return false,keepFocus or I.IsPopupOpen(ctx,'',I.PopupFlags_AnyPopupId | I.PopupFlags_AnyPopupLevel)
  end
  local addWidth=(width-8)/2
  I.BeginDisabled(ctx,#refs>=State.limit)
  local choose=button(reference and '+ Add audio...' or (width>=325 and 'Add reference audio...' or 'Add audio...'),addWidth,false)
  if I.IsItemHovered(ctx) then I.SetTooltip(ctx,'Choose or drop audio files. Up to eight references.') end
  if #refs<State.limit then dropFiles() end
  if choose then guard(function() browse(false) end) end
  I.SameLine(ctx)
  I.PushStyleColor(ctx,I.Col_Text,0xFFAAA4FF)
  local record=button('Record...',-1,false)
  I.PopStyleColor(ctx)
  if I.IsItemHovered(ctx) then I.SetTooltip(ctx,'Record a microphone, audio input or live MIDI performance as a new reference.') end
  I.EndDisabled(ctx)
  if record and #refs<State.limit then
    player.stop()
    status=nil
    recorder.try(recorder.show)
    return false,false
  end
  if not reference then return false,false end
  if #refs>1 then
    local w=(width-4*(#refs-1))/#refs
    for i,item in ipairs(refs) do
      if i>1 then I.SameLine(ctx,0,4) end
      local used=References.used(item)
      local strength=item.enabled==false and 'Off' or (item.influence..'%')
      local suffix=not used and '–' or item.err and '!' or (not item.detail and '…' or '')
      local label=(w>=58 and 'Ref ' or '')..i
      if w>=96 then label=label..'   '..strength..(used and suffix or '')
      else label=label..suffix end
      if not used or item.err then I.PushStyleColor(ctx,I.Col_Text,used and 0xFFBD86FF or dim) end
      if button(label..'###ref'..i,w,active==i) and active~=i then selectRef(i) end
      if not used or item.err then I.PopStyleColor(ctx) end
      if I.IsItemHovered(ctx) then
        I.SetTooltip(ctx,('Ref %d   /   %s\n%s\n%s\n%s'):format(
          i,item.mode=='mix' and 'Mix / style' or 'Melody / hum',
          item.path:match('[^\\/]+$'),used and ('Influence  '..strength) or 'Excluded from generation',
          item.err or item.summary or (used and 'Loading...' or 'Preview only')))
      end
    end
  end
  local ref=reference
  local w=width-83
  local name=(ref.path:match('[^\\/]+$') or ref.path):gsub('#','＃')
  local label=name
  while #label>0 and I.CalcTextSize(ctx,label..'...')>w-18 do
    label=label:sub(1,utf8.offset(label,-1)-1)
  end
  if #label<#name then label=label..'...' end
  local replace=button(label..'###audio',w,false)
  if I.IsItemHovered(ctx) then
    I.SetTooltip(ctx,ref.path..'\nClick to replace this file. Drop more files to add them.')
  end
  dropFiles()
  if replace then guard(function() browse(true) end) end
  I.SameLine(ctx)
  if button('Remove',-1,false) then removeRef() end
  if reference~=ref then return false,false end
  local half=(width-8)/2
  local midi=ref.path:match('[\\/]MIDI %d%d%d%d%-%d%d%-%d%d %d+ %x+%.wav$')
  for i,opt in ipairs({{'mix','Mix / style','Estimate pulse, harmonic color, attacks and dynamics.'},
                        {'melody',midi and 'Played notes' or 'Melody / hum','Trace a single voice or instrument. MIDI recordings use the played notes, including chords.'}}) do
    if i==2 then I.SameLine(ctx) end
    if button(opt[2],half,ref.mode==opt[1]) and ref.mode~=opt[1] then
      ref.mode=opt[1] audio.invalidate(ref)
    end
    if I.IsItemHovered(ctx) then I.SetTooltip(ctx,opt[3]) end
  end
  local active,hover=false,false
  local toggled,on=I.Checkbox(ctx,'Enabled##refEnabled',ref.enabled)
  if toggled then audio.configure(ref,on,ref.influence) end
  if I.IsItemHovered(ctx) then
    I.SetTooltip(ctx,'Use this reference for generation. Turning it off keeps the clip and its settings.')
  end
  I.SameLine(ctx)
  I.BeginDisabled(ctx,not ref.enabled)
  I.AlignTextToFramePadding(ctx)
  I.Text(ctx,'Influence')
  I.SameLine(ctx)
  I.SetNextItemWidth(ctx,-(I.CalcTextSize(ctx,'100%')+10))
  local adjusted,amount=I.SliderInt(ctx,'##refInfluence',ref.influence,0,100,
    '',I.SliderFlags_AlwaysClamp)
  if adjusted then audio.configure(ref,ref.enabled,amount) end
  active=I.IsItemActive(ctx)
  hover=I.IsItemHovered(ctx)
  if hover then
    I.SetTooltip(ctx,'0% excludes this clip. 50% balances it with the MIDI. 100% makes it a primary guide.\nCtrl+click to type a value. Preview volume is separate.')
  end
  I.SameLine(ctx)
  I.TextColored(ctx,ref.influence>0 and mint or dim,ref.influence..'%')
  I.EndDisabled(ctx)
  if ref.wave then
    Wave.draw(I,ctx,ref,width,player,audio.change,job~=nil)
  elseif ref.waveError then
    tint(0xFFBD86FF,ref.waveError)
  elseif not ref.err then
    tint(dim,'Building waveform locally...')
  end
  local function seconds(key,caption,lo,hi)
    I.SetNextItemWidth(ctx,half)
    local changed,value=I.DragDouble(ctx,'##audio'..key,ref[key],.02,lo,hi,caption..'  %.2f s',I.SliderFlags_AlwaysClamp)
    if changed then
      audio.change(ref,key=='start' and value or ref.start,key=='duration' and value or ref.duration)
    end
    active=active or I.IsItemActive(ctx)
    if I.IsItemHovered(ctx) then
      hover=true
      I.SetTooltip(ctx,'Drag or Ctrl+click to type seconds. Up to 60 seconds per excerpt.')
    end
  end
  local total=ref.wave and ref.wave.total/100 or 86460
  seconds('start','Start',0,math.min(86400,total-.25))
  I.SameLine(ctx)
  seconds('duration','Length',.25,math.min(60,total-ref.start))
  local playing=player.handle~=nil
  local text=playing and ('Stop preview   %.2f / %.2f s'):format(player.position,player.length)
    or 'Preview reference'
  if button(text..'###previewReference',width-94,playing) then
    ref.previewError=nil
    if playing then player.stop()
    else
      local ok,err=pcall(player.play,ref)
      if not ok then ref.previewError=tostring(err) end
    end
  end
  if player.handle then
    local x,y=I.GetItemRectMin(ctx)
    local right,bottom=I.GetItemRectMax(ctx)
    local progress=math.min(1,player.position/player.length)
    I.DrawList_AddRectFilled(I.GetWindowDrawList(ctx),x+3,bottom-3,x+3+(right-x-6)*progress,bottom-1,mint,1)
  end
  if I.IsItemHovered(ctx) then I.SetTooltip(ctx,'Play just this excerpt once. Project playback is independent.') end
  I.SameLine(ctx)
  I.SetNextItemWidth(ctx,-1)
  local modified,value=I.DragInt(ctx,'##previewVolume',player.volume,1,0,100,'Vol  %d%%',I.SliderFlags_AlwaysClamp)
  if modified then ref.volume=value player.setVolume(value) end
  active=active or I.IsItemActive(ctx)
  if I.IsItemHovered(ctx) then
    hover=true
    I.SetTooltip(ctx,'Drag to change reference volume only.')
  end
  if button('Analyze reference',-1,false) then guide.show(ref) end
  if I.IsItemHovered(ctx) then
    I.SetTooltip(ctx,'Open the local guide. The Codex tab offers optional deeper analysis using your Codex account.')
  end
  if ref.previewError then tint(0xFFBD86FF,ref.previewError) end
  if not References.used(ref) then
    tint(dim,ref.err and 'File unavailable. Excluded from generation.' or 'Excluded from generation. Preview is still available.')
  elseif ref.err then
    if I.SmallButton(ctx,'Retry') then audio.prepare(ref) end
    I.SameLine(ctx)
    tint(0xFFBD86FF,ref.err or 'Analyzing...')
  else
    tint(ref.summary and mint or dim,ref.summary or 'Analyzing audio locally...')
  end
  return active,hover
end
local function body()
  -- A hidden or newly created docker can briefly report zero available width.
  local width=math.max(240,(I.GetContentRegionAvail(ctx)))
  I.AlignTextToFramePadding(ctx)
  I.TextColored(ctx,mint,title)
  I.SameLine(ctx,0,6)
  I.TextColored(ctx,dim,version)
  if guide.ref then
    I.Separator(ctx)
    if saveWarning then tint(0xFFBD86FF,saveWarning) end
    guide.editing,guide.hover=false,false
    I.PushID(ctx,'guideRef'..active)
    guide.draw(I,ctx,width,button,tint,audio.change,active,function(idea)
      local nextText=prompt:find('%S') and (prompt..'\n'..idea) or idea
      if #nextText>2400 then return 'Too long for the prompt. Choose fewer ideas or copy them.' end
      prompt,resetInput=nextText,true
      report('Added to your prompt. Edit the wording before generating.',false)
    end)
    I.PopID(ctx)
    if not guide.editing then I.SetNextFrameWantCaptureKeyboard(ctx,false) end
    return not guide.editing and not guide.hover and I.IsMouseReleased(ctx,0) and I.IsWindowHovered(ctx) and I.IsWindowFocused(ctx)
  end
  -- Leave room for the dock button when the panel is narrow or fonts are large.
  local headerWidth=I.CalcTextSize(ctx,title)+6+I.CalcTextSize(ctx,version)
  if project and not saveWarning and headerWidth+I.CalcTextSize(ctx,'Local autosave')+80<width then
    I.SameLine(ctx)
    I.TextColored(ctx,dim,project.due and 'Saving...' or 'Local autosave')
    if I.IsItemHovered(ctx) then
      I.SetTooltip(ctx,'Prompts, reports, chats, file paths and settings are kept on this computer for this project.')
    end
  end
  if width>200 then
    I.SameLine(ctx,width-55)
    local id=I.GetWindowDockID(ctx)
    local floating=id==0
    if id<0 and id~=lastDock then
      lastDock=id
      r.SetExtState(section,'lastDock',tostring(id),true)
    end
    if placement~=id and id<=0 then
      placement=id
      r.SetExtState(section,'placement',tostring(id),true)
    end
    if I.SmallButton(ctx,floating and 'Dock' or 'Float') then dock=floating and lastDock or 0 end
  end
  local picking=E.settings.draw(I,ctx,width,job~=nil)
  I.BeginDisabled(ctx,job~=nil)
  for i,label in ipairs({'Auto','Notes','Time','Item'}) do
    if i>1 then I.SameLine(ctx) end
    if button(label,math.max(46,(width-24)/4),mode==label) then mode=label refresh=0 status=nil end
    if I.IsItemHovered(ctx) then
      I.SetTooltip(ctx,({'Editor notes first, then time selection, then whole item.',
      'Highlighted notes in one active take.','Whole notes inside the time selection.','All audible notes in the item.'})[i])
    end
  end
  I.EndDisabled(ctx)
  local x=job and job.x or target
  if x then
    tint(snow,x.name..'    /    '..x.mode..'    /    '..#x.target..' notes')
    preview(x)
    tint(dim,x.range..'    /    '..x.meter)
  else
    tint(dim,problem or 'Select one MIDI item.')
  end
  I.BeginDisabled(ctx,not audition and (job~=nil or not x))
  local label=audition and ('End loop    /    '..audition.range) or 'Loop selection'
  if button(label,-1,audition~=nil) then
    guard(function() if audition then finishLoop() else startLoop(x) end end)
  end
  if I.IsItemHovered(ctx) then
    I.SetTooltip(ctx,'Repeat this range across takes. End loop restores your previous loop settings.')
  end
  I.EndDisabled(ctx)
  if not reference then I.Spacing(ctx) end
  I.Text(ctx,#refs>1 and 'What should change? Mention Ref 1, Ref 2, ...' or 'What should change?')
  I.BeginDisabled(ctx,job~=nil)
  prompt=input(prompt,resetInput)
  resetInput=false
  local editing=I.IsItemActive(ctx)
  local overPrompt=I.IsItemHovered(ctx) and not job
  local _
  if prompt=='' and not reference then tint(dim,'Try “Keep the rhythm and make the ending more wistful.”') end
  local adjusting,overTime=audioControls(width)
  editing=editing or adjusting
  overPrompt=overPrompt or overTime
  _,context=I.Checkbox(ctx,'Include nearby MIDI for context',context)
  I.EndDisabled(ctx)
  if job then
    I.ProgressBar(ctx,-I.GetTime(ctx),-1,6,'')
    if I.Button(ctx,('Cancel generation  /  %ds###cancelGeneration'):format(math.floor(now()-job.started)),-1,33) then
      guard(function() E.cancel(job) job=nil report('Cancelled. No take added.',false) end)
    end
  else
    local count,pending=References.status(refs)
    local enabled=not recorder.open and target~=nil and prompt:find('%S')~=nil and not pending
    I.BeginDisabled(ctx,not enabled)
    I.PushStyleColor(ctx,I.Col_Button,mint)
    I.PushStyleColor(ctx,I.Col_ButtonHovered,0x9CF2D7FF)
    I.PushStyleColor(ctx,I.Col_ButtonActive,0x52C3ABFF)
    I.PushStyleColor(ctx,I.Col_Text,0x0B2826FF)
    local label='Generate new take'
    if recorder.open then label='Finish recording first'
    elseif #refs>0 then
      if pending then
        label=(refs[pending].err and 'Check Ref ' or 'Analyzing Ref ')..pending
      elseif count==0 then label=label..'   /   No references'
      elseif #refs>1 then label=label..('   /   %d of %d refs'):format(count,#refs) end
    end
    local hit=I.Button(ctx,label,-1,35)
    I.PopStyleColor(ctx,4)
    I.EndDisabled(ctx)
    if hit and enabled then
      guard(function()
        local fresh=E.capture(mode)
        if fresh.t~=target.t or fresh.data~=target.data or fresh.left~=target.left or fresh.right~=target.right
          or fresh.mode~=target.mode then error('Selection updated. Check the preview and generate again.',0) end
        player.stop()
        for _,item in ipairs(refs) do
          if References.used(item) and not r.file_exists(item.path) then audio.prepare(item) end
        end
        local details,missing=References.combine(refs)
        if missing then error('Check Ref '..missing..' before generating.',0) end
        job=E.launch(fresh,prompt,context,details) status=nil
      end)
    end
  end
  if not job and E.pair(pair) then
    I.Separator(ctx)
    tint(dim,'COMPARE   /   '..pair.name..'   /   '..pair.range)
    local w=(width-8)/2
    local b=r.GetActiveTake(pair.it)==pair.copy
    if button('A   Original',w,not b) then guard(function() E.switch(pair,false) refresh=0 end) end
    I.SameLine(ctx)
    if button('B   Variation',w,b) then guard(function() E.switch(pair,true) refresh=0 end) end
  end
  if status then tint(warning and 0xFFBD86FF or mint,status) end
  if saveWarning then tint(0xFFBD86FF,saveWarning) end
  if recorder.open then tint(dim,'Closing the panel or switching projects discards unfinished recordings.')
  elseif job then tint(dim,'Keep this take and selection unchanged. You can play the project while you wait.')
  elseif References.status(refs)>0 then tint(dim,'Codex receives your prompt, MIDI and enabled reference analyses. Audio stays local.')
  else tint(dim,'Sends your prompt and MIDI to Codex. Audio stays local. The original take is kept.') end
  -- Let REAPER resolve the user's shortcuts. Do not simulate transport keys.
  if not editing and not (recorder.open and overPrompt) then I.SetNextFrameWantCaptureKeyboard(ctx,false) end
  return not picking and not editing and not overPrompt and I.IsMouseReleased(ctx,0)
    and I.IsWindowHovered(ctx) and I.IsWindowFocused(ctx)
end
local function focusArrange()
  if not (r.JS_Window_FindChildByID and r.JS_Window_SetFocus) then return end
  local arrange=r.JS_Window_FindChildByID(r.GetMainHwnd(),1000)
  if arrange then r.JS_Window_SetFocus(arrange) end
end
local function frame()
  r.SetExtState(section,key,tostring(now()),false)
  guard(update)
  if r.GetExtState(section,'focus')=='yes' then I.SetNextWindowFocus(ctx) r.DeleteExtState(section,'focus',false) end
  if dock then I.SetNextWindowDockID(ctx,dock) dock=nil end
  local cx,cy=I.Viewport_GetCenter(I.GetMainViewport(ctx))
  if cx<1 or cy<1 then cx,cy=620,410 end
  if placement==0 then I.SetNextWindowPos(ctx,cx,cy,I.Cond_Appearing,0.5,0.5) end
  I.SetNextWindowSize(ctx,425,565,I.Cond_FirstUseEver)
  I.SetNextWindowSizeConstraints(ctx,300,290,2000,2000)
  I.PushStyleVar(ctx,I.StyleVar_WindowPadding,16,reference and 10 or 14)
  I.PushStyleVar(ctx,I.StyleVar_FramePadding,8,reference and 4 or 6)
  I.PushStyleVar(ctx,I.StyleVar_FrameRounding,5)
  I.PushStyleVar(ctx,I.StyleVar_ItemSpacing,8,#refs>1 and 3 or reference and 4 or 7)
  local colors={{I.Col_WindowBg,0x19232FFF},{I.Col_FrameBg,0x101923FF},{I.Col_Text,snow},
    {I.Col_Button,0x2C3E51FF},{I.Col_ButtonHovered,0x405971FF},{I.Col_ButtonActive,0x357B74FF},
    {I.Col_CheckMark,mint},{I.Col_TitleBgActive,0x243747FF},{I.Col_PlotHistogram,mint},
    {I.Col_SliderGrab,mint},{I.Col_SliderGrabActive,0xB4FFEAFF}}
  for _,v in ipairs(colors) do I.PushStyleColor(ctx,v[1],v[2]) end
  local visible,open=I.Begin(ctx,title,true,I.WindowFlags_NoCollapse | I.WindowFlags_NoNavInputs)
  local handoff
  if visible then
    I.PushID(ctx,'project'..serial)
    handoff=body()
    I.PopID(ctx)
    I.End(ctx)
  end
  if project then persist(false) end
  I.PopStyleColor(ctx,#colors) I.PopStyleVar(ctx,4)
  if handoff then focusArrange() end
  if open then r.defer(frame) end
end
r.defer(frame)
