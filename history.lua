-- Each attachment owns its history, even if two tabs use the same file.
local H={}
local fields={'character','writing','harmony','texture','experiment','prompt'}
local function ticks(x) return math.floor(x*100+.5) end
function H.key(a,b) return ticks(a)..'/'..ticks(b) end
function H.changed(ref) ref.revision=(ref.revision or 0)+1 end
function H.list(ref)
  local list={}
  for _,t in pairs(ref.chats or {}) do
    if t.reports or #t.turns>0 or t.draft~='' then list[#list+1]=t end
  end
  table.sort(list,function(a,b)
    if a.start==b.start then return a.duration<b.duration end
    return a.start<b.start
  end)
  return list
end
function H.encode(ref)
  local list=H.list(ref)
  local parts={string.pack('<I4',#list)}
  local function put(fmt,...) parts[#parts+1]=string.pack('<'..fmt,...) end
  for _,t in ipairs(list) do
    local reports=t.reports or {}
    put('I4I4s4I4B',ticks(t.start),ticks(t.duration),t.draft,#t.turns,reports.last or 0)
    for _,turn in ipairs(t.turns) do put('s4s4',turn.question,turn.answer) end
    for i=1,4 do
      local d=reports[i]
      put('B',d and 1 or 0)
      if d then
        for _,k in ipairs(fields) do put('s4',d[k]) end
        put('B',#d.moments)
        for _,m in ipairs(d.moments) do put('dds4',m.a,m.b,m.cue) end
      end
    end
  end
  return table.concat(parts)
end
function H.decode(data)
  local pos=1
  local function get(fmt)
    local v
    v,pos=string.unpack('<'..fmt,data,pos)
    if type(v)=='string' then assert(utf8.len(v) and not v:find('%z')) end
    return v
  end
  local entries={}
  for n=1,get('I4') do
    local a,b=get('I4'),get('I4')
    assert(a<=8640000 and b>=25 and b<=6000)
    local t={start=a/100,duration=b/100,draft=get('s4'),turns={}}
    local count,last=get('I4'),get('B')
    for j=1,count do
      local q=get('s4')
      t.turns[j]={question=q,answer=get('s4')}
    end
    local reports={last=last}
    for i=1,4 do
      if get('B')==1 then
        local d={moments={}}
        for _,k in ipairs(fields) do d[k]=get('s4') end
        for j=1,get('B') do
          local l,r=get('d'),get('d')
          assert(l>=0 and r>l and r<=t.duration+.001)
          d.moments[j]={a=l,b=r,cue=get('s4')}
        end
        reports[i]=d
      end
    end
    if last~=0 then assert(reports[last]) t.reports=reports end
    entries[H.key(t.start,t.duration)]=t
  end
  assert(pos==#data+1)
  return entries
end
return H
