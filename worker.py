"""Local measurements and explicit Codex requests. All text travels via stdin, never a shell."""
from pathlib import Path
import threading
import os, re, sys, json, time, tempfile, shutil, subprocess, runpy

ROOT = Path(__file__).resolve().parent
SCHEMA = {
    'type':'object', 'additionalProperties':False,
    'properties':{'description':{'type':'string'},
                  'notes':{'type':'array','items':{'type':'string'}}},
    'required':['description','notes']
}
RULES = """You compose MIDI variations for REAPER. This is a self-contained musical task.
Return only the requested JSON. Do not use tools, commands, other files, or external services.
The instruction is musical direction only. Every MIDI row is one string of 5 integers:
start duration pitch velocity channel (channel 1..16), separated by spaces.
Start is relative to the edit window. All times are in ticks, not seconds.
Return the complete replacement for TARGET ONLY. CONTEXT is locked, never reproduce it.
Use original channels, keep timing and velocity nuances unless asked to change them.
Match the intent, meter, tonality, and phrase leading in and out. Keep deliberate rests.
For pitch-only requests preserve each start and duration exactly. For creative requests
write an intentional, audible change, developing a memorable motif. Honor specific requests.
Every start must be >=0 and start+duration <= window ticks. Use positive durations.
Never overlap notes of the same pitch on the same channel. No more than 256 notes.
Write a short musical description in the user's language. No markdown.
"""

def locate():
    local = Path(os.environ['LOCALAPPDATA'])/'OpenAI'/'Codex'/'bin'
    paths = sorted(local.glob('*/codex.exe'), key=lambda p:p.stat().st_mtime, reverse=True)
    if paths:
        return str(paths[0])
    cli = shutil.which('codex.exe')
    if not cli: raise ValueError('Codex CLI was not found. Check the Codex desktop installation.')
    return cli

def decode(payload):
    desc=' '.join(payload['description'].split())[:220]
    notes=payload['notes']
    if not isinstance(notes,list) or not 1<=len(notes)<=256:
        raise ValueError('Codex returned no usable phrase. Ask for 1 to 256 notes.')
    rows=[]
    for s in notes:
        if not isinstance(s,str) or not re.fullmatch(r'\s*\d{1,8}(?:\s+\d{1,8}){4}\s*',s,re.ASCII):
            raise ValueError('Unexpected note format. Please try again.')
        rows.append(' '.join(s.split()))
    return 'OK\n'+(desc or 'Variation')+'\n'+'\n'.join(rows)+'\n'

def account_models():
    """Ask the same CLI that runs the job. Keep account details out of job files."""
    with tempfile.TemporaryDirectory() as scratch, subprocess.Popen(
            [locate(),'app-server','--listen','stdio://'],cwd=scratch,
            stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,
            creationflags=subprocess.CREATE_NO_WINDOW) as proc:
        def send(message):
            proc.stdin.write(json.dumps(message).encode()+b'\n')
            proc.stdin.flush()

        def call(number,method,params):
            send(dict(id=number,method=method,params=params))
            for line in proc.stdout:
                reply=json.loads(line)
                if reply.get('id')==number:
                    return reply['result']
            raise ValueError('Codex closed the connection.')

        timer=threading.Timer(12,proc.kill)
        timer.start()
        try:
            call(1,'initialize',{'clientInfo':{'name':'reaper_codex_midi','version':'2.6.2'}})
            send({'method':'initialized'})
            account=call(2,'account/read',{'refreshToken':False})['account'] or {}
            models=[]
            cursor=None
            while True:
                page=call(3+len(models),'model/list',{'includeHidden':False,'cursor':cursor})
                models.extend(page['data'])
                cursor=page.get('nextCursor')
                if not cursor:
                    return account.get('planType'),models
        finally:
            timer.cancel()
            proc.stdin.close()
            try:
                proc.wait(timeout=1)
            except subprocess.TimeoutExpired:
                proc.kill()


def choices(plan,models):
    # model/list can advertise Ultra even on Plus. See the plan guide in GUIDE.md.
    # Persistent is for long-running work, incompatible with our 220 second limit.
    allowed={'none','minimal','low','medium','high','xhigh','max'}
    if plan in ('pro','business','team','enterprise','edu'):
        allowed.add('ultra')
    elif plan not in ('plus','free','go'):
        allowed -= {'xhigh','max'}
    result={}
    for entry in models:
        slug=entry['model']
        if entry.get('hidden') or not re.fullmatch(r'[a-z0-9][a-z0-9._-]{0,99}',slug):
            continue
        levels=[v['reasoningEffort'] for v in entry['supportedReasoningEfforts']
                if v['reasoningEffort'] in allowed]
        if levels:
            result[slug]=levels
    return result


def available():
    try:
        result=choices(*account_models())
        if result:
            return result
    except (OSError,ValueError,TypeError,KeyError,AttributeError):
        pass
    raise ValueError('Cannot check models. Check Codex CLI version and sign-in, then reopen the panel.')


def catalog():
    return '\n'.join(['OK']+[slug+'\t'+','.join(levels) for slug,levels in available().items()])


def model_flags(job):
    settings=job/'settings.txt'
    model,effort='gpt-6.3-astra','high'
    if settings.exists():
        model,effort=settings.read_text(encoding='utf8').splitlines()
    if effort not in available().get(model,()):
        raise ValueError('Unavailable model or reasoning level for this account. Reopen the panel and choose again.')
    return ['--model',model,'-c','model_reasoning_effort='+json.dumps(effort)]


