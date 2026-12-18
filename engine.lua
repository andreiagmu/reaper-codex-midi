-- MIDI take engine. All writes happen synchronously in commit() and switch().
local r=reaper
local M={}
local dir=debug.getinfo(1,'S').source:match('^@(.+[\\/])')
M.settings=dofile(dir..'model_settings.lua')
local python=... or dofile(dir..'python_runtime.lua')
local function check(ok,msg) if not ok then error(msg,0) end return ok end
local function round(v) return math.floor(v+.5) end
local function read(fn)
  local f=io.open(fn,'rb')
  if not f then return end
  local x=f:read('a') f:close() return x
end
local function write(fn,data)
  local f=check(io.open(fn,'wb'),'Cannot write to the Codex MIDI jobs folder.')
  local ok=f:write(data) local closed=f:close()
  check(ok and closed,'Could not write the request.')
end
local function props(it,t)
  return table.concat({r.GetMediaItemInfo_Value(it,'D_POSITION'),r.GetMediaItemInfo_Value(it,'D_LENGTH'),
    r.GetMediaItemTakeInfo_Value(t,'D_STARTOFFS'),r.GetMediaItemTakeInfo_Value(t,'D_PLAYRATE'),
    r.GetMediaItemInfo_Value(it,'B_LOOPSRC'),r.CountTakes(it),r.GetTrackGUID(r.GetMediaItemTrack(it))},'|')
end
local function raw(t)
  local ok,data=r.MIDI_GetAllEvts(t,'')
  check(ok,'Could not read MIDI events.') return data
end
local function allowed(it,p)
  check(r.GetMediaItemInfo_Value(it,'C_LOCK')&1==0,'Unlock the MIDI item first.')
  check(r.GetMediaItemInfo_Value(it,'B_ALLTAKESPLAY')==0,'Turn off Play all takes for this item.')
  check(r.GetMediaTrackInfo_Value(r.GetMediaItemTrack(it),'C_LOCK')~=1,'Unlock this track first.')
  check(r.GetPlayStateEx(p)&4==0,'Stop recording before editing MIDI.')
