-- Shared by the MIDI editor and the listening guide. Settings belong to the
-- active project. Only the model catalog is shared across projects.
local M={}
local default='gpt-6.3-astra'
local choices,order,preferred
-- Prefer capability over speed, then the newest version in the same family.
local families={astra=4,sol=3,terra=2,luna=1}
local function bestModel()
  if choices[default] then return default end
  local best,rank,major,minor=order[1],0,0,0
  for _,model in ipairs(order) do
    local a,b,family=model:match('^gpt%-(%d+)%.?(%d*)%-(%a+)$')
    local score=families[family]
    a,b=tonumber(a),tonumber(b) or 0
    if score and (score>rank or (score==rank and (a>major or (a==major and b>minor)))) then
      best,rank,major,minor=model,score,a,b
    end
  end
  return best
end
local names={low='Low',medium='Medium',high='High',xhigh='Extra high',max='Max',
  ultra='Ultra',minimal='Minimal',none='None'}
-- Catalog ordering varies. Prefer the closest lower level before any higher one.
local preference={'high','medium','low','minimal','none','xhigh','max','ultra'}
local function contains(list,option)
  for _,v in ipairs(list) do if v==option then return true end end
end
function M.select(model,effort)
  M.model=model or default
  M.effort=effort or 'high'
  if not choices then return end
  if not choices[M.model] then M.model=preferred end
  local options=choices[M.model]
  if options and not contains(options,M.effort) then
    for _,level in ipairs(preference) do
      if contains(options,level) then M.effort=level break end
    end
  end
end
M.select()
function M.update(engine)
  if not M.started then
    M.started=true
    local ok,job=pcall(engine.catalog)
    if ok then M.job=job end
  end
  if not M.job then return end
  local ok,reply=pcall(engine.poll,M.job)
  if ok and not reply then return end
  M.job=nil
  if not ok then return end
  choices,order={},{}
  for model,levels in reply:gmatch('([%w_.-]+)\t([a-z,]+)') do
    local options={}
    for level in levels:gmatch('[a-z]+') do
      if names[level] and not contains(options,level) then options[#options+1]=level end
    end
    if #options>0 then
      if not choices[model] then order[#order+1]=model end
      choices[model]=options
    end
  end
  if #order==0 then choices=nil return end
  preferred=bestModel()
  M.select(M.model,M.effort)
end

local function label(model)
  return (model:gsub('^gpt%-','GPT '):gsub('%-(%a)',function(c)return ' '..c:upper() end))
end
function M.draw(I,ctx,width,locked)
  if not choices then
    if M.job then I.Text(ctx,'Checking Codex models...')
    elseif I.Button(ctx,'Retry Codex model check') then M.started=false end
    return false
  end
  local left=math.floor((width-8)*.58)
  I.BeginDisabled(ctx,locked)
  I.Text(ctx,'Model')
  I.SameLine(ctx,left+8)
  I.Text(ctx,'Reasoning')
  local popup=false
  I.SetNextItemWidth(ctx,left)
  if I.BeginCombo(ctx,'##model',label(M.model)) then
    popup=true
    for _,model in ipairs(order) do
      if I.Selectable(ctx,label(model)..'###model_'..model,model==M.model) then M.select(model,M.effort) end
    end
    I.EndCombo(ctx)
  end
  I.SameLine(ctx)
  I.SetNextItemWidth(ctx,-1)
  if I.BeginCombo(ctx,'##effort',names[M.effort] or M.effort) then
    popup=true
    for _,level in ipairs(choices[M.model]) do
      if I.Selectable(ctx,names[level]..'###effort_'..level,level==M.effort) then M.effort=level end
    end
    I.EndCombo(ctx)
  end
  I.EndDisabled(ctx)
  return popup
end
return M
