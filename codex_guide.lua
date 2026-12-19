-- Explicit, user-triggered interpretation, isolated from the local report and MIDI generation.
local base=debug.getinfo(1,'S').source:match('^@(.+[\\/])')
local History=dofile(base..'history.lua')
local Chat=dofile(base..'reference_chat.lua')
local C={}
local mint,dim,gold=0x78E3C4FF,0xABBBCDFF,0xFFD393FF
local focus={{'overview','Full picture'},{'feeling','Mood & color'},
             {'harmony','Harmony'},{'melody','Melody & groove'}}
local sections={{'character','CHARACTER'},{'writing','PHRASE & RHYTHM'},
                {'harmony','HARMONY'},{'texture','TEXTURE & SPACE'},
                {'experiment','TRY IN REAPER'},{'prompt','PROMPT IDEA'}}
local function parse(reply,duration)
  if not reply:match('^OK[\r\n]') then
    error(reply:match('^ERROR%s+(.+)') or 'Could not read the Codex response.',0)
  end
  local report={moments={}}
  for line in reply:gmatch('[^\r\n]+') do
    local key,value=line:match('^(%a+)\t(.+)$')
    if key=='moment' then
      local a,b,cue=value:match('^(%d+)\t(%d+)\t(.+)$')
      if a and tonumber(a)<tonumber(b) and b/1000<=duration+.001 then
        table.insert(report.moments,{a=a/1000,b=math.min(duration,b/1000),cue=cue})
      end
    elseif key and key~='moments' then report[key]=value end
  end
  for _,s in ipairs(sections) do
    if not report[s[1]] then error('Incomplete Codex response. Try another excerpt.',0) end
  end
  return report
end

