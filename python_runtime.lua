-- Resolve once per panel. Launch only absolute paths, without a shell.
local r=reaper
local P={}
local selected
local function safe(path)
  return path and path:match('^%a:[\\/]') and not path:find('["%c]')
end

local function discover()
  local seen,launchers={},{}
  local fallback
  local function probe(path)
    if not safe(path) then return end
    local key=path:lower():gsub('/','\\')
    if seen[key] or key:match('\\microsoft\\windowsapps\\python3?%.exe$') then return end
    seen[key]=true
    if not r.file_exists(path) then return end
    -- Use the same isolated search path as both workers. Avoid importing
    -- the entire NumPy package on REAPER's UI thread.
    local code="import sys,importlib.util;print('CM_READY' if sys.version_info>=(3,10) and importlib.util.find_spec('numpy') else 'CM_BASE' if sys.version_info>=(3,10) else 'CM_OLD')"
    local out=r.ExecProcess('"'..path..'" -I -c "'..code..'"',1500) or ''
    if not out:match('^0%s') then return end
    if out:find('CM_READY',1,true) then return path end
    if out:find('CM_BASE',1,true) then fallback=fallback or path end
  end
  local override=os.getenv('CODEX_MIDI_PYTHON')
  if override and override~='' then
    local found=probe(override) or fallback
    if not found then error('Check CODEX_MIDI_PYTHON. Set it to the full path of Python 3.10+ python.exe.',0) end
    return found
  end
  local function launcher(dir)
    if safe(dir) and r.file_exists(dir..'\\py.exe') then launchers[dir:lower()]=dir end
  end
  local localApp=os.getenv('LOCALAPPDATA')
  launcher(os.getenv('SystemRoot'))
  if localApp then launcher(localApp..'\\Programs\\Python\\Launcher') end
  for part in (os.getenv('PATH') or ''):gmatch('[^;]+') do
    local dir=part:gsub('^"',''):gsub('"$',''):gsub('[\\/]+$','')
    if safe(dir) then
      local found=probe(dir..'\\python.exe') or probe(dir..'\\python3.exe')
      if found then return found end
      launcher(dir)
    end
  end
  for _,dir in pairs(launchers) do
    local out=r.ExecProcess('"'..dir..'\\py.exe" -0p',1500) or ''
    for line in out:gmatch('[^\r\n]+') do
      local found=probe(line:match('(%a:[\\/].-%.exe)%s*$'))
      if found then return found end
    end
  end
  local roots={localApp and localApp..'\\Programs\\Python' or '',os.getenv('ProgramFiles') or '',
    (os.getenv('SystemDrive') or 'C:')..'\\Python'}
  for _,root in ipairs(roots) do
    if root~='' then
      local i=0
      while true do
        local sub=r.EnumerateSubdirectories(root,i)
        if not sub then break end
        if sub:lower():match('^python3') then
          local found=probe(root..'\\'..sub..'\\python.exe')
          if found then return found end
        end
        i=i+1
      end
    end
  end
  if not fallback then error('Python 3.10+ unavailable. Install Python for Windows and restart REAPER. See the setup guide.',0) end
  return fallback
end

function P.command()
  if not selected then
    local exe=discover()
    local windowless=exe:gsub('%.exe$','w.exe')
    selected=r.file_exists(windowless) and windowless or exe
  end
  return '"'..selected..'" -I '
end
return P
