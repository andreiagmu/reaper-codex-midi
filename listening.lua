-- The listening guide is optional, independent of the reference's generation settings.
local base=debug.getinfo(1,'S').source:match('^@(.+[\\/])')
local History=dofile(base..'history.lua')
local Codex=dofile(base..'codex_guide.lua')
local L={}
local mint,dim,gold=0x78E3C4FF,0xABBBCDFF,0xFFD393FF
local function parse(reply)
  if not reply:match('^OK[\r\n]') then error(reply:match('^ERROR%s+(.+)') or 'Analysis failed.',0) end
  local result={chords={},ideas={}}
  for line in reply:gmatch('[^\r\n]+') do
    local key,value=line:match('^(%a+)\t(.+)$')
    if key=='chord' then
      local a,b,name,degree,tones=value:match('^(%d+)\t(%d+)\t([^\t]+)\t([^\t]*)\t(.+)$')
      if a and tonumber(b)>tonumber(a) then
        table.insert(result.chords,{a=a/1000,b=b/1000,name=name,degree=degree,tones=tones})
      end
    elseif key=='idea' then
      local name,text=value:match('^([^\t]+)\t(.+)$')
      if name then table.insert(result.ideas,{name=name,text=text,on=name=='Mood' or name=='Rhythm' or name=='Contour'}) end
    elseif key then result[key]=value end
  end
  if not (result.mood and result.why and result.key and result.texture and result.pulse and result.guide and result.listen) then
    error('Incomplete audio analysis. Try another excerpt.',0)
  end
  return result
