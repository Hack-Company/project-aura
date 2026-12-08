import sys; sys.path.insert(0,'/tmp/kws')
import numpy as np, torch, pickle, feats
from fit_model import Net
net=Net(); net.load_state_dict(torch.load('aura_kws.pt')); net.eval()
r=np.random.default_rng(42)
def sc(x):
    y=feats.rng_aug(np.concatenate([np.zeros(24000,np.float32),x,np.zeros(8000,np.float32)]),r)
    e=feats.stream_emb(y); w=np.stack([e[i-16:i] for i in range(16,len(e)+1)])
    with torch.no_grad(): return torch.sigmoid(net(torch.tensor(w))).numpy()
def trig(s,th,k=2):
    run=n=cool=0
    for v in s:
        if cool: cool-=1; continue
        run=run+1 if v>=th else 0
        if run>=k: n+=1; run=0; cool=12
    return n
P,N=pickle.load(open('audio.pkl','rb'))
sets={'test A (voci pure)':([x[3] for x in P],[x[3] for x in N]),
      'test B (miscele nuove)':(list(np.load('data/pos-3.npy',allow_pickle=True)),list(np.load('data/neg-3.npy',allow_pickle=True))+list(np.load('data/neg3-3.npy',allow_pickle=True)))}
for name,(pos,neg) in sets.items():
    ps=[sc(x) for x in pos]; ns=[sc(x) for x in neg]; mins=sum(len(x)+32000 for x in neg)/16000/60
    for th in (0.8,0.9,0.95,0.98):
        fa=sum(trig(s,th) for s in ns)
        print(f'{name} th={th}: recall {np.mean([trig(s,th)>0 for s in ps]):.1%}  FA {fa} in {mins:.0f} min = {fa/mins*60:.1f}/h',flush=True)
