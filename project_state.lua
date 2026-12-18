-- Local overlay drafts. No project edits, executable data or media copies.
local base=debug.getinfo(1,'S').source:match('^@(.+[\\/])')
local History=dofile(base..'history.lua')
local r=reaper
local S={limit=8}
local dir=debug.getinfo(1,'S').source:match('^@(.+[\\/])')..'project-state\\'
local modes={Auto=true,Time=true,Item=true,Notes=true}

local function hash(value)
  local n=0xcbf29ce484222325
  for i=1,#value do n=(n ~ value:byte(i))*0x100000001b3 end
  return ('%016x'):format(n)
end
function S.identity()
  local p,path=r.EnumProjects(-1,'')
  local master=r.GetTrackGUID(r.GetMasterTrack(p))
  local key=path~='' and path:gsub('/','\\'):lower() or 'untitled-'..master
  return p,key,master
end

function S.encode(key,s,quick)
  local pair=s.comparison or {}
  local parts={string.pack('<c4s4s4s1BBBBs1s1s4s4',quick and 'SCAN' or 'CMD4',key,s.prompt,s.mode,
    s.context and 1 or 0,s.volume,s.active,#s.refs,pair.a or '',pair.b or '',
    pair.range or '',pair.description or '')}
  for _,ref in ipairs(s.refs) do
    local zoom=ref.wave or ref
    parts[#parts+1]=string.pack('<s4s1I4I4I4I4BBB',ref.path,ref.mode,
      math.floor(ref.start*100+.5),math.floor(ref.duration*100+.5),
      zoom.zoomA or 0,zoom.zoomB or 0,ref.volume or 65,ref.enabled==false and 0 or 1,ref.influence or 50)
    -- The defer loop compares a cheap fingerprint. Pack transcripts only at save time.
    local history=quick and (tostring(ref)..'/'..(ref.revision or 0)) or History.encode(ref)
    parts[#parts+1]=string.pack('<s4',history)
  end
  parts[#parts+1]=string.pack('<s1s1',s.model or 'gpt-6.3-astra',s.effort or 'high')
  return table.concat(parts)
end

function S.decode(key,data)
  local tag,id,prompt,mode,context,vol,active,count,a,b,range,desc,i=
    string.unpack('<c4s4s4s1BBBBs1s1s4s4',data)
  assert((tag=='CMD2' or tag=='CMD3' or tag=='CMD4') and id==key and modes[mode] and vol<=100 and utf8.len(prompt))
  assert(count<=S.limit and active<=count and (count==0 or active>0))
  local s={prompt=prompt,mode=mode,context=context==1,volume=vol,active=active,refs={}}
  if a~='' and b~='' then s.comparison={a=a,b=b,range=range,description=desc} end
  for n=1,count do
    local path,kind,start,len,left,right,volume,nextPos=string.unpack('<s4s1I4I4I4I4B',data,i)
    assert(path~='' and utf8.len(path) and not path:find('[%z\r\n]') and volume<=100)
    assert((kind=='mix' or kind=='melody') and start<=8640000 and len>=25 and len<=6000)
    -- v1.7 drafts did not include either control.
    local enabled,influence=1,50
    if tag~='CMD2' then
      enabled,influence,nextPos=string.unpack('<BB',data,nextPos)
      assert(enabled<=1 and influence<=100)
    end
    local ref={path=path,mode=kind,start=start/100,duration=len/100,volume=volume,
      enabled=enabled==1,influence=influence}
    if right>left and left<=start and right>=start+len then ref.zoomA,ref.zoomB=left,right end
    if tag=='CMD4' then
      local raw
      raw,nextPos=string.unpack('<s4',data,nextPos)
      ref.chats=History.decode(raw)
    end
    s.refs[n]=ref
    i=nextPos
  end
  if tag=='CMD4' and i<=#data then
    s.model,s.effort,i=string.unpack('<s1s1',data,i)
    assert(s.model:match('^[%w_.-]+$') and s.effort:match('^[a-z]+$'))
  end
  assert(i==#data+1)
  return s
end

local function filename(key) return dir..hash(key)..'.bin' end
function S.load(key)
  local path=filename(key)
  local bad=false
  for _,ext in ipairs({'','.new','.old'}) do
    local f=io.open(path..ext,'rb')
    if f then
      local raw=f:read('a')
      f:close()
      if raw and raw:sub(1,16)==hash(raw:sub(17)) then
        local ok,s=pcall(S.decode,key,raw:sub(17))
        if ok then return s end
      end
      bad=true
    end
  end
  return {prompt='',mode='Auto',context=true,volume=65,active=0,refs={}},
    bad and 'Could not read this project’s local overlay settings.' or nil
end
function S.save(key,data)
  r.RecursiveCreateDirectory(dir,0)
  local path=filename(key)
  local f=io.open(path..'.new','wb')
  if not f then return false end
  local written=f:write(hash(data),data)
  local closed=f:close()
  if not written or not closed then os.remove(path..'.new') return false end
  if r.file_exists(path) then
    os.remove(path..'.old')
    if not os.rename(path,path..'.old') then return false end
  end
  if not os.rename(path..'.new',path) then
    os.rename(path..'.old',path)
    return false
  end
  os.remove(path..'.old')
  return true
end

function S.pairIDs(pair,description)
  local function guid(t) return select(2,r.GetSetMediaItemTakeInfo_String(t,'GUID','',false)) end
  return {a=guid(pair.t),b=guid(pair.copy),range=pair.range,description=description}
end
function S.restorePair(p,ids)
  if not ids or not r.SNM_GetMediaItemTakeByGUID then return end
  local a,b=r.SNM_GetMediaItemTakeByGUID(p,ids.a),r.SNM_GetMediaItemTakeByGUID(p,ids.b)
  if not a or not b or a==b or not r.TakeIsMIDI(a) or not r.TakeIsMIDI(b) then return end
  local it=r.GetMediaItemTake_Item(a)
  if it~=r.GetMediaItemTake_Item(b) then return end
  local _,name=r.GetTrackName(r.GetMediaItemTrack(it))
  return {p=p,it=it,t=a,copy=b,name=name,range=ids.range}
end
return S
