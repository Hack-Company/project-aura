import sys; sys.path.insert(0,'/tmp/kws')
import numpy as np, feats
r=np.random.default_rng(5)
pos=[x for p in [0,1,2] for x in np.load(f'/tmp/kws/data/pos4-{p}.npy',allow_pickle=True)]
neg=[x for p in [0,1,2] for x in np.load(f'/tmp/kws/data/neg4-{p}.npy',allow_pickle=True)]
bg=[x for x in np.load('/tmp/kws/data/neg-0.npy',allow_pickle=True)]
XP=[]
for x,end in pos:
    for a in range(2):
        y=feats.rng_aug(np.concatenate([np.zeros(28000,np.float32),x,np.zeros(4000,np.float32)]),r)
        e=feats.stream_emb(y); end2=28000+end
        for k in range(15,len(e)):
            t=12512+1280*k
            if 0<=t-end2<=0.32*16000: XP.append(e[k-15:k+1])
XN=[]
for x in neg:
    for a in range(3):
        XN.extend(feats.neg_windows(x,r,bg[r.integers(len(bg))]))
np.save('/tmp/kws/Xp4.npy',np.stack(XP).astype(np.float32)); np.save('/tmp/kws/Xn4.npy',np.stack(XN).astype(np.float32))
print(len(XP),len(XN))
