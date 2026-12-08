import sys; sys.path.insert(0,'/tmp/kws')
import torch, torch.nn as nn
from fit_model import Net
net=Net(); net.load_state_dict(torch.load('aura_kws4.pt')); net.eval()
class Prob(nn.Module):
    def __init__(s,n): super().__init__(); s.n=n
    def forward(s,x): return torch.sigmoid(s.n(x))
torch.onnx.export(Prob(net), torch.zeros(1,16,96), 'aura_it.onnx', input_names=['input'], output_names=['output'], opset_version=13, dynamo=False)
import onnxruntime as ort, numpy as np
print(ort.InferenceSession('aura_it.onnx').run(None,{'input':np.zeros((1,16,96),np.float32)}))
