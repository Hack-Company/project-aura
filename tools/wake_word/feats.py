import numpy as np, onnxruntime as ort
so=ort.SessionOptions(); so.intra_op_num_threads=4
MEL=ort.InferenceSession('/tmp/oww/melspectrogram.onnx',so)
EMB=ort.InferenceSession('/tmp/oww/embedding_model.onnx',so)
def mel(x):  # x float -1..1 at 16k
    m=MEL.run(None,{'input':(x*32767).astype(np.float32)[None,:]})[0]
    return np.squeeze(m)/10+2   # (frames,32), 1 frame = 10 ms
def emb(m):  # all windows of 76 frames, hop 8
    if len(m)<76: m=np.pad(m,((76-len(m),0),(0,0)),constant_values=m.min() if len(m) else 0)
    idx=range(0,len(m)-76+1,8)
    w=np.stack([m[i:i+76] for i in idx])[...,None].astype(np.float32)
    out=[]
    for i in range(0,len(w),256): out.append(EMB.run(None,{'input_1':w[i:i+256]})[0].reshape(-1,96))
    return np.concatenate(out)  # (n,96), one per 80 ms
def rng_aug(x,r,bg=None):
    x=x*r.uniform(0.3,1.0)
    if r.random()<0.5:  # small room reverb
        n=int(r.uniform(0.05,0.3)*16000); ir=r.standard_normal(n)*np.exp(-np.arange(n)/(n/5)); ir[0]=1
        x=np.convolve(x,ir/np.abs(ir).sum()*3)[:len(x)]
    p=np.mean(x**2)+1e-9
    noise=r.standard_normal(len(x)); 
    if r.random()<0.5: noise=np.cumsum(noise); noise-=np.convolve(noise,np.ones(400)/400,'same')
    snr=r.uniform(5,30); x=x+noise*np.sqrt(p/((np.mean(noise**2)+1e-9)*10**(snr/10)))
    if bg is not None and r.random()<0.3:
        b=bg[:len(x)]; b=np.pad(b,(0,len(x)-len(b))); x=x+b*np.sqrt(p/((np.mean(b**2)+1e-9)*10**(r.uniform(8,20)/10)))
    return np.clip(x,-1,1).astype(np.float32)
def pos_windows(x,r,bg=None,aug=True):
    # word ends 0-300 ms before the end of a 2 s window
    pre=int(r.uniform(1.2,2.0)*16000); post=int(r.uniform(0,0.3)*16000)
    y=np.concatenate([np.zeros(max(pre-len(x),0)+16000,np.float32),x,np.zeros(post,np.float32)])
    if aug: y=rng_aug(y,r,bg)
    e=stream_emb(y); return e[-16:]
def neg_windows(x,r,bg=None,aug=True):
    y=np.concatenate([np.zeros(int(1.5*16000),np.float32),x,np.zeros(int(0.5*16000),np.float32)])
    if aug: y=rng_aug(y,r,bg)
    e=stream_emb(y); return np.stack([e[i-16:i] for i in range(16,len(e)+1)]) if len(e)>=16 else np.zeros((0,16,96),np.float32)

def stream_emb(y):
    """Exactly what the app computes: every 1280 samples, mel of the last
    12512 samples -> last 76 frames -> one embedding."""
    ends=list(range(12512,len(y)+1,1280))
    if not ends: return np.zeros((0,96),np.float32)
    W=np.stack([y[e-12512:e] for e in ends])*32767
    out=[]
    for i in range(0,len(W),64):
        m=MEL.run(None,{'input':W[i:i+64].astype(np.float32)})[0]  # (b,1,frames,32)
        m=m.reshape(len(W[i:i+64]),-1,32)[:,-76:,:]/10+2
        out.append(EMB.run(None,{'input_1':m[...,None].astype(np.float32)})[0].reshape(-1,96))
    return np.concatenate(out)