end
local function notes(d)
  local lines={d.mood..' (one interpretation)',d.why,d.pulse,d.texture,d.contour or '',d.key,d.guide}
  for _,c in ipairs(d.chords) do
    lines[#lines+1]=('%.2f–%.2f s   %s   %s   (%s)'):format(c.a,c.b,c.name,c.degree,c.tones)
  end
  lines[#lines+1]=d.listen
  return table.concat(lines,'\n')
end

function L.create(E,Wave,player)
  local G={}
  local agent=Codex.create(E,G,player)
  G.agent=agent
  local function reset()
    agent.cancel()
    if G.job then pcall(E.cancel,G.job) end
    G.data,G.job,G.err,G.message,G.page=nil,nil,nil,nil,0
  end
  function G.close()
    if G.ref then player.stop() end
    reset()
    G.ref=nil
  end
  function G.show(ref)
    player.stop()
    reset()
    G.ref,G.start,G.length,G.due,G.tab=ref,ref.start,ref.duration,0,1
    G.scroll=true
    agent.restore()
    if ref.report and ref.report.start==ref.start and ref.report.length==ref.duration then
      G.data=ref.report
    end
  end
  local function tick()
    local ref=G.ref
    if not ref then return end
    if ref.start~=G.start or ref.duration~=G.length then
      reset()
      agent.restore()
      G.start,G.length,G.due=ref.start,ref.duration,reaper.time_precise()+.35
    end
    agent.update()
    if G.job then
      local reply=E.poll(G.job)
      if reply then
        G.job=nil
        G.data=parse(reply)
        G.data.start,G.data.length=G.start,G.length
        ref.report=G.data
      end
    elseif not G.data and not G.err and not ref.loading and not ref.needsWave
        and not (ref.wave and ref.wave.drag) and reaper.time_precise()>=G.due then
      G.job=E.analyze(ref.path,'describe',ref.start,ref.duration)
    end
  end
  function G.update()
    local ok,err=pcall(tick)
    if not ok then reset() G.err=tostring(err) end
  end
  function G.play(c)
    local ref=G.ref
    G.message=nil
    if player.handle and (not c or player.offset==c.a) then player.stop() return end
    local part=c and {path=ref.path,start=ref.start+c.a,duration=c.b-c.a,offset=c.a} or ref
    local ok,msg=pcall(player.play,part)
    if not ok then G.message=tostring(msg) end
  end
  function G.phrase()
    local parts={}
    for _,idea in ipairs(G.data.ideas) do if idea.on then parts[#parts+1]=idea.text end end
    return table.concat(parts,' ')
  end
  function G.draw(I,ctx,width,button,tint,change,number,append)
    local ref=G.ref
    if G.scroll then I.SetScrollY(ctx,0) G.scroll=nil end
    local function heading(s)
      I.Spacing(ctx)
      I.TextColored(ctx,mint,s)
    end
    local function copy(value)
      I.SetClipboardText(ctx,value)
      G.message='Copied to clipboard.'
    end
    if button('< Back',74,false) then G.close() return end
    I.SameLine(ctx)
    I.AlignTextToFramePadding(ctx)
    I.TextColored(ctx,mint,'LISTENING GUIDE')
    if width>285 then I.SameLine(ctx) I.TextColored(ctx,dim,'/  Ref '..number) end
    tint(dim,('%s    /    %.2f – %.2f s'):format(ref.path:match('[^\\/]+$'),ref.start,ref.start+ref.duration))
    if ref.wave then Wave.draw(I,ctx,ref,width,player,change,false) end
    local text=player.handle and ('Stop   %.1f / %.1f s'):format(player.position,player.length) or 'Preview excerpt'
    if button(text..'###guidePreview',(width-8)/2,player.handle~=nil) then G.play() end
    I.SameLine(ctx)
    local d=G.data
    if ref.start~=G.start or ref.duration~=G.length then d=nil end
    local deep=G.tab==4
    local inChat=deep and agent.inChat()
    local canCopy=d and (not deep or (inChat and #agent.chat.thread().turns>0) or (not inChat and agent.result()))
    I.BeginDisabled(ctx,not canCopy)
    if button(inChat and 'Copy chat' or deep and 'Copy Codex' or 'Copy report',-1,false) and canCopy then
      copy(inChat and agent.chat.text() or deep and agent.text() or notes(d))
    end
    I.EndDisabled(ctx)
    if G.message then tint(gold,G.message) end
    if G.err then
      tint(gold,G.err)
      if button('Retry analysis',-1,false) then G.show(ref) end
      return
    end
    if not d then
      I.ProgressBar(ctx,-I.GetTime(ctx),-1,5,'')
      tint(dim,'Listening locally for pitches, pulse and changes in sound...')
      return
    end
    I.Spacing(ctx)
    local label=agent.job and 'Codex...' or 'Codex'
    for i,tab in ipairs({'Sound',width<280 and 'Chords' or 'Harmony','Prompt',label}) do
      if i>1 then I.SameLine(ctx,0,4) end
      if button(tab..'###guideTab'..i,(width-12)/4,G.tab==i) then G.tab=i G.message=nil end
    end
    if G.tab==4 then
      if not agent.job then
        local list=History.list(ref)
        if #list>0 then
          I.SetNextItemWidth(ctx,-1)
          if I.BeginCombo(ctx,'##savedRanges','Saved excerpts   /   '..#list) then
            for _,t in ipairs(list) do
              local current=t.start==ref.start and t.duration==ref.duration
              local label=('%.2f – %.2f s   %s%s'):format(t.start,t.start+t.duration,
                t.reports and 'Report  ' or '',#t.turns>0 and (#t.turns..' replies') or (t.draft~='' and 'Draft' or ''))
              if I.Selectable(ctx,label..'###excerpt'..History.key(t.start,t.duration),current) and not current then
                if ref.wave then ref.wave.zoomA,ref.wave.zoomB=nil,nil end
                change(ref,t.start,t.duration)
                I.EndCombo(ctx)
                return
              end
            end
            I.EndCombo(ctx)
            G.hover=true
          end
        end
      end
      if E.settings.draw(I,ctx,width,agent.job~=nil) then G.hover=true end
      agent.draw(I,ctx,width,button,tint,heading,copy,append)
    elseif G.tab==1 then
      heading('MOOD   /   ONE INTERPRETATION')
      tint(gold,d.mood)
      I.TextWrapped(ctx,d.why)
      heading('TEMPO & RHYTHM')
      I.TextWrapped(ctx,d.pulse)
      heading('TEXTURE & DYNAMICS')
      I.TextWrapped(ctx,d.texture)
      if d.contour then heading('MELODIC SHAPE') I.TextWrapped(ctx,d.contour) end
      heading('LISTEN FOR')
      I.TextWrapped(ctx,d.listen)
    elseif G.tab==2 then
      heading('KEY & PITCHES')
      I.TextWrapped(ctx,d.key)
      heading('CHORDS   /   ESTIMATES')
      I.TextWrapped(ctx,d.guide)
      local count=#d.chords
      if count>0 then
        tint(dim,'Times start at the left edge of the excerpt.')
        local pageSize=6
        local first=G.page*pageSize+1
        local last=math.min(count,first+pageSize-1)
        for i=first,last do
          local c=d.chords[i]
          local text=('%.1fs    %s   %s'):format(c.a,c.name,c.degree)
          local playhead=player.handle and ((player.offset or 0)+player.position)
          if button(text..'###chord'..i,math.min(160,width*.58),playhead and playhead>=c.a and playhead<c.b) then G.play(c) end
          I.SameLine(ctx)
          I.AlignTextToFramePadding(ctx)
          I.TextColored(ctx,dim,c.tones)
        end
        if count>pageSize then
          I.BeginDisabled(ctx,first==1)
          if button('< Prev',76,false) then G.page=G.page-1 end
          I.EndDisabled(ctx)
          I.SameLine(ctx)
          I.Text(ctx,('%d-%d / %d'):format(first,last,count))
          I.SameLine(ctx)
          I.BeginDisabled(ctx,last>=count)
          if button('Next >',-1,false) then G.page=G.page+1 end
          I.EndDisabled(ctx)
        end
        tint(gold,d.listen)
      end
    else
      heading('WHAT WOULD YOU LIKE TO BORROW?')
      tint(dim,'Choose the ideas you like. You can edit them in your prompt.')
      for i,item in ipairs(d.ideas) do
        local changed,on=I.Checkbox(ctx,item.name..'###promptIdea'..i,item.on)
        if changed then item.on=on G.message=nil end
        tint(item.on and 0xEFF6FFFF or dim,item.text)
      end
      local phrase=G.phrase()
      I.BeginDisabled(ctx,phrase=='')
      if button('Copy ideas',(width-8)/2,false) then copy(phrase) end
      I.SameLine(ctx)
      if button('Add to prompt',-1,true) then
        G.message=append(phrase)
        if not G.message then G.close() I.SetScrollY(ctx,0) end
      end
      I.EndDisabled(ctx)
    end
  end
  return G
end
return L