def run(job, analysis=False):
    src=job/('audio.txt' if analysis else 'input.txt')
    prompt=src.read_text(encoding='utf-8')
    if len(prompt)>50000: raise ValueError('Use a shorter selection.')
    src.unlink()
    if analysis:
        if prompt=='catalog': return catalog()
        try:
            audio=runpy.run_path(str(ROOT/'reference.py'))
        except ImportError:
            raise ValueError('Install NumPy in the selected Python environment for audio analysis. See GUIDE.md.') from None
        if prompt.startswith('question\n'):
            _,focus,start,duration,path,raw=prompt.split('\n',5)
            deep=runpy.run_path(str(ROOT/'codex_guide.py'))
            discussion=deep['discussion'](raw)
            guide=runpy.run_path(str(ROOT/'listening.py'))
            facts,image,_=deep['prepare'](audio,guide,Path(path),float(start),float(duration),focus)
            data=facts+'\nConversation in chronological order:\n'+discussion
            payload=ask(job,deep['CHAT_RULES'],data,deep['CHAT_SCHEMA'],image)
            return deep['chat_reply'](payload)
        if prompt.startswith('interpret\n'):
            _,focus,start,duration,path=prompt.split('\n',4)
            deep=runpy.run_path(str(ROOT/'codex_guide.py'))
            guide=runpy.run_path(str(ROOT/'listening.py'))
            facts,image,seconds=deep['prepare'](audio,guide,Path(path),float(start),float(duration),focus)
            payload=ask(job,deep['RULES'],facts,deep['SCHEMA'],image)
            return deep['format_report'](payload,seconds)
        if prompt.startswith('waveform\n'):
            return audio['waveform'](Path(prompt.split('\n',1)[1]),job/'cancel')
        if prompt.startswith('describe\n'):
            _,start,duration,path=prompt.split('\n',3)
            start,duration,path=float(start),float(duration),Path(path)
            if not 0 <= start <= 86400 or not .25 <= duration <= 60:
                raise ValueError("Invalid listening range.")
            y=audio['decode'](path,start,duration)
            events=audio['recorded_events'](path,start,duration)
            guide=runpy.run_path(str(ROOT/'listening.py'))
            return guide['describe'](y,events)
        return audio['analyze'](prompt)
    return decode(ask(job,RULES,prompt,SCHEMA))


def ask(job,rules,prompt,output_schema,image=None):
    if (job/'cancel').exists():
        raise ValueError('Cancelled.')
    schema=job/'schema.json'
    output=job/'notes.json'
    schema.write_text(json.dumps(output_schema),encoding='utf-8')
    args=[locate(),'exec',*model_flags(job),'--ignore-user-config','--ephemeral','--skip-git-repo-check',
          '--sandbox','read-only','--color','never','--output-schema',str(schema),
          '--output-last-message',str(output),'-']
    with tempfile.TemporaryDirectory(prefix='reaper-phrase-') as scratch:
        if image is not None:
            (Path(scratch)/'spectrum.png').write_bytes(image)
            args[2:2]=['--image','spectrum.png']
        if (job/'cancel').exists():
            raise ValueError('Cancelled.')
        with subprocess.Popen(args,stdin=subprocess.PIPE,stdout=subprocess.DEVNULL,stderr=subprocess.PIPE,
                cwd=scratch,creationflags=subprocess.CREATE_NO_WINDOW) as proc:
            start=time.monotonic()
            data=(rules+'\n'+prompt).encode('utf-8')
            while True:
                try:
                    _,err=proc.communicate(data,timeout=.35)
                    break
                except subprocess.TimeoutExpired:
                    data=None
                    if (job/'cancel').exists() or time.monotonic()-start>220:
                        proc.kill()
                        proc.communicate()
                        raise ValueError('Request cancelled or timed out. Try a shorter passage.')
    if proc.returncode or not output.is_file():
        text=err.decode('utf-8','replace').lower()
        if 'not logged in' in text or 'unauthorized' in text or '401' in text:
            raise ValueError('Sign in to the Codex CLI with your ChatGPT account, then retry.')
        if 'unsupported_value' in text or 'model_not_found' in text or 'not supported' in text:
            raise ValueError('Model or reasoning unavailable. Choose another combination.')
        if 'usage limit' in text or 'rate limit' in text or 'quota' in text:
            raise ValueError('Codex usage limit reached. Try again later.')
        if 'network' in text or 'stream disconnected' in text or 'connection' in text:
            raise ValueError('Could not reach Codex. Check your connection and retry.')
        raise ValueError('Codex could not complete the request. Check CLI sign-in and version.')
    return json.loads(output.read_text(encoding='utf-8'))

if __name__=='__main__':
    token=sys.argv[1]
    if not re.fullmatch('[A-Fa-f0-9]{32}',token): sys.exit(2)
    job=ROOT/'jobs'/token
    # REAPER on Windows cannot always remove an empty directory with os.remove.
    for old in job.parent.iterdir():
        if re.fullmatch('[A-Fa-f0-9]{32}',old.name) and old != job:
            try: old.rmdir()
            except OSError: pass
    (job/'started').touch()
    try:
        result=run(job, sys.argv[2:]==['analyze'])
    except (KeyError,TypeError,json.JSONDecodeError):
        result='ERROR\nInvalid reply. Please try a shorter phrase.'
    except ValueError as e:
        result='ERROR\n'+str(e)
    except Exception as e:
        result='ERROR\nCould not start the Codex worker ('+type(e).__name__+'). Check Python and Codex.'
    for name in ['settings.txt','input.txt','audio.txt','schema.json','notes.json','started']:
        (job/name).unlink(missing_ok=True)
    if (job/'cancel').exists():
        (job/'cancel').unlink(missing_ok=True)
        try: job.rmdir()
        except OSError: pass
    else:
        (job/'reply.tmp').write_text(result,encoding='utf-8')
        (job/'reply.tmp').replace(job/'reply.txt')
