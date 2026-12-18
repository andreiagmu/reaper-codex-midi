-- The full-file overview stays local. Only ref.start and ref.duration go to analysis.
local W={}
local min,max,floor,ceil=math.min,math.max,math.floor,math.ceil
local function clamp(x,a,b) return max(a,min(x,b)) end
local function ticks(t) return floor(t*100+.5) end

function W.parse(reply)
  local frames,rate,stride,data=reply:match('^OK%s+(%d+) (%d+) (%d+)%s+(%x+)%s*$')
  frames,rate,stride=tonumber(frames),tonumber(rate),tonumber(stride)
  if not frames or rate<=0 or stride<=0 or #data~=4*ceil(frames/stride) then
    error(reply:match('^ERROR%s+(.+)') or 'Could not read the waveform.',0)
  end
  local total=floor(frames*100/rate)
  if total<25 then error('Choose at least 0.25 seconds of audio.',0) end
  local w={total=total,scale=rate/(100*stride),lo={},hi={}}
  for a,b in data:gmatch('(%x%x)(%x%x)') do
    w.lo[#w.lo+1]=tonumber(a,16)
    w.hi[#w.hi+1]=tonumber(b,16)
  end
  return w
end

-- Do all range arithmetic in hundredths to keep both endpoints stable.
function W.limit(ref,start,duration)
  local total=ref.wave and ref.wave.total or 8646000
  local a=clamp(ticks(start),0,min(8640000,total-25))
  local len=clamp(ticks(duration),25,min(6000,total-a))
  return a/100,len/100
end

function W.select(anchor,tip,total,edge)
  if edge=='start' then
    return clamp(tip,max(0,anchor-6000),anchor-25),anchor
  elseif edge=='end' then
    return anchor,clamp(tip,anchor+25,min(total,anchor+6000))
  elseif tip<anchor then
    local b=max(25,anchor)
    return clamp(tip,max(0,b-6000),b-25),b
  else
    local a=min(total-25,anchor)
    return a,clamp(tip,a+25,min(total,a+6000))
  end
end

local function clock(cs)
  return ('%d:%02d.%02d'):format(cs//6000,cs//100%60,cs%100)
end

-- Aggregate all bins covered by each pixel column, including narrow transients.
local function columns(w,width,left,right)
  if w.width==width and w.left==left and w.right==right then return end
  w.width,w.left,w.right=width,left,right
  w.bottom,w.top={},{}
  local span=(right-left)*w.scale/width
  for i=0,width-1 do
    local lo,hi=0,0
    local first=floor(left*w.scale+i*span)+1
    local last=min(#w.lo,ceil(left*w.scale+(i+1)*span))
    for j=first,last do lo=max(lo,w.lo[j]) hi=max(hi,w.hi[j]) end
    w.bottom[i]=lo/255
    w.top[i]=hi/255
  end
end

function W.draw(I,ctx,ref,width,player,change,disabled)
  local w=ref.wave
  local x,y=I.GetCursorScreenPos(ctx)
  local height=52
  local dl=I.GetWindowDrawList(ctx)
  local mint,dim=0x78E3C4FF,0xABBBCDFF
  local left,right=w.zoomA or 0,w.zoomB or w.total
  local start,finish=ticks(ref.start),ticks(ref.start+ref.duration)
  if start<left or finish>right then
    left,right=0,w.total
    w.zoomA,w.zoomB=nil,nil
  end
  local origin,cols=x+5,max(1,floor(width-10))
  local function px(t) return origin+cols*(t-left)/(right-left) end
  local function time(mx) return clamp(floor(left+(mx-origin)*(right-left)/cols+.5),left,right) end
  I.InvisibleButton(ctx,'##audioWave',width,height)
  local hover=not disabled and I.IsItemHovered(ctx)
  local mx=I.GetMousePos(ctx)
  local l,r=px(start),px(finish)
  local function handle(at)
    if min(math.abs(at-l),math.abs(at-r))<=6 then
      return math.abs(at-l)<math.abs(at-r) and 'start' or 'end'
    end
  end
  local edge=handle(mx)
  if hover and edge then I.SetMouseCursor(ctx,I.MouseCursor_ResizeEW) end
  if not disabled and I.IsItemActivated(ctx) then
    local down=I.GetMouseClickedPos(ctx,0)
    local side=handle(down)
    w.drag={x=down,edge=side,anchor=side=='start' and finish or side=='end' and start or time(down)}
  end
  local d=w.drag
  if d and not disabled then
    local released=not I.IsMouseDown(ctx,0)
    -- ImGui can still be displaying the previous pointer position when both
    -- ends of a quick drag arrive in the same REAPER refresh cycle.
    if released and not d.moved and math.abs(mx-d.x)<2 then
      local nx,ny=reaper.GetMousePosition()
      local ux,uy=I.PointConvertNative(ctx,nx,ny)
      if uy>=y-8 and uy<=y+height+8 then mx=ux end
    end
    if d.moved or math.abs(mx-d.x)>=2 then
      d.moved=true
      local a,b=W.select(d.anchor,time(mx),w.total,d.edge)
      change(ref,a/100,(b-a)/100)
    elseif released and not d.edge then
      change(ref,min(d.anchor,w.total-25)/100,ref.duration)
    end
    if released then w.drag=nil end
    start,finish=ticks(ref.start),ticks(ref.start+ref.duration)
    l,r=px(start),px(finish)
  end

  columns(w,cols,left,right)
  I.DrawList_AddRectFilled(dl,x,y,x+width,y+height,0x0D1722FF,5)
  I.DrawList_AddRectFilled(dl,l,y+1,r,y+height-1,0x204942FF)
  local mid,amp=y+height/2,height/2-4
  for i=0,cols-1 do
    local at=origin+i
    local color=at>=l and at<r and mint or 0x67829DFF
    I.DrawList_AddRectFilled(dl,at,mid-max(.5,w.top[i]*amp),at+1,mid+max(.5,w.bottom[i]*amp),color)
  end
  for _,side in ipairs({'start','end'}) do
    local at=side=='start' and l or r
    local color=(hover and edge==side) and 0xFFFFFFFF or 0xBAF7E7FF
    I.DrawList_AddLine(dl,at,y+1,at,y+height-1,color,1.5)
    I.DrawList_AddRectFilled(dl,at-3,mid-7,at+3,mid+7,color,2)
    I.DrawList_AddLine(dl,at,mid-4,at,mid+4,0x26574FFF,1)
  end
  if player.handle then
    local at=px(min(finish,start+((player.offset or 0)+player.position)*100))
    I.DrawList_AddLine(dl,at,y,at,y+height,0xFFCA76FF,2)
  elseif hover and not edge and not w.drag then
    local at=px(time(mx))
    I.DrawList_AddLine(dl,at,y,at,y+height,0xEBF6FFA0,1)
  end
  local a,b=clock(left),clock(right)
  local label=w.zoomA and 'Show full file' or 'Zoom to selection'
  local bx,by=I.GetCursorScreenPos(ctx)
  local h=I.GetTextLineHeight(ctx)
  I.DrawList_AddText(dl,bx,by,dim,a)
  I.DrawList_AddText(dl,bx+width-I.CalcTextSize(ctx,b),by,dim,b)
  local zoomable=w.zoomA or start>0 or finish<w.total
  if w.drag then
    label=finish-start==6000 and '60 s limit' or clock(start)..' - '..clock(finish)
  elseif not zoomable then label='Drag to select' end
  local labelW=I.CalcTextSize(ctx,label)
  local inset=(width-labelW)/2
  I.SetCursorScreenPos(ctx,bx+inset-4,by)
  local hit=I.InvisibleButton(ctx,'##audioZoom',labelW+8,h)
  I.DrawList_AddText(dl,bx+inset,by,zoomable and (I.IsItemHovered(ctx) and 0xFFFFFFFF or mint) or dim,label)
  if hover and not w.drag then
    I.SetTooltip(ctx,clock(time(mx))..(edge and '   Drag to trim' or '   Drag to select'))
  end
  if hit and zoomable and not disabled then
    if w.zoomA then w.zoomA,w.zoomB=nil,nil
    else
      local pad=(finish-start)//3
      w.zoomA,w.zoomB=start-min(pad,start//2),finish+min(pad,(w.total-finish)//2)
    end
  end
end
return W
