import torch, torch.nn as nn
class Net(nn.Module):
    def __init__(s):
        super().__init__(); s.f=nn.Sequential(nn.Flatten(),nn.Linear(16*96,64),nn.LayerNorm(64),nn.ReLU(),nn.Linear(64,64),nn.ReLU(),nn.Linear(64,1))
    def forward(s,x): return s.f(x).squeeze(-1)
