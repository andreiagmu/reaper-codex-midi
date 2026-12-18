"""On-demand listening notes. All inference stays local and is independent of generation."""
import numpy as np

RATE = 12000
PCS = "C C# D Eb E F F# G Ab A Bb B".split()
TYPES = [("", (0,4,7)), ("m", (0,3,7)), ("dim", (0,3,6)),
         ("7", (0,4,7,10)), ("maj7", (0,4,7,11)), ("m7", (0,3,7,10))]
KEYS = [(root,mode,np.roll(profile,root)) for root in range(12) for mode,profile in (
    ("major", [6.35,2.23,3.48,2.33,4.38,4.09,2.52,5.19,2.39,3.66,2.29,2.88]),
    ("minor", [6.33,2.68,3.52,5.38,2.60,3.53,2.54,4.75,3.98,2.69,3.34,3.17]))]
CHORDS = [(root,name,(root+np.array(offsets))%12)
          for root in range(12) for name,offsets in TYPES]


def pitch_name(k):
    return PCS[k%12]+str(k//12-1)


def spectrum(y):
    """50 ms hop. Weight resolved peaks, discount likely upper partials."""
    size,hop=2880,600
    frames=np.lib.stride_tricks.sliding_window_view(np.pad(y,(size//2,size//2)),size)[300::hop]
    win=np.hanning(size)
    pitch=np.zeros((len(frames),128))
    for i in range(0,len(frames),64):
        mag=abs(np.fft.rfft(frames[i:i+64]*win,n=8192))
        sub=mag[:,30:1400]
        row,k=np.where((sub>mag[:,29:1399]) & (sub>=mag[:,31:1401]) &
                       (sub>.115*mag.max(axis=1,keepdims=True)))
        k+=30
        a,b,c=mag[row,k-1],mag[row,k],mag[row,k+1]
        freq=(k+.5*(c-a)/np.maximum(2*b-a-c,1e-9))*RATE/8192
        note=np.rint(69+12*np.log2(freq/440)).astype(int)
        np.maximum.at(pitch,(i+row,note),b)
    pitch[pitch < pitch.max()*.017]=0
    clean=pitch.copy()
    for n in [12,19,24,28,31,34,36]:
        clean[:,n:]=np.maximum(0,clean[:,n:]-.48*pitch[:,:-n])
    return clean


def onsets(y):
    frames=np.lib.stride_tricks.sliding_window_view(y,720)[::120]
    mag=abs(np.fft.rfft(frames*np.hanning(720),axis=1))
    level=10*np.log10((mag**2).sum(axis=1)+1e-10)
    active=level[level>level.max()-38]
    dynamics=np.percentile(active,90)-np.percentile(active,10)
    power=(mag**2).sum(axis=0)
    bright=100*power[90:].sum()/power.sum()
    bass=100*power[:12].sum()/power.sum()
    flux=np.maximum(0,np.diff(mag,axis=0)).sum(axis=1)
    flux=np.convolve(flux,[.25,.5,.25],mode='same')
    gate=max(np.median(flux)*1.8,flux.max()*.07,np.percentile(flux,90)*.65,mag.sum(axis=1).max()*.025)
    peaks=np.where((flux[1:-1]>flux[:-2]) & (flux[1:-1]>=flux[2:]) & (flux[1:-1]>gate))[0]+1
    attacks=[]
    for k in peaks:
        if not attacks or k-attacks[-1]>=9:
            attacks.append(k)
        elif flux[k]>flux[attacks[-1]]:
            attacks[-1]=k
    return np.array(attacks)/100,bright,bass,dynamics,len(active)/len(level)


def pulse(attacks,seconds):
    if seconds<3.5 or len(attacks)<5 or np.ptp(attacks)<2.4:
        return None
    # Test whether recurrent attacks fall on a common grid, also across offbeats.
    times=attacks[:600]
    bpms=np.arange(55,201)
    periods=60/bpms
    gaps=np.diff(times)
    cycle=times[None,:]/periods[:,None]
    align=abs(np.exp(2j*np.pi*cycle).mean(axis=1))
    repeat=np.zeros(len(bpms))
    for i,w in [(1,1),(2,.48),(3,.18)]:
        target=times[None,:]+i*periods[:,None]
        j=np.searchsorted(times,target)
        err=np.minimum(abs(times[np.minimum(j,len(times)-1)]-target),abs(times[j-1]-target))
        repeat+=w*np.exp(-.5*(err/.036)**2).mean(axis=1)
    direct=np.exp(-.5*((gaps[None,:]-periods[:,None])/.04)**2).mean(axis=1)
    score=(repeat+.65*align+.45*direct)*np.exp(-.46*np.log(bpms/108)**2)
    k=score.argmax()
    if bpms[k]>=150:
        half=round(bpms[k]/2)-55
        if repeat[half]>.75 and repeat[half]>.72*repeat[k] and direct[k]<.66:
            k=half
    if score[k]<.68 or (align[k]<.32 and repeat[k]<.8):
        return None
    return int(bpms[k])


def harmony(pc,pitches,bpm,exact):
    """Pool over short windows or pairs of beats. Require independent evidence for every chord tone."""
    spans=[]
    step=10 if exact or len(pc)<100 else (2400/bpm if bpm else 20)
    for boundary in np.arange(0,len(pc)-.5,step):
        i=round(boundary)
        block=pc[i:round(boundary+step)]
        low=pitches[i:i+len(block),:54].sum(axis=0)
        bass=np.pad(low,(0,6)).reshape(-1,12).sum(axis=0)
        bass=bass/max(1e-7,bass.max(),.12*pitches[i:i+len(block)].sum())
        v=block.mean(axis=0)+.32*bass
        if v.max()<.02:
            continue
        v=v/v.max()
        support=(block>block.max(axis=1,keepdims=True)*.14).sum(axis=1)
        if np.mean(support>=3)<.35:
            continue
        candidates=[]
        for root,kind,tones in CHORDS:
            weights=v[tones]
            if (weights.min()<.13 or weights[0]<.28 or weights.sum()<.49*v.sum()
                    or (len(tones)==4 and (weights.min()<.20 or weights[-1]<.32))):
                continue
            score=weights.sum()-.31*(len(tones)-3)+.34*bass[root]+.22*weights[0]+.15*weights.min()
            candidates.append((score,root,kind,tones))
        if not candidates:
            continue
        _,root,kind,tones=max(candidates,key=lambda x:x[0])
        if spans and spans[-1][2:4]==[root,kind] and spans[-1][1]>=i-5:
            spans[-1][1]=i+len(block)
        else:
            spans.append([i,i+len(block),root,kind,tones])
    return spans


def key_of(pc,spans):
    v=pc.sum(axis=0)
    if len(pc)<60 or (v>v.max()*.09).sum()<5:
        return None,None
    v=np.sqrt(v)
    v-=v.mean()
    if np.linalg.norm(v)<1e-6:
        return None,None
    scores=[]
    for root,mode,profile in KEYS:
        prof=profile-profile.mean()
        corr=v@prof/(np.linalg.norm(v)*np.linalg.norm(prof))
        tonic='m' if mode=='minor' else ''
        scale=[0,2,4,5,7,9,11] if mode=='major' else [0,2,3,5,7,8,10]
        quality=.23*v[(root+np.array(scale))%12].sum()/np.linalg.norm(v)
        for a,b,k,kind,_ in spans:
            if k==root and (kind=='m' or kind=='m7')==(tonic=='m'):
                quality+=.14*(b-a)/len(pc)+.06*(a==0)+.08*(b==len(pc))
        scores.append((corr+quality,root,mode))
    first,second=sorted(scores,reverse=True)[:2]
    if first[0]<.43:
        return None,None
    return first[1:],second[1:] if first[0]-second[0]<.12 else None


def degree(key,root,kind):
    if not key:
        return ''
    interval=(root-key[0])%12
    name='I bII II bIII III IV #IV V bVI VI bVII VII'.split()[interval]
    if key[1]=='minor' and interval in (3,8,10):
        name=name[1:]
    if kind in ('m','m7','dim'):
        name=name.lower()
    return name+('7' if kind=='m7' else '' if kind=='m' else kind)


def describe(y,events):
    seconds=len(y)/RATE
    attacks,bright,bass,dynamics,fill=onsets(y)
    if events:
        pitches=np.zeros((round(seconds*20),128))
        for a,b,k,v in events:
            i=min(len(pitches)-1,a//50)
            pitches[i:max(i+1,round(b/50)),k]=.5+v/254
        times=sorted({a for a,_,_,_ in events})
        attacks=np.array([t for i,t in enumerate(times) if not i or t-times[i-1]>55])/1000
    else:
        pitches=spectrum(y)
    bpm=pulse(attacks,seconds)
    density=len(attacks)/seconds
    pc=np.pad(pitches,((0,0),(0,4))).reshape(len(pitches),11,12).sum(axis=1)
    pc/=np.maximum(pc.max(axis=1,keepdims=True),1e-9)
    pitched=pc.sum(axis=1)>0
    tonal=pitched.mean()>.13 and (pc[pc>0].size/max(1,pitched.sum())<9)
    stacks=(pc>.24).sum(axis=1)
    layered=tonal and np.mean(stacks[pitched]>=(2 if events else 3))>.32
    spans=harmony(pc,pitches,bpm,bool(events)) if tonal else []
    key,alt=key_of(pc,spans) if tonal else (None,None)
    # Prefer the spelling of the corresponding letter in the chosen key.
    sharp='C C# D D# E F F# G G# A A# B'.split()
    flat='C Db D Eb E F Gb G Ab A Bb B'.split()
    spelled=flat if key and (key[0]+(3 if key[1]=='minor' else 0))%12 in (1,3,5,8,10) else sharp
    names=lambda pair: spelled[pair[0]]+' '+pair[1]
    values=pc.sum(axis=0)
    prominent=[spelled[i] for i in np.argsort(-values) if values[i]>.17*values.max()][:7]
    if key:
        keytext=names(key)+(' or '+names(alt)+' (ambiguous).' if alt else ' (estimate).')
    else:
        keytext='No clear key. Try a longer phrase with a cadence.'
    if tonal:
        keytext+=' Prominent tones include '+', '.join(prominent)+'.'
    speed='slow' if bpm and bpm<85 else 'brisk' if bpm and bpm>124 else 'moderate'
    pulse_text=(f'About {bpm} BPM, a {speed} pulse. Try tapping at half or double speed too.' if bpm else
                'Too short for a reliable tempo. Try 8 to 20 seconds.' if seconds<3.5 else
                'No reliable beat. Listen for a recurring accent before choosing a tempo.')
    if len(attacks)>1:
        pulse_text+=f' About {density:.1f} attacks per second (new sounds starting).'
    sparse=fill<.68
    busy=density>3.6
    vivid=bright>12
    soft=bright<2.5
    strong=dynamics>10
    dark=key and key[1]=='minor' and not alt
    light=key and key[1]=='major' and not alt
    motion=busy or (bpm and bpm>=125)
    if seconds<1.5:
        mood='A brief sound'
        why='Try a longer passage to hear how tension and release shape the mood.'
    elif not tonal and not bpm and not strong:
        mood='Diffuse and continuous'
        why='With little pitch or pulse to follow, changes in tone color become the focus.'
    elif motion and soft and not events and bpm and bpm<115 and layered:
        mood='Gently bustling'
        why='Quick notes move over a slower pulse. Rounded attacks soften that motion, giving it energy without much urgency.'
    elif motion:
        mood='Restless and urgent' if dark else 'Playful and sparkling' if vivid or light else 'Animated and expectant'
        why=('Closely spaced attacks keep pulling the ear forward' if busy else 'The quick pulse gives the phrase momentum')
        why+=(', while the minor center adds tension.' if dark else ', with small gaps that give it bounce.' if sparse else '.')
    elif sparse:
        mood='Hesitant and reflective' if dark else 'Delicate and spacious'
        why='Gaps leave room for each sound to linger in memory before the next one arrives.'
    elif dark:
        mood='Wistful and intimate' if soft else 'Pensive and unsettled'
        why='The minor center and room between attacks let the harmony linger.'
    elif light:
        mood='Open and luminous' if vivid else 'Warm and reassuring'
        why='A major center gives the ear a point of rest. The unhurried attacks make it easy to settle there.'
    elif strong:
        mood='Expressive and searching'
        why='Contrasts between quieter and louder moments give the phrase a sense of breathing.'
    else:
        mood='Calm and suspended' if soft else 'Clear and poised'
        why='The relatively even level and widely spaced attacks leave attention on the tone itself.'
    color='bright, with a crisp edge' if vivid else 'rounded, with little high-frequency bite' if soft else 'balanced, with some upper sparkle'
    texture='Layered pitches overlap' if layered else 'A single pitch often stands out' if tonal else 'Few stable pitches stand out'
    texture+=('. Spaces separate the gestures.' if sparse else '. Sound fills most of the phrase.')
    if events:
        velocities=[v for _,_,_,v in events]
        texture+=f' Played velocities range from {min(velocities)} to {max(velocities)} out of 127. Tone color comes from the preview synth.'
    else:
        texture+=' The sound is '+color+'.'
        if bass>45:
            texture+=' Low frequencies give it weight.'
    dynamics_text=('Wide contrasts' if strong else 'Gentle swells' if dynamics>4 else 'Fairly even level')
    texture+=f' {dynamics_text} (about {dynamics:.0f} dB between quiet and loud moments).'
    contour=''
    line=''
    if tonal and not layered and pitched.sum()>=5:
        notes=pitches[pitched].argmax(axis=1)
        lo,hi=np.percentile(notes,[8,92]).round().astype(int)
        if hi-lo<=1:
            contour='The strongest pitch stays near '+pitch_name(int(np.median(notes)))+'.'
            line='Use one returning anchor note and vary its length.'
        else:
            a,b,c=[np.median(s) for s in np.array_split(notes,3)]
            shape=('arches up and falls back' if b>max(a,c)+1 else 'dips and recovers' if b<min(a,c)-1
                   else 'rises overall' if c>a+1 else 'falls overall' if a>c+1 else 'returns to a similar register')
            contour=f'The strongest pitch {shape}. It mostly sits between {pitch_name(lo)} and {pitch_name(hi)}.'
            line='Write a fresh phrase that '+shape+' within a span of about '+str(hi-lo)+' semitones.'
    rows=[]
    for a,b,root,kind,tones in spans:
        label=spelled[root]+kind
        roman=degree(key,root,kind)
        rows.append((a*50,min(round(seconds*1000),b*50),label,roman,' '.join(spelled[t] for t in tones)))
    if rows:
        guide='Likely chord shapes. Tap one to hear that part of the recording.'
        if key:
            guide+=' Roman numerals show each root relative to '+names(key)+'. Lowercase indicates minor or diminished.'
    else:
        guide=('This sounds like a single line. Several chord progressions could fit it. Try adding a sustained bass note under the melody.'
               if tonal and not layered else 'No stable chord shapes stood out. Try a longer passage with clearer sustained harmony.')
    color_note=''
    harmony_idea=''
    for chord,span in zip(rows,spans):
        kind=span[3]
        extra=spelled[span[4][-1]]
        if kind=='maj7':
            color_note=f'In {chord[2]}, {extra} sits a half step below the root an octave up. That close interval can make a major chord feel tender or wistful.'
            harmony_idea='Let the melody brush a major seventh over a major chord, then resolve up by a half step.'
        elif kind=='m7':
            color_note=f'In {chord[2]}, adding {extra} to the minor triad gives the chord a softer, more open color. Compare it with the plain triad.'
            harmony_idea='Over a minor chord, let the melody linger on its seventh for a softer color.'
        elif kind=='7':
            color_note=f'In {chord[2]}, the third and seventh are a tritone apart. That six-semitone gap can create a strong pull toward the next chord.'
            harmony_idea='Build tension on a dominant seventh and let the melody resolve by step.'
        if color_note:
            break
    if key and not color_note:
        degrees=[row[3] for row in rows]
        if ('V','I') in zip(degrees,degrees[1:]) or ('V','i') in zip(degrees,degrees[1:]):
            color_note='The change from V to the home chord can feel like an arrival. Listen for a note rising a half step into the tonic.'
            harmony_idea='Save the clearest sense of arrival for a stepwise resolution into the home chord.'
        elif ('V','vi') in zip(degrees,degrees[1:]):
            color_note='V moves to vi instead of the expected I. This is called a deceptive resolution. It can keep a phrase moving past what sounds like an ending.'
            harmony_idea='Delay the feeling of arrival by leaning into a minor color before the final resolution.'
    if len(rows)>1 and rows[0][2]!=rows[1][2]:
        shared=[spelled[k] for k in spans[0][4] if k in spans[1][4]]
        listen=('Listen for '+', '.join(shared)+' across the first two chords. Shared notes can make a change feel smooth.'
                if shared else 'Listen to the bass at the first change. Try singing its motion while the upper notes continue.')
        chord_prompt=('Link chords with common tones and move the other voices by small steps.' if shared else
                      'Emphasize chord changes with a moving bass and a clear upper line.')
    else:
        listen=('Listen for the gap after each attack. Compare the phrase with the same notes held longer.' if sparse else
                'Hum the strongest pitch, then notice when it moves away and whether it returns.' if tonal else
                'Tap only the strongest accents, then add the quieter sounds between them.')
        chord_prompt=''
    if color_note:
        listen=color_note+' '+listen
        chord_prompt=harmony_idea

    def rhythm_idea():
        if not tonal and not bpm and not len(attacks):
            return 'Let the texture evolve gradually without a strong beat.'
        if bpm:
            return (f'Keep a {speed} feel like {bpm} BPM, adapted to the project tempo. '+
                    ('Use quick subdivisions.' if busy else 'Separate phrases with rests.' if sparse else 'Let the pulse breathe between accents.'))
        if busy:
            return 'Create momentum with quick groups of notes and a longer landing.'
        if sparse:
            return 'Leave short rests between gestures so each one has room to breathe.'
        return 'Let notes overlap gently and leave time for the harmony to settle.'

    ideas=[('Mood','Make the phrase feel '+mood.lower()+'.') if seconds>=1.5 else None,
           ('Rhythm',rhythm_idea()),
           ('Contour',line),('Harmony',chord_prompt),
           ('Texture',('Build a shifting background with subtle changes of tone.' if not tonal else 'Layer a quieter sustained voice beneath the melody.' if layered else 'Keep one clear melodic line in front.')+
            (' Use crisp, short attacks.' if vivid and not events else ' Use gentle, connected attacks.' if soft and not events and not sparse else '')),
           ('Dynamics','Shape a swell toward the phrase peak and ease back.' if strong else 'Keep velocities close and give the main accents a small lift.')]
    fields={'key':keytext,'pulse':pulse_text,'mood':mood,'why':why,'texture':texture,
            'contour':contour,'guide':guide,'listen':listen}
    lines=['OK']+[f'{k}\t{v}' for k,v in fields.items() if v]
    lines+=['chord\t'+'\t'.join(map(str,row)) for row in rows if row[1]>row[0]]
    lines+=['idea\t'+'\t'.join(pair) for pair in ideas if pair and pair[1]]
    return '\n'.join(lines)+'\n'


