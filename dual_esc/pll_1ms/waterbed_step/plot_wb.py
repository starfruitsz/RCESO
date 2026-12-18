from pathlib import Path
import csv
import numpy as np
from scipy.io import loadmat
import matplotlib
matplotlib.use('Agg')
import matplotlib.pyplot as plt
from matplotlib.font_manager import fontManager
p=Path(__file__).resolve().parent
if Path('C:/Windows/Fonts/msyh.ttc').exists(): fontManager.addfont('C:/Windows/Fonts/msyh.ttc')
plt.rcParams.update({'font.sans-serif':['Microsoft YaHei','Noto Sans CJK SC','DejaVu Sans'],'font.size':11,'axes.unicode_minus':False,'axes.spines.top':False,'axes.spines.right':False,'axes.spines.left':False,'axes.spines.bottom':False,'axes.labelcolor':'#283b4f','text.color':'#172d42','xtick.color':'#41576d','ytick.color':'#41576d'})
fig=plt.figure(figsize=(13,9.5),facecolor='#f5f8fb')
grid=fig.add_gridspec(3,2,left=.08,right=.97,top=.845,bottom=.105,hspace=.48,wspace=.19,height_ratios=[1.2,1,1])
axes=[fig.add_subplot(grid[0,:])]+[fig.add_subplot(grid[i,j]) for i in [1,2] for j in [0,1]]
titles=['搜索中心 / 初值（倍）','转速去均值 RMS（rpm）','统一评价值   $E_{12}+0.1E_{other}$','目标频率能量   $E_{12}$','其余频率能量   $E_{other}$']
colors=['#687790','#c37413','#945ab8','#007c78']
labels=['A   固定步长','B   固定步长 + 水床','C   非对称步长','D   非对称步长 + 水床']
rows=[]
for i in range(4):
    m=loadmat(p/f'wb_{i+1}.mat',squeeze_me=True)
    t,c,y,J,a,T,e,o=[m[k] for k in ['t','c','y','J','a','Tnom','e12','other']]
    assert len(t)==300001 and np.allclose(J,e+m['wb']*o)
    assert bool(m['adaptive'])==(i>=2) and abs(m['wb']-0.1*(i%2))<1e-7
    diff=np.diff(c);active=np.abs(diff)>1e-8;away=(c[:-1]-1)*diff>0
    expected=np.full(diff.shape,5e-5)
    if i>=2:expected[away]=np.maximum(5e-7,5e-5/(1+(c[:-1][away]-1)**2))
    err=np.max(np.abs(abs(diff[active])-expected[active]))
    print('step error',i,err,'moving seconds',np.sum(active)/1000)
    for lo,hi in [(15,300),(15,100),(100,200),(200,300),(270,300)]:
        sl=slice(lo*1000,hi*1000);v=y[sl]
        win=np.hanning(len(v));spec=2*np.abs(np.fft.rfft((v-v.mean())*win))/win.sum()
        f=np.fft.rfftfreq(len(v),.001)
        row=[chr(65+i),lo,hi,c[sl].min(),c[sl].max(),t[sl][c[sl].argmax()],c[hi*1000],v.mean(),v.std(),e[sl].mean(),o[sl].mean(),(e[sl]+.1*o[sl]).mean(),J[sl].mean(),100*np.mean(a[sl]!=360),f[spec.argmax()],spec.max(),spec[np.abs(f-5)<=.3].max(),spec[np.abs(f-10)<=.3].max()]
        rows.append(row)
        if hi-lo in (285,30): print(row[0],np.round(row[1:],4))
    opts=dict(color=colors[i],lw=2 if i==3 else 1.25,label=labels[i])
    axes[0].plot(t[::10],c[::10],**opts)
    vals=[y[:-1].reshape(300,-1).std(1)]+[w[:-1].reshape(300,-1).mean(1) for w in [e+.1*o,e,o]]
    for ax,v in zip(axes[1:],vals):ax.plot(np.arange(300)+.5,v,**opts)
