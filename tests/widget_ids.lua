-- Draw the overlay offline. Each test view represents one ImGui frame.
-- Compare logical IDs, including the last ### reset, scoped by window and PushID.
local I,stack,ids,view,width,frames,widgets={}, {}, {}, '', 425, 0, 0
local script='./Codex MIDI - Generate new take.lua'
local source=assert(io.open(script,'r'))
local version=assert(source:read('a'):match('@version%s+([%d.]+)'))
source:close()
local header={}
local function push(_,key)
  stack[#stack+1]=type(key)..':'..tostring(key)
end
local function pop() assert(table.remove(stack),'ID stack underflow') end
local function register(kind,label)
  local visible=label:match('^(.-)##') or label
  if regression and visible=='Harmony' then label=visible end
  local key=label:match('.*(###.*)') or label
  local id=table.concat(stack,'\0')..'\0'..key
  local desc=kind..' '..label
  if ids[id] then error(view..': duplicate ID for '..ids[id]..' and '..desc) end
  ids[id]=desc
  widgets=widgets+1
  return key
end
I.PushID,I.PopID=push,pop
for kind in ('Button SmallButton Checkbox InvisibleButton InputTextMultiline DragInt DragDouble SliderInt Selectable BeginCombo BeginChild'):gmatch('%S+') do
  I[kind]=function(ctx,label,value)
    local key=register(kind,label)
    if kind=='BeginCombo' or kind=='BeginChild' then
      push(ctx,kind..key)
      return true
    end
    return false,value
  end
end
I.EndCombo,I.EndChild=pop,pop
local function noop() end
local function zero() return 0,0 end
local function empty() return '' end
local function no() return false end
I.GetContentRegionAvail=function() return width,600 end
I.CalcTextSize=function(_,s) return #s*7,14 end
I.GetTextLineHeight=function() return 14 end
I.GetFrameCount=function() return frames end
I.GetWindowDockID,I.GetCursorScreenPos,I.GetMousePos,I.GetTime=zero,zero,zero,zero
I.CreateContext,I.GetWindowDrawList,I.CreateFunctionFromEEL=zero,zero,zero
for k in ('IsItemHovered IsItemActive IsItemActivated IsMouseReleased IsPopupOpen BeginDragDropTarget'):gmatch('%S+') do I[k]=no end
for k in ('Attach AlignTextToFramePadding BeginDisabled EndDisabled SameLine Separator Spacing Text TextColored TextWrapped SetNextItemWidth SetNextFrameWantCaptureKeyboard SetCursorScreenPos ProgressBar PushStyleColor PopStyleColor Function_SetValue Function_SetValue_String DrawList_AddLine DrawList_AddRectFilled DrawList_AddText'):gmatch('%S+') do I[k]=noop end
setmetatable(I,{__index=function(_,k)
  if k:match('^%w+_') then return 0 end
  error('Unmocked ImGui method '..k)
end})

-- Capture the registered frame without starting the REAPER event loop.
local frame
reaper={ImGui_GetBuiltinPath=empty,GetExtState=empty,SetExtState=noop,
  get_action_context=noop,atexit=noop,time_precise=zero,GetActiveTake=noop,
  defer=function(f) frame=f end}
package.loaded.imgui=function() return I end
I.TextColored=function(_,_,text)
  if #header<2 then header[#header+1]=text end
end
dofile(script)
local function state(fn,name,value)
  for i=1,100 do
    local key,old=debug.getupvalue(fn,i)
    if key==name then
      if value~=nil then debug.setupvalue(fn,i,value) end
      return old
    end
    if not key then break end
  end
  error('Missing overlay state: '..name)
end
local body=state(frame,'body')
local guide=state(body,'guide')
local engine=state(body,'E')
local recorder=state(body,'recorder')
local function draw(name)
  view,ids,frames=name..' width '..width,{},frames+1
  local before=widgets
  header={}
  body()
  assert(header[1]=='Codex MIDI' and header[2]=='v'..version,view..': missing or outdated header')
  assert(#stack==0,view..': unbalanced scope')
  assert(widgets>before,view..': no widgets')
end

local ref={path='sample.wav',mode='mix',enabled=true,influence=50,start=0,duration=2,
  wave=dofile('./waveform.lua').parse('OK 400 100 100 8080808080808080')}
local data={start=0,length=2,chords={},ideas={}}
for i=1,8 do data.chords[i]={a=0,b=1,name='C',degree='I',tones='CEG'} end
for _,name in ipairs({'Mood','Rhythm','Contour','Harmony','Texture','Dynamics'}) do
  table.insert(data.ideas,{name=name,on=true,text=name})
end
local agent=guide.agent
local settings=engine.settings
draw('empty')
settings.update({catalog=function() return {} end,
  poll=function() return 'OK\none\tlow,high,high\ntwo\tmedium,high' end})
state(body,'refs',{ref,ref})
state(body,'reference',ref)
state(body,'active',1)
state(body,'pair',{name='test',range='1',copy=true})
engine.pair=function(pair) return pair~=nil end
recorder.inputs={{name='Mic',id=-1},{name='Mic',id=1}}
for _,size in ipairs({260,425}) do
  width=size
  guide.ref=nil
  draw('references and comparison')
  ref.err='offline'
  draw('retry')
  ref.err=nil
  state(body,'job',{started=0})
  draw('generating')
  state(body,'job',false)
  recorder.open=true
  for _,mode in ipairs({'mic','midi'}) do
    recorder.mode=mode
    draw('configure '..mode)
    recorder.stage,recorder.peak,recorder.seconds='recording',.1,1
    draw('record '..mode)
    recorder.stage=nil
  end
  recorder.open=false
  guide.ref,guide.start,guide.length,guide.data,guide.page=ref,0,2,data,0
  for i,name in ipairs({'sound','harmony','prompt'}) do
    guide.tab=i
    draw(name)
  end
  guide.tab=4
  local thread=agent.chat.thread()
  thread.turns={{question='Q',answer='A'},{question='Q',answer='A'}}
  thread.reports={{moments={{a=0,b=1},{a=0,b=1}}}}
  ref.chats['100/200']={start=1,duration=2,turns={},draft='draft'}
  agent.setup=true
  draw('analysis options')
  agent.setup=false
  for i,name in ipairs({'reading','listen','use it','chat'}) do
    agent.page=i
    draw(name)
  end
  agent.chat.confirm=true
  draw('clear chat')
  agent.chat.confirm=false
  agent.job={thread=thread,started=0}
  draw('pending question')
  agent.job={focus=1,started=0}
  draw('pending analysis')
  agent.job=nil
end
print(('ID audit: %d control draws in %d views'):format(widgets,frames))