end
function M.capture(mode)
  local p=r.EnumProjects(-1,'')
  local count=r.CountSelectedMediaItems(p)
  check(count<=1,'Select one MIDI item at a time.')
  local ed=r.MIDIEditor_GetActive()
  local et=ed and r.MIDIEditor_GetTake(ed)
  local it=r.GetSelectedMediaItem(p,0) or (et and r.GetMediaItemTake_Item(et))
  check(it and r.ValidatePtr2(p,it,'MediaItem*'),'Select a MIDI item or open it in the MIDI editor.')
  local t=r.GetActiveTake(it)
  check(t and r.TakeIsMIDI(t),'Choose an item with an active MIDI take.')
  allowed(it,p)
  local a=r.GetMediaItemInfo_Value(it,'D_POSITION')
  local b=a+r.GetMediaItemInfo_Value(it,'D_LENGTH')
  local function tick(time) return round(r.MIDI_GetPPQPosFromProjTime(t,time)) end
  local left,right=tick(a),tick(b)
  local _,cnt=r.MIDI_CountEvts(t)
  check(cnt<30000,'Split this large MIDI item into smaller phrases first.')
  local ta,tb=r.GetSet_LoopTimeRange2(p,false,false,0,0,false)
  local any=r.MIDI_EnumSelNotes(t,-1)>=0
  if mode=='Auto' or mode=='Notes' then
    check(not et or r.GetMediaItemTake_Item(et)~=it or et==t,'The editor shows an inactive take. Reopen the active take or choose Time or Item.')
  end
  if mode=='Auto' then
    if et==t and any then mode='Notes' elseif tb>ta then mode='Time' else mode='Item' end
  end
  if mode=='Notes' then check(any,'Highlight notes in this item in the MIDI editor.') end
  if mode=='Time' then
    check(tb>ta,'Drag a time selection across the timeline.')
    left,right=math.max(left,tick(ta)),math.min(right,tick(tb))
    check(right>left,'The time selection misses this item. Choose Item to use all of it.')
  end
  local events=raw(t)
  local cursor,last=1,0
  while cursor<=#events do
    local d,flags,msg
    d,flags,msg,cursor=string.unpack('i4Bs4',events,cursor)
    last=last+d
  end
  check(not (r.GetMediaItemInfo_Value(it,'B_LOOPSRC')>0 and (tick(a)<0 or tick(b)>last+1)),
    'This item repeats its source. Glue a copy into a single MIDI phrase first.')
  right=math.min(last,right)
  local target,locked={},{}
  local lo,hi=math.huge,-math.huge
  local channels={}
  for i=0,cnt-1 do
    local ok,sel,mute,s,e,c,k,v=r.MIDI_GetNote(t,i)
    check(ok,'Could not read a MIDI note.')
    local n={i=i,s=round(s),e=round(e),c=c+1,k=k,v=v,m=mute}
    -- A dangling note-on at the source end has no duration. REAPER enumerates
    -- it with end=0, then discards it on the first note edit. Leave the source
    -- alone and never include this phantom note in the prompt or the expected set.
    if n.s==last and n.e==0 then
      -- Not a playable note.
    elseif not mute and n.s>=left and n.s<right and (mode~='Time' or n.e<=right) and (mode~='Notes' or sel) then
      target[#target+1]=n channels[n.c]=true
      lo=math.min(lo,n.s) hi=math.max(hi,n.e)
    else locked[#locked+1]=n end
  end
  check(#target>0,'No whole unmuted notes here. Adjust the selection or scope.')
  check(#target<=192,'Select a smaller passage (up to 192 source notes).')
  if mode=='Notes' then left,right=lo,math.min(right,hi) end
  check(hi<=right,'A note crosses the end. Extend the range or select the notes in the editor.')
  local qa=r.MIDI_GetProjQNFromPPQPos(t,left)
  local ppq=round(r.MIDI_GetPPQPosFromProjQN(t,qa+1)-left)
  check(ppq>0 and right-left<=ppq*128,'Select a passage of at most 128 quarter notes.')
  local track=r.GetMediaItemTrack(it)
  local _,name=r.GetTrackName(track)
  local first=r.MIDI_GetProjTimeFromPPQPos(t,left)
  local finish=r.MIDI_GetProjTimeFromPPQPos(t,right)
  local num,den,bpm=r.TimeMap_GetTimeSigAtTime(p,first)
  local function bar(time) return r.format_timestr_pos(time,'',2) end
  return {p=p,it=it,t=t,track=track,name=name,mode=mode,target=target,locked=locked,channels=channels,
    data=events,state=props(it,t),left=left,right=right,len=right-left,ppq=ppq,qa=qa,
    range=bar(first)..'  -  '..bar(finish),first=first,finish=finish,
    meter=('%d/%d, %.2f BPM'):format(num,den,bpm),selected=count}
end
local function row(n,left)
  return ('%d %d %d %d %d'):format(n.s-left,n.e-n.s,n.k,n.v,n.c)
end
function M.request(x,instruction,context,reference)
  check(instruction:find('%S') and #instruction<=2400,'Enter a direction under 2,400 bytes.')
  local lines={('Meter %s. Ticks per quarter %d. Window ticks %d.'):format(x.meter,x.ppq,x.len),
    'TARGET'}
  for _,n in ipairs(x.target) do lines[#lines+1]=row(n,x.left) end
  if context then
    lines[#lines+1]='CONTEXT (same instrument, locked)'
    local limit=0
    for _,n in ipairs(x.locked) do
      if not n.m and n.s<x.right+4*x.ppq and n.e>x.left-4*x.ppq and limit<96 then
        lines[#lines+1]=row(n,x.left) limit=limit+1
      end
    end
    -- Only anonymous MIDI notes, no track names, paths, audio or plugin settings.
    local seen=0
    for i=0,math.min(63,r.CountTracks(x.p)-1) do
      local track=r.GetTrack(x.p,i)
      if track~=x.track and r.GetMediaTrackInfo_Value(track,'B_MUTE')==0 and limit<240 then
        local first=true
        for j=0,math.min(499,r.CountTrackMediaItems(track)-1) do
          local it=r.GetTrackMediaItem(track,j)
          local start=r.GetMediaItemInfo_Value(it,'D_POSITION')
          if start>=x.finish then break end
          local stop=start+r.GetMediaItemInfo_Value(it,'D_LENGTH')
          if stop>x.first and r.GetMediaItemInfo_Value(it,'B_MUTE')==0 then
            local t=r.GetActiveTake(it)
            if t and r.TakeIsMIDI(t) then
              local _,n=r.MIDI_CountEvts(t)
              for k=0,math.min(4095,n-1) do
                local ok,_,mut,s,e,c,p,v=r.MIDI_GetNote(t,k)
                if ok and e>s and not mut and c~=9 and r.MIDI_GetProjTimeFromPPQPos(t,s)>=start then
                  local a=round((r.MIDI_GetProjQNFromPPQPos(t,s)-x.qa)*x.ppq)
                  local b=round((r.MIDI_GetProjQNFromPPQPos(t,e)-x.qa)*x.ppq)
                  if a>=x.len then break end
                  if b>0 and r.MIDI_GetProjTimeFromPPQPos(t,s)<stop then
                    if first then lines[#lines+1]='CONTEXT (other instrument, locked)' first=false seen=seen+1 end
                    lines[#lines+1]=row({s=a,e=b,c=c+1,k=p,v=v},0) limit=limit+1
                  end
                end
                if limit>=240 then break end
              end
            end
          end
          if limit>=240 then break end
        end
      end
      if seen>=5 or limit>=240 then break end
    end
  end
  if reference then
    lines[#lines+1]='REFERENCE AUDIO (audio estimates in seconds or recorded MIDI in milliseconds, separate from TARGET)'
    lines[#lines+1]=reference
    lines[#lines+1]='Use these cues according to the instruction. Return only TARGET notes in ticks.'
  end
  lines[#lines+1]='Musical instruction: '..instruction
  return table.concat(lines,'\n')
end
local function startJob(x,data,analysis)
  local command=python.command()
  local token=r.genGuid():gsub('[^a-fA-F0-9]','')
  local folder=dir..'jobs\\'..token..'\\'
  r.RecursiveCreateDirectory(folder,0)
  write(folder..(analysis and 'audio.txt' or 'input.txt'),data)
  if not analysis or data:match('^interpret\n') or data:match('^question\n') then
    write(folder..'settings.txt',M.settings.model..'\n'..M.settings.effort)
  end
  local cmd=command..'"'..dir..'worker.py" '..token
  r.ExecProcess(analysis and cmd..' analyze' or cmd,-1)
  return {x=x,folder=folder,started=r.time_precise(),analysis=analysis}
end
function M.catalog()
  return startJob(nil,'catalog',true)
end
function M.launch(x,prompt,context,reference)
  return startJob(x,M.request(x,prompt,context,reference))
end
function M.analyze(path,mode,start,duration)
  return startJob(nil,table.concat({mode,tostring(start):gsub(',','.'),tostring(duration):gsub(',','.'),path},'\n'),true)
end
-- Only called by an explicit Ask Codex click. Keep the CLI timeout for this job.
function M.interpret(ref,focus)
  local job=startJob(nil,table.concat({'interpret',focus,tostring(ref.start):gsub(',','.'),
    tostring(ref.duration):gsub(',','.'),ref.path},'\n'),true)
  job.deep=true
  return job
end
-- Only the excerpt evidence and conversation go to Codex. The file path is
-- consumed by the local worker. Encode text as data, never command arguments.
local function quote(s)
  return '"'..s:gsub('[%z\1-\31\\"]',function(c)
    return ('\\u%04x'):format(c:byte())
  end)..'"'
end
function M.question(ref,focus,question,report,turns)
  check(question:find('%S') and #question<=2400,'Enter a question up to 2,400 bytes.')
  local rows,bytes={},0
  for i=#turns,math.max(1,#turns-5),-1 do
    local t=turns[i]
    local row='{"question":'..quote(t.question)..',"answer":'..quote(t.answer)..'}'
    if bytes+#row>22000 then break end
    table.insert(rows,1,row)
    bytes=bytes+#row
  end
  local payload='{"question":'..quote(question)..',"report":'..quote(report or '')..
    ',"history":['..table.concat(rows,',')..']}'
  check(#payload<48500,'Shorten the question or start a new chat.')
  local job=startJob(nil,table.concat({'question',focus,tostring(ref.start):gsub(',','.'),
    tostring(ref.duration):gsub(',','.'),ref.path,payload},'\n'),true)
  job.deep=true
  return job
end
function M.waveform(path)
  return startJob(nil,'waveform\n'..path,true)
end
function M.features(reply)
  local status,detail=reply:match('^([^\r\n]+)[\r\n]+(.+)$')
  check(status=='OK',detail or 'Invalid audio analysis.')
  local summary=detail:match('^[^\r\n]+')
  check(summary and #detail>#summary+2,'Missing audio analysis.')
  return summary,detail
end
function M.cancel(job)
  if not job then return end
  local f=job.folder
  if r.file_exists(f..'reply.txt') then os.remove(f..'reply.txt')
  elseif r.file_exists(f..'started') or r.file_exists(f..'input.txt') or r.file_exists(f..'audio.txt') then
    write(f..'cancel','') os.remove(f..'input.txt') os.remove(f..'audio.txt')
  end
  os.remove(f:sub(1,-2))
end
function M.poll(job)
  local f=job.folder
  local contents=read(f..'reply.txt')
  if contents then os.remove(f..'reply.txt') os.remove(f:sub(1,-2)) return contents end
  local elapsed=r.time_precise()-job.started
  if elapsed>(job.deep and 275 or job.analysis and 35 or 245) or (elapsed>12 and not r.file_exists(f..'started')) then
    M.cancel(job) error('The Codex worker did not respond. Check the Python installation and try again.',0)
  end
end
local function conflict(a,b)
  return a.c==b.c and a.k==b.k and a.s<b.e and b.s<a.e
end
function M.parse(x,reply)
  local lines={}
  for s in reply:gmatch('[^\r\n]+') do lines[#lines+1]=s end
  check(lines[1]=='OK',lines[2] or 'Could not read the Codex reply.')
  check(#lines>=3 and #lines<=258,'Invalid note count.')
  local new={}
  for i=3,#lines do
    local s,d,k,v,c=lines[i]:match('^(%d+) (%d+) (%d+) (%d+) (%d+)$')
    check(s,'Invalid MIDI row.')
    s,d,k,v,c=tonumber(s),tonumber(d),tonumber(k),tonumber(v),tonumber(c)
    check(d>0 and s+d<=x.len and k<=127 and v>0 and v<=127 and x.channels[c],
      'Variation went outside the selected range or channels. Try again.')
    local n={s=s+x.left,e=s+d+x.left,c=c,k=k,v=v}
    for _,other in ipairs(new) do check(not conflict(n,other),'Overlapping pitches in the reply. Try again.') end
    for _,other in ipairs(x.locked) do check(not conflict(n,other),'A generated pitch overlaps a protected note. Try a wider selection.') end
    new[#new+1]=n
  end
  local function canonical(list)
    local rows={} for _,n in ipairs(list) do rows[#rows+1]=row(n,0) end
    table.sort(rows) return table.concat(rows,';')
  end
  check(canonical(x.target)~=canonical(new),'Codex repeated the original. Try a more specific direction.')
  return new,lines[2]
end
local function here(x)
  return r.EnumProjects(-1,'')==x.p and r.ValidatePtr2(x.p,x.it,'MediaItem*') and
    r.ValidatePtr2(x.p,x.t,'MediaItem_Take*') and r.GetMediaItemTake_Item(x.t)==x.it
end
local function verify(x)
  local err='The source or selection changed. Select the original passage and generate again.'
  check(here(x) and r.GetActiveTake(x.it)==x.t,err)
  allowed(x.it,x.p)
  check(props(x.it,x.t)==x.state and raw(x.t)==x.data,err)
  local count=r.CountSelectedMediaItems(x.p)
  check(count==x.selected and (count==0 or r.IsMediaItemSelected(x.it)),err)
  if x.mode=='Time' then
    local s=M.capture('Time')
    check(s.left==x.left and s.right==x.right and s.it==x.it,err)
  end
end
local function pool(it,t)
  local ok,data=r.GetItemStateChunk(it,'',false)
  local _,guid=r.GetSetMediaItemTakeInfo_String(t,'GUID','',false)
  check(ok and guid~='','Cannot verify the MIDI source.')
  local pos=data:find('\nGUID '..guid,1,true)
  if not pos then pos=data:find('GUID '..guid,1,true) end
  local id=pos and data:match('POOLEDEVTS%s+({[^}]+})',pos)
  return check(id,'This MIDI source is not embedded. Convert it to in-project MIDI first.')
end
local function followEditor(x,previous)
  local ed=r.MIDIEditor_GetActive()
  if ed and r.MIDIEditor_GetTake(ed)==previous and r.CountSelectedMediaItems(x.p)==1 and r.IsMediaItemSelected(x.it) then
    r.Main_OnCommandEx(40153,0,x.p)
  end
end
local function checkNotes(copy,x,new)
  -- Compare a multiset, since the order of notes starting together may change.
  local expected={}
  local function add(n)
    local key=row(n,0)..(n.m and ' muted' or '')
    expected[key]=(expected[key] or 0)+1
  end
  for _,n in ipairs(x.locked) do add(n) end
  for _,n in ipairs(new) do add(n) end
  local _,cnt=r.MIDI_CountEvts(copy)
  local total=#x.locked+#new
  check(cnt==total,('REAPER kept %d notes instead of %d. The variation was cancelled.'):format(cnt,total))
  for i=0,cnt-1 do
    local ok,_,m,s,e,c,k,v=r.MIDI_GetNote(copy,i)
    check(ok,'Cannot read the new take for verification.')
    local key=row({s=round(s),e=round(e),c=c+1,k=k,v=v},0)..(m and ' muted' or '')
    check((expected[key] or 0)>0,('Unexpected pitch %d or note data at tick %d. Variation cancelled.'):format(k,round(s)))
    expected[key]=expected[key]-1
  end
end
function M.commit(x,new)
  verify(x)
  local id=pool(x.it,x.t)
  local before=r.CountTakes(x.it)
  local name='Codex MIDI - new variation'
  local prior=r.Undo_CanUndo2(x.p)
  local copy
  r.Undo_BeginBlock2(x.p)
  r.PreventUIRefresh(1)
  local ok,err=pcall(function()
    if x.selected==0 then r.SetMediaItemSelected(x.it,true) end
    r.Main_OnCommandEx(40639,0,x.p)
    copy=r.GetActiveTake(x.it)
    check(copy and copy~=x.t and r.CountTakes(x.it)==before+1,'REAPER could not create a new take.')
    if pool(x.it,copy)==id then r.Main_OnCommandEx(41613,0,x.p) end
    check(pool(x.it,copy)~=id and r.GetMediaItemTake_Source(copy)~=r.GetMediaItemTake_Source(x.t),
      'The takes share a MIDI source. Edit cancelled.')
    check(raw(copy)==x.data,'The copied MIDI does not match the source.')
    for j=#x.target,1,-1 do check(r.MIDI_DeleteNote(copy,x.target[j].i),'Could not remove a copied note.') end
    for _,n in ipairs(new) do
      check(r.MIDI_InsertNote(copy,true,false,n.s,n.e,n.c-1,n.k,n.v,true),'Could not insert a MIDI note.')
    end
    r.MIDI_Sort(copy)
    check(raw(x.t)==x.data,'The original MIDI changed during duplication. Variation cancelled.')
    checkNotes(copy,x,new)
    r.GetSetMediaItemTakeInfo_String(copy,'P_NAME','Codex   /   Variation '..before,true)
    r.UpdateItemInProject(x.it)
  end)
  if x.selected==0 then r.SetMediaItemSelected(x.it,false) end
  r.PreventUIRefresh(-1)
  r.Undo_EndBlock2(x.p,name,-1)
  if not ok then
    if r.Undo_CanUndo2(x.p)==name and (prior~=name or r.CountTakes(x.it)>before) then r.Undo_DoUndo2(x.p) end
    error(err,0)
  end
  r.UpdateArrange()
  followEditor(x,x.t)
  x.copy=copy
  return x
end
function M.pair(x)
  return x and here(x) and r.ValidatePtr2(x.p,x.copy,'MediaItem_Take*') and r.GetMediaItemTake_Item(x.copy)==x.it
    and (r.GetActiveTake(x.it)==x.t or r.GetActiveTake(x.it)==x.copy)
end
function M.switch(x,toNew)
  check(M.pair(x),'Select the original or generated take first.')
  allowed(x.it,x.p)
  local t=toNew and x.copy or x.t
  if r.GetActiveTake(x.it)==t then return end
  local previous=r.GetActiveTake(x.it)
  r.Undo_BeginBlock2(x.p)
  r.SetActiveTake(t) r.UpdateItemInProject(x.it)
  r.Undo_EndBlock2(x.p,'Codex MIDI - compare takes',-1) r.UpdateArrange()
  followEditor(x,previous)
end
return M
