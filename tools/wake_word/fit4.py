import sys; sys.path.insert(0,'/tmp/kws')
import numpy as np, torch, torch.nn as nn
from fit_model import Net
torch.manual_seed(0)
Xc=np.concatenate([np.load('Xcont.npy'),np.load('Xp4.npy')]); Xh=np.concatenate([np.load('Xhard.npy'),np.load('Xn4.npy')]); X=np.concatenate([np.load('Xtr.npy'),Xh,Xc]); Y=np.concatenate([np.load('Ytr.npy'),np.zeros(len(Xh),np.float32),np.ones(len(Xc),np.float32)])
X=torch.tensor(X); Y=torch.tensor(Y)
net=Net(); opt=torch.optim.AdamW(net.parameters(),1e-3,weight_decay=1e-2)
npos=Y.sum().item(); nneg=len(Y)-npos
def train(epochs,W):
    for ep in range(epochs):
        perm=torch.randperm(len(X)); tot=0
        for i in range(0,len(X),512):
            b=perm[i:i+512]; logit=net(X[b])
            loss=(nn.functional.binary_cross_entropy_with_logits(logit,Y[b],reduction='none')*W[b]).sum()/len(b)
            opt.zero_grad(); loss.backward(); opt.step(); tot+=loss.item()
        print('ep',ep,round(tot,2),flush=True)
W=torch.where(Y>0, torch.tensor(1.0), torch.tensor(npos/nneg*6))
train(25,W)
# hard-negative mining: boost negatives the net still scores high
with torch.no_grad(): p=torch.sigmoid(torch.cat([net(X[i:i+4096]) for i in range(0,len(X),4096)]))
hard=(Y==0)&(p>0.2); print('hard negatives',int(hard.sum()))
W=torch.where(hard, W*8, W)
train(15,W)
torch.save(net.state_dict(),'aura_kws4.pt')
