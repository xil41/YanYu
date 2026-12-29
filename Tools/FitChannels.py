"""Offline channel calibration. No network, dictionary text or user data."""
import csv
from pathlib import Path
import numpy as np

with Path(__file__).with_name('ChannelCounts.csv').open(encoding='ascii') as stream:
    rows = csv.reader(stream)
    names = next(rows)[:-2]
    records = np.asarray(list(rows), dtype=np.int32)
features = np.repeat(records[:,:-2], records[:,-2] + records[:,-1], axis=0)
wins = np.repeat(np.tile([0,1],len(records)),records[:,-2:].ravel())
x=np.array(features,dtype=np.float64)
y=np.asarray(wins,dtype=np.int32)
assert x.shape==(15298,19) and y.sum()==1217
std=np.maximum(1,x.std(axis=0));x/=std
theta=np.zeros(x.shape[1])
for _ in range(16):
 p=1/(1+np.exp(-x@theta))
 w=p*(1-p)
 h=x.T@(x*w[:,None])+np.eye(len(theta))*4
 theta+=np.linalg.solve(h,(x.T@(y-p)-4*theta))
theta=np.round(theta/std*256).astype(int)
print(theta)

assert theta.tolist()==[140, 42, 920, -301, -160, 4, 11, -1, -94, -755, -398, 4, 122, 37, -98, -176, 227, 183, 0]
