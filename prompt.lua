-- ReaImGui 0.10 has no soft-wrap flag. Keep the instruction as plain UTF-8,
-- and mark only the extra display line breaks so explicit paragraphs survive.
local P={}
local function soft(text,width,measure)
  local out,mask={},{}
  local function line(part,wrap)
    out[#out+1]=part
    mask[#mask+1]=string.rep('0',#part)
    if wrap then out[#out+1]='\n' mask[#mask+1]='1' end
  end
  local start,space=1,0
  for at,cp in utf8.codes(text) do
    if cp==10 then
      line(text:sub(start,at),false)
      start,space=at+1,0
    else
      local tail=at+#utf8.char(cp)-1
      if at>start and measure(text:sub(start,tail))>width then
        local cut=(space>=start and space+1 or at)
        line(text:sub(start,cut-1),true)
        start,space=cut,0
        if at>start and measure(text:sub(start,tail))>width then
          line(text:sub(start,at-1),true)
          start=at
        end
      end
      if cp==32 or cp==9 then space=at end
    end
  end
  line(text:sub(start),false)
  return table.concat(out),table.concat(mask)
end

-- The unchanged prefix and suffix keep their existing soft breaks. Pasted
-- and keyboard-entered newlines are real paragraph breaks.
local function edit(old,mask,val)
  local a,b,limit=0,0,math.min(#old,#val)
  while a<limit and old:byte(a+1)==val:byte(a+1) do a=a+1 end
  while b<limit-a and old:byte(#old-b)==val:byte(#val-b) do b=b+1 end
  local m=mask:sub(1,a)..string.rep('0',#val-a-b)..mask:sub(#old-b+1)
  local result,start={},1
  for pos in m:gmatch('()1') do
    result[#result+1]=val:sub(start,pos-1) start=pos+1
  end
  result[#result+1]=val:sub(start)
  return table.concat(result),m
end

-- ImGui owns the active buffer. Apply measured wraps there, mapping both
-- ends of a selection and the insertion caret by UTF-8 byte position.
local code=[[
function map_pos(pos) local(i,n) (
  i=0; n=pos;
  loop(pos, str_getchar(#oldmask,i)==49 ? n-=1; i+=1;);
  i=0;
  while(i<n && i<strlen(#newmask)) (
    str_getchar(#newmask,i)==49 ? n+=1;
    i+=1;
  );
  min(n,strlen(#after));
);
pending && !strcmp(#Buf,#before) ? (
  cp=map_pos(CursorPos); ss=map_pos(SelectionStart); se=map_pos(SelectionEnd);
  InputTextCallback_DeleteChars(0,strlen(#Buf));
  InputTextCallback_InsertChars(0,#after);
  CursorPos=cp; SelectionStart=ss; SelectionEnd=se;
  pending=0;
);
]]
function P.create(I,ctx,compact)
  local cb=I.CreateFunctionFromEEL(code)
  I.Attach(ctx,cb)
  local current,mask,active='','',false
  local source,lastWidth,lastFont,wrapped,marks,lines
  return function(text,reset)
    if reset then active=false end
    local width=math.max(60,(I.GetContentRegionAvail(ctx))-42)
    local font=I.GetTextLineHeight(ctx)
    if text~=source or lastWidth~=width or lastFont~=font then
      source,lastWidth,lastFont=text,width,font
      wrapped,marks=soft(text,width,function(s) return I.CalcTextSize(ctx,s) end)
      lines=1+select(2,wrapped:gsub('\n',''))
    end
    if not active then current,mask=wrapped,marks end
    local pending=current~=wrapped
    I.Function_SetValue(cb,'pending',pending and 1 or 0)
    if pending then
      I.Function_SetValue_String(cb,'#oldmask',mask)
      I.Function_SetValue_String(cb,'#newmask',marks)
      I.Function_SetValue_String(cb,'#before',current)
      I.Function_SetValue_String(cb,'#after',wrapped)
    end
    local height=math.max(compact and 60 or 85,math.min(lines+1,compact and 7 or 14)*font+16)
    local _,val=I.InputTextMultiline(ctx,compact and '##question' or '##direction',current,-1,height,
      I.InputTextFlags_CallbackAlways | I.InputTextFlags_NoHorizontalScroll,cb)
    active=I.IsItemActive(ctx)
    if val==wrapped then
      current,mask=wrapped,marks
    elseif val~=current then
      text,mask=edit(current,mask,val)
      current=val
    end
    return text
  end
end
P.layout=soft
P.edit=edit
return P
