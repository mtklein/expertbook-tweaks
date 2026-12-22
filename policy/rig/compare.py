import subprocess as sp,sys,time,json,os
S=os.environ['S']; seed,steps,screens=sys.argv[1:4]; limit=float(sys.argv[4]) if len(sys.argv)>4 else 55
LUA=os.environ['LUA']
run=lambda *a:sp.run(a,capture_output=True,text=True).stdout
ev=lambda x:run('hyprctl','eval',x)
ge=lambda x:ev("hl.dispatch(hl.dsp.event('shelf %s'))"%x)
ipc=lambda *a:run('qs','-p',S+'/qs','ipc','call','shelf',*a).strip()
SC={1:'HEADLESS-2',2:'HEADLESS-3'}
def clients(): return {c['title'][1]:c for c in json.loads(run('hyprctl','clients','-j')) if c['title'][:1]=='W'}
def look():
    cs=clients(); mons={m['id']:m['name'] for m in json.loads(run('hyprctl','monitors','-j'))}
    inv={v:k for k,v in SC.items()}
    out=[]
    for i in sorted(cs):
        c=cs[i]; at='shelf' if c['workspace']['name']=='special:shelf' else str(inv.get(mons.get(c['monitor']),'?'))
        out.append(i+':'+at+('F' if c['fullscreen'] else '')+('f' if c['floating'] and at!='shelf' and not c['fullscreen'] else ''))
    a=json.loads(run('hyprctl','activewindow','-j') or '{}'); f=a.get('title','--')[1:2] if a.get('title','')[:1]=='W' else '-'
    return ipc('state'),f,' '.join(out)
def do(n,i,d,sc,done,fl):
    ad=lambda:clients()[i]['address']
    if n=='open':
        sp.Popen(['ghostty','--gtk-single-instance=false','--title=W%s%s'%(i,'f' if fl=='true' else 't'),'-e','sleep','900'],stdout=sp.DEVNULL,stderr=sp.DEVNULL)
        for _ in range(40):
            time.sleep(.1)
            if i in clients(): break
    elif n=='close': ev("hl.dispatch(hl.dsp.window.close({window='address:%s'}))"%ad())
    elif n in('ask_full','leave_full'): ev("hl.dispatch(hl.dsp.window.fullscreen({window='address:%s',mode='fullscreen',action='%s'}))"%(ad(),'set' if n=='ask_full' else 'unset'))
    elif n=='activate':
        c=clients()[i]
        if c['workspace']['name']=='special:shelf': ge('return '+c['address'])
        else: ev("hl.dispatch(hl.dsp.focus({window='address:%s'}))"%c['address'])
    elif n=='cycle': ev('cycle_window()')
    elif n=='shelve_key': ipc('minimize')
    elif n=='swipe':
        ge('begin %s %s'%(d,ipc('middle',ad()) if i!='-' else '5 5')); time.sleep(.25); sg=1 if d in('right','down') else -1
        for x in(60,160,280): ge('move %d'%(x*sg)); time.sleep(.02)
        do.sg=sg
    elif n=='release':
        if done!='true': ge('move 0'); time.sleep(.05)
        ge('end %d done'%(200*do.sg) if done=='true' else 'end 0 cancelled')
    elif n=='pick': ipc('pick',ad())
    elif n=='look': ev("hl.dispatch(hl.dsp.focus({monitor='%s'}))"%SC[int(sc)])
    elif n=='screen_off': ev("hl.monitor({output='%s',disabled=true})"%SC[int(sc)])
    elif n=='screen_on': ev("hl.monitor({output='%s',mode='1440x900@60',position='%s',scale=1})"%(SC[int(sc)],'0x0' if sc=='1' else '1440x0'))
def same(g,w):
    g=(g[0],g[1],g[2].replace('shelfF','shelf')); return g[2]==w[2] and (w[0]=='mid' or g[0]==w[0]) and (w[0]!='plain' or g[1]==w[1])
def tidy():
    ge('move 0'); ge('end 0 cancelled'); time.sleep(.5)
    for _ in range(3):
        v=ipc('state')
        if v=='plain': return
        ipc('desktop' if v=='desktop' else v); time.sleep(.6)
tidy(); ev("hl.dispatch(hl.dsp.focus({monitor='HEADLESS-2'}))"); time.sleep(.2)
t0=time.time(); hist=[]; k=0
for l in run(LUA,os.path.dirname(os.path.abspath(__file__))+'/walk.lua',seed,steps,screens).splitlines():
    n,i,d,sc,done,fl,view,foc,wins=l.split('\t')
    if time.time()-t0>limit: break
    do(n,i,d,sc,done,fl); hist.append(' '.join(x for x in(n,i,d,sc,done if n=='release' else '-','float' if fl=='true' else '-') if x!='-'))
    want=(view,foc,wins); k+=1; end=time.time()+(2.8 if n.startswith('screen') else 1.8); time.sleep(.3)
    while True:
        got=look()
        ok=same(got,want)
        if ok or time.time()>end: break
        time.sleep(.12)
    if ok:
        time.sleep(.45); got=look(); ok=same(got,want)
    if not ok and foc=='-' and got[1]!='-' and same((got[0],'-',got[2]),want):
        print('seed',seed,'agrees for',k,'steps, then the core leaves the focus open and the compositor picks',got[1]); ok=None; break
    if not ok:
        print('seed',seed,'DIFFERS after',k,'steps:',' > '.join(hist[-9:])); print('  core',want); print('  real',got,ipc('dump')); break
if ok: print('seed',seed,'agrees for',k,'steps')
for c in clients().values(): ev("hl.dispatch(hl.dsp.window.close({window='address:%s'}))"%c['address'])
time.sleep(.6)
tidy()