function C.create(E,G,player)
  local A={focus=1,page=1}
  local chat=Chat.create(E,G,A,focus)
  A.chat=chat
  local function cache()
    local t=chat.thread()
    return t and t.reports
  end
  function A.result()
    local saved=cache()
    return saved and saved[A.focus]
  end
  function A.cancel()
    chat.reset()
    if A.job then pcall(E.cancel,A.job) end
    A.job,A.err,A.page,A.setup=nil,nil,1,false
  end
  function A.restore()
    local saved=cache()
    A.focus=saved and saved.last or 1
    local current=chat.thread()
    if #current.turns>0 or current.draft~='' then A.page=4 end
  end
  function A.request()
    if A.job or not G.ref or not G.data or G.start~=G.ref.start or G.length~=G.ref.duration then return end
    local ok,job=pcall(E.interpret,G.ref,focus[A.focus][1])
    if not ok then A.err=tostring(job) return end
    job.source,job.offset,job.duration,job.focus=G.ref,G.start,G.length,A.focus
    A.job,A.err,G.message=job,nil,nil
  end
  function A.update()
    local job=A.job
    if not job then return end
    if job.source~=G.ref or job.offset~=G.ref.start or job.duration~=G.ref.duration then
      A.cancel()
      return
    end
    local ok,report=pcall(function()
      local reply=E.poll(job)
      if reply then
        A.job=nil
        if job.thread then chat.receive(job,reply) return end
        return parse(reply,job.duration)
      end
    end)
    if not ok then
      A.cancel()
      if job.thread then A.page=4 end
      A.err=tostring(report)
      return
    end
    if not report then return end
    local saved=cache() or {start=job.offset,duration=job.duration}
    saved[job.focus]=report
    saved.last=job.focus
    chat.thread().reports=saved
    History.changed(G.ref)
    A.job,A.err,A.setup,A.page=nil,nil,false,1
    if G.tab~=4 then G.message='Codex analysis ready. Open the Codex tab.' end
  end
  function A.text()
    local d=A.result()
    if not d then return end
    local lines={'Codex interpretation   /   '..focus[A.focus][2],
      'Based on a spectrogram and musical measurements. Times are relative to the excerpt.'}
    for _,s in ipairs(sections) do
      lines[#lines+1]='\n'..s[2]..'\n'..d[s[1]]
    end
    for _,m in ipairs(d.moments) do
      lines[#lines+1]=('\n%.2f–%.2f s   %s'):format(m.a,m.b,m.cue)
    end
    return table.concat(lines,'\n')
  end
  function A.inChat() return A.page==4 and not A.setup end
  function A.draw(I,ctx,width,button,tint,heading,copy,append)
    local half=(width-8)/2
    local d=A.result()
    if A.job and not A.job.thread then
      heading('CODEX   /   '..focus[A.job.focus][2])
      I.ProgressBar(ctx,-I.GetTime(ctx),-1,5,'')
      tint(dim,'Interpreting the selected excerpt. You can explore the local tabs while you wait.')
      if button(('Cancel analysis   /   %ds###stopAnalysis'):format(math.floor(reaper.time_precise()-A.job.started)),-1,false) then
        A.cancel() G.message='Cancelled. Any previous result is still available.'
      end
      tint(dim,'Back or a new selection cancels this request. Data already sent cannot be recalled.')
      return
    end
    if A.err then tint(gold,A.err) end
    if A.setup or (not d and A.page~=4) then
      heading('WHAT SHOULD CODEX FOCUS ON?')
      for i,opt in ipairs(focus) do
        if i%2==0 then I.SameLine(ctx) end
        local label=(width<285 and i==4 and 'Melody' or opt[2])..(cache() and cache()[i] and ' *' or '')
        if button(label..'###analysisFocus'..i,half,i==A.focus) then
          A.focus,A.err,A.setup,A.page,G.message=i,nil,false,1,nil
          if A.result() then
            cache().last=i
            History.changed(G.ref)
            return
          end
        end
      end
      if cache() then tint(dim,'* Open an existing result without a new request.') end
      local current=chat.thread()
      heading('YOUR QUESTION   /   OPTIONAL')
      tint(dim,'Try “Why does the ending feel unresolved?”')
      local typed,over=chat.input(I,ctx,current)
      if not typed then tint(dim,'Leave blank for the full analysis and listening exercise.') end
      I.BeginDisabled(ctx,over)
      if button(typed and 'Send question' or (d and 'Ask Codex again' or 'Ask Codex'),-1,true) then
        if typed then chat.send() else A.request() end
      end
      I.EndDisabled(ctx)
      if #current.turns>0 and button('Open chat',-1,false) then
        A.setup,A.page=false,4 chat.reset()
      end
      tint(dim,'Uses Codex limits. Sends a spectrogram, measurements and up to 512 recorded notes. Questions also include the current report and up to six recent exchanges. Audio files and the MIDI prompt stay local.')
      if d and button('Return to result',-1,false) then A.setup=false A.err=nil A.page=1 end
      return
    end
    if d and not A.job then
      for i,label in ipairs({'Reading','Listen','Use it','Chat'}) do
        if i>1 then I.SameLine(ctx,0,4) end
        if button(label..'###reportTab'..i,(width-12)/4,A.page==i) then
          A.page=i G.message=nil chat.reset()
        end
      end
    end
    if A.page==4 then
      if not d or A.job then heading('CHAT   /   '..focus[A.focus][2]) end
      chat.draw(I,ctx,width,button,tint,heading,copy)
      if A.job or not G.ref then return end
    elseif A.page==1 then
      heading('CODEX   /   '..focus[A.focus][2])
      tint(dim,'Interpretation of the spectrogram and measurements. Check it against playback.')
      for i=1,4 do
        local key,label=table.unpack(sections[i])
        heading(label)
        I.TextWrapped(ctx,d[key])
      end
    elseif A.page==2 then
      heading('MOMENTS TO REPLAY')
      if #d.moments==0 then
        tint(dim,'No distinct moments marked. Try a longer selection.')
      else
        tint(dim,'Times begin at the start of this excerpt.')
        for i,m in ipairs(d.moments) do
          local playing=player.handle and player.offset==m.a
          local label=('%s   %.2f – %.2f s###moment%d'):format(playing and 'Stop' or 'Play',m.a,m.b,i)
          if button(label,-1,playing) then G.play(m) end
          I.TextWrapped(ctx,m.cue)
        end
      end
    else
      heading('TRY IN REAPER')
      I.TextWrapped(ctx,d.experiment)
      heading('PROMPT IDEA')
      tint(gold,d.prompt)
      if button('Copy idea',half,false) then copy(d.prompt) end
      I.SameLine(ctx)
      if button('Add to prompt',-1,true) then
        G.message=append(d.prompt)
        if not G.message then G.close() I.SetScrollY(ctx,0) return end
      end
    end
    I.Spacing(ctx)
    if A.page~=4 and button('Ask a follow-up',-1,true) then
      A.page=4 G.scroll=true chat.reset()
    end
    if button(d and 'Change focus or ask again' or 'Full analysis options',-1,false) then
      A.setup=true G.scroll=true
    end
  end
  return A
end
return C

