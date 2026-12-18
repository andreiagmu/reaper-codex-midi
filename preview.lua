-- A bounded, one-shot SWS preview. No items, track routing or transport edits.
local r=reaper
local P={volume=65}

function P.stop()
  local h=P.handle
  P.handle,P.offset=nil,nil
  if h then pcall(r.CF_Preview_Stop,h) end
end

function P.update()
  if not P.handle then return end
  -- SWS frees a completed preview between defer cycles.
  local ok,live,pos=pcall(r.CF_Preview_GetValue,P.handle,'D_POSITION')
  if not ok or not live then P.handle=nil return end
  P.position=pos
  if pos>=P.length or r.time_precise()>P.deadline then P.stop() end
end

function P.setVolume(value)
  P.volume=value
  if P.handle then r.CF_Preview_SetValue(P.handle,'D_VOLUME',value/100) end
end

function P.play(ref)
  P.stop()
  if not (r.CF_CreatePreview and r.CF_PCM_Source_SetSectionInfo) then
    error('Reference preview requires the SWS extension.',0)
  end
  local src=r.PCM_Source_CreateFromFile(ref.path)
  if not src then error('REAPER could not open this audio. Try a WAV file.',0) end
  local section
  local ok,err=pcall(function()
    local length=math.min(ref.duration,r.GetMediaSourceLength(src)-ref.start)
    if length<=0 then error('Start is past the end of the file.',0) end
    section=r.PCM_Source_CreateFromType('SECTION')
    if not section or not r.CF_PCM_Source_SetSectionInfo(section,src,ref.start,length,false,0) then
      error('Could not set the reference preview range.',0)
    end
    local h=r.CF_CreatePreview(section)
    if not h then error('Could not create the reference preview.',0) end
    P.handle,P.offset=h,ref.offset
    P.length,P.position=length,0
    P.deadline=r.time_precise()+length+2
    P.setVolume(P.volume)
    r.CF_Preview_SetValue(h,'B_LOOP',0)
    r.CF_Preview_SetValue(h,'D_FADEINLEN',math.min(.004,length/4))
    r.CF_Preview_SetValue(h,'D_FADEOUTLEN',math.min(.008,length/4))
    if not r.CF_Preview_Play(h) then error('Check your REAPER audio device and try again.',0) end
  end)
  -- The preview owns its own copy of the section source.
  if section then r.PCM_Source_Destroy(section) end
  r.PCM_Source_Destroy(src)
  if not ok then P.stop() error(err,0) end
end

return P
