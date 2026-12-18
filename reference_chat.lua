-- Per-attachment conversations, separated by exact trim.
local base=debug.getinfo(1,'S').source:match('^@(.+[\\/])')
local History=dofile(base..'history.lua')
local Prompt=dofile(base..'prompt.lua')
local Chat={}
local mint,dim,gold=0x78E3C4FF,0xABBBCDFF,0xFFD393FF
local function range(ref)
  return History.key(ref.start,ref.duration)
end
function Chat.create(E,G,A,focus)
  local C={}
  local editor,lastThread,lastFrame
  function C.thread()
    local ref=G.ref
    if not ref then return end
    ref.chats=ref.chats or {}
    local k=range(ref)
    if not ref.chats[k] then ref.chats[k]={start=ref.start,duration=ref.duration,draft='',turns={}} end
    return ref.chats[k]
  end
  function C.text()
    local chat=C.thread()
    if not chat or #chat.turns==0 then return end
    local text={}
    for i,t in ipairs(chat.turns) do
      text[i]='You\n'..t.question..'\n\nCodex\n'..t.answer
    end
    return table.concat(text,'\n\n')
  end
  function C.reset()
    C.confirm,C.jump,lastThread=false,true,nil
  end
  function C.send()
    if A.job or not G.ref or not G.data or G.start~=G.ref.start or G.length~=G.ref.duration then return end
    local chat=C.thread()
    local q=chat.draft:match('^%s*(.-)%s*$')
    if q=='' then return end
    local ok,job=pcall(E.question,G.ref,focus[A.focus][1],q,A.text(),chat.turns)
    if not ok then A.err=tostring(job) return end
    job.source,job.offset,job.duration,job.focus=G.ref,G.start,G.length,A.focus
    job.thread,job.question=chat,q
    A.job,A.err,A.page,A.setup,G.message=job,nil,4,false,nil
    C.reset()
    G.scroll=true
  end
  function C.receive(job,reply)
    if not reply:match('^OK[\r\n]') then
      error(reply:match('^ERROR%s+(.+)') or 'No answer received. Try again.',0)
    end
    local answer=reply:match('^OK[\r\n]+(.+)$')
    if not answer or not answer:find('%S') or not utf8.len(answer) then error('Invalid answer. Try again.',0) end
    if job.thread~=C.thread() then return end
    local chat=job.thread
    table.insert(chat.turns,{question=job.question,answer=answer:gsub('\r\n','\n')})
    chat.draft=''
    History.changed(G.ref)
    C.reset()
    A.page,A.setup,A.err=4,false,nil
    if G.tab~=4 then G.message='Answer ready in Codex chat.' end
  end
  function C.input(I,ctx,chat)
    if not editor then editor=Prompt.create(I,ctx,true) end
    local frame=I.GetFrameCount(ctx)
    I.PushID(ctx,'chat'..range(G.ref))
    local old=chat.draft
    chat.draft=editor(chat.draft,lastThread~=chat or lastFrame~=frame-1)
    if chat.draft~=old then History.changed(G.ref) end
    G.editing,G.hover=I.IsItemActive(ctx),I.IsItemHovered(ctx)
    I.PopID(ctx)
    lastThread,lastFrame=chat,frame
    local typed=chat.draft:find('%S')~=nil
    local over=#chat.draft>2400
    if over then I.TextColored(ctx,gold,('Shorten by %d bytes.'):format(#chat.draft-2400)) end
    return typed,over
  end
  function C.draw(I,ctx,width,button,tint,heading,copy)
    local chat=C.thread()
    local count=#chat.turns
    if count>0 then
      local _,space=I.GetContentRegionAvail(ctx)
      local height=math.max(155,math.min(space-177,360))
      I.PushStyleColor(ctx,I.Col_ChildBg,0x101923FF)
      if I.BeginChild(ctx,'##transcript',-1,height,I.ChildFlags_Borders) then
        for i,t in ipairs(chat.turns) do
          I.PushID(ctx,i)
          I.TextColored(ctx,gold,'YOU')
          I.TextWrapped(ctx,t.question)
          I.Spacing(ctx)
          I.TextColored(ctx,mint,'CODEX')
          if C.jump and i==count and not A.job then I.SetScrollHereY(ctx,0) C.jump=false end
          I.SameLine(ctx)
          if I.SmallButton(ctx,'Copy answer') then copy(t.answer) end
          I.TextWrapped(ctx,t.answer)
          I.PopID(ctx)
          if i<count or A.job then I.Separator(ctx) end
        end
        if A.job then
          I.TextColored(ctx,gold,'YOU')
          I.TextWrapped(ctx,A.job.question)
          if C.jump then I.SetScrollHereY(ctx,1) C.jump=false end
        end
        I.EndChild(ctx)
      end
      I.PopStyleColor(ctx)
    elseif A.job then
      heading('YOU')
      I.TextWrapped(ctx,A.job.question)
    else
      tint(dim,'Ask about this excerpt, a timestamp or something in the analysis.')
    end
    if A.job then
      I.ProgressBar(ctx,-I.GetTime(ctx),-1,5,'')
      if button(('Cancel question   /   %ds###stopChat'):format(math.floor(reaper.time_precise()-A.job.started)),-1,false) then
        A.cancel() A.page=4 G.message='Cancelled. Your question is still in the box.'
      end
      return
    end
    if C.confirm then
      tint(gold,'Clear this excerpt’s chat and unsent question?')
      if button('Clear chat',(width-8)/2,false) then
        chat.draft,chat.turns='',{}
        History.changed(G.ref)
        C.reset()
        A.err,G.message=nil,nil
      end
      I.SameLine(ctx)
      if button('Keep chat',-1,true) then C.confirm=false end
      return
    end
    heading(count>0 and 'FOLLOW UP' or 'YOUR QUESTION')
    local typed,over=C.input(I,ctx,chat)
    I.BeginDisabled(ctx,not typed or over)
    if button('Send',(width-8)/2,true) then C.send() end
    I.EndDisabled(ctx)
    I.SameLine(ctx)
    I.BeginDisabled(ctx,count==0 and not typed)
    if button('Clear...',-1,false) then C.confirm=true end
    I.EndDisabled(ctx)
    tint(dim,'Each send uses Codex and includes excerpt data, the current report if available and up to six recent exchanges. Chat and drafts are saved locally for this excerpt.')
  end
  return C
end
return Chat

