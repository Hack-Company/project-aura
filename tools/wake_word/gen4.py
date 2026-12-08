# Training data for the "Aura" wake word: Kokoro voices blended at random
# (a new synthetic speaker per clip), Italian IPA from the app's G2P.
import sherpa_onnx as so, numpy as np, random, sys, os
part, nparts, kind, count = int(sys.argv[1]), int(sys.argv[2]), sys.argv[3], int(sys.argv[4])
rng = random.Random(1000*part + (0 if kind=='pos' else 1))
K='/tmp/tts/kokoro-multi-lang-v1_0/'
V=np.fromfile(K+'voices.bin',dtype=np.float32).reshape(54,510,256)
tmp=f'/tmp/kws/voices-{kind}-{part}.bin'
lines=[l for l in open(f'/tmp/kws/{kind}.ipa' if kind in ('neg3','neg4','pos4') else f'/tmp/kws/{kind}2.ipa').read().split('\n') if l.strip()]
out=[]
batch=50
for b in range(0,count,batch):
    vb=V.copy()
    for s in range(54):
        ids=rng.sample(range(54),rng.choice([1,2,3])); w=np.random.default_rng(rng.randrange(1<<30)).dirichlet(np.ones(len(ids)))
        vb[s]=sum(wi*V[i] for wi,i in zip(w,ids))
    vb.tofile(tmp)
    tts=so.OfflineTts(so.OfflineTtsConfig(model=so.OfflineTtsModelConfig(kokoro=so.OfflineTtsKokoroModelConfig(model=K+'model.onnx',voices=tmp,tokens=K+'tokens.txt'),num_threads=1)))
    for k in range(min(batch,count-b)):
        ipa=rng.choice(lines); c=so.GenerationConfig(); c.sid=rng.randrange(54); c.speed=rng.uniform(0.8,1.3)
        c.phoneme_codepoints=[[ord(x) for x in ipa]]
        a=tts.generate('',c); x=np.array(a.samples,dtype=np.float32)
        n=len(x)*2//3; y=np.interp(np.arange(n)*1.5,np.arange(len(x)),x).astype(np.float32)
        if kind=='pos4':
            pre=ipa[:ipa.index('ˈaura')+5]+'.'; c.phoneme_codepoints=[[ord(q) for q in pre]]
            b=np.array(tts.generate('',c).samples,dtype=np.float32); env=np.abs(b)>0.02*np.abs(b).max()
            end=int(np.nonzero(env)[0][-1]*2/3); out.append((y,end))
        else: out.append(y)
    del tts
np.save(f'/tmp/kws/data/{kind}-{part}.npy', np.array(out, dtype=object), allow_pickle=True)
print('done',kind,part,len(out))