for ax,title in zip(axes,titles):
    ax.set_title(title,loc='left',fontsize=12,pad=7,fontweight='bold')
    ax.grid(True,axis='y',color='#e4ebf1');ax.set_axisbelow(True)
    ax.set_xlim(0,300);ax.axvspan(0,15,color='#e7edf4')
    ax.set_xlabel('时间（s）',loc='right',labelpad=1,fontsize=10)
fig.text(.08,.943,'非对称步长与水床惩罚   /   300 秒闭环对照',fontsize=18,fontweight='bold')
fig.text(.08,.902,'300 rpm    /    MODE = 2    /    初值 160.925    /    水床权重 0 或 0.1',fontsize=11,color='#51697f')
fig.legend(*axes[0].get_legend_handles_labels(),loc='upper right',bbox_to_anchor=(.968,.973),ncol=2,frameon=False,fontsize=10)
fig.text(.08,.027,'灰色区为前 15 秒。下四图按 1 秒分段统计。能量由含测速噪声的信号计算，转速 RMS 使用机械转速。',fontsize=10,color='#51697f')
fig.savefig(p/'comparison.png',dpi=160)
with (p/'metrics.csv').open('w',encoding='utf-8-sig',newline='') as out:
    w=csv.writer(out);w.writerow('case start_s stop_s min_center peak_center peak_s end_center mean_rpm rms_ac E12 Eother common_score raw_cost angle_valid_pct peak_Hz peak_rpm peak5_rpm peak10_rpm'.split());w.writerows(rows)
fig,ax=plt.subplots(2,2,figsize=(12,7.2),facecolor='#f5f8fb')
fig.subplots_adjust(left=.075,right=.965,bottom=.14,top=.815,hspace=.5,wspace=.2)
for i in [0,3]:
    m=loadmat(p/f'wb_{i+1}.mat',squeeze_me=True)
    t,c,y=[m[k] for k in ['t','c','y']]
    opts=dict(color=colors[i],lw=1.8,label=labels[i])
    ax[0,0].plot(t[::20],c[::20],**opts)
    ax[0,1].plot(np.arange(300)+.5,y[:-1].reshape(300,-1).std(1),**opts)
    ax[1,0].plot(t[-601:],y[-601:],**opts)
    v=y[-30001:-1];w=np.hanning(len(v));spec=2*np.abs(np.fft.rfft((v-v.mean())*w))/w.sum()
    f=np.fft.rfftfreq(len(v),.001)
    ax[1,1].plot(f,spec,**opts)
    for j in [5,10]:
        ax[1,1].text(j+(.24 if i==0 else -.24),spec[j*30]+.12,f'{spec[j*30]:.2f}',color=colors[i],ha='left' if i==0 else 'right',fontsize=10)
for k,(z,title,xlim) in enumerate(zip(ax.flat,['搜索中心 / 初值（倍）','每秒转速去均值 RMS（rpm）','末段机械转速（rpm）','末 30 秒转速频谱（rpm，单边幅值）'],[(0,300),(0,300),(299.4,300),(0,15)])):
    z.set_title(title,loc='left',fontsize=12,pad=9,fontweight='bold')
    z.grid(True,axis='y',color='#e4ebf1');z.set_axisbelow(True);z.set_xlim(*xlim)
    z.set_xlabel('时间（s）' if k!=3 else '频率（Hz）',loc='right',labelpad=1,fontsize=10)
ax[1,1].set_ylim(0,14)
fig.text(.075,.935,'固定步长与组合方案   /   300 rpm 闭环仿真',fontsize=17,fontweight='bold')
fig.text(.075,.885,'搜索速率 0.05 /s，远离初值按 1 / (1 + δ²) 衰减，返回时保持原速率。',fontsize=11,color='#51697f')
fig.legend(*ax[0,0].get_legend_handles_labels(),loc='upper right',bbox_to_anchor=(.98,.98),ncol=1,frameon=False)
fig.text(.075,.031,'A 组未加水床惩罚，D 组水床权重为 0.1。末段频谱在 270 至 300 秒内去均值，采用 Hann 窗并校正相干增益。',fontsize=10,color='#51697f')
fig.savefig(p/'focus.png',dpi=160)
