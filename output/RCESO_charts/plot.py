"""Regenerate the six figures from the seven selected speed and cost windows."""
from pathlib import Path
import numpy as np
import pandas as pd
import matplotlib.pyplot as plt

out=Path(__file__).resolve().parent
df=pd.read_csv(out/'signals.csv')
m=pd.read_csv(out/'metrics.csv').iloc[:5]
ink='#183750';teal='#008477';orange='#cc592c'
plt.rcParams.update({'font.family':'Microsoft YaHei','axes.unicode_minus':False,'font.size':11,'axes.spines.top':False,'axes.spines.right':False,'axes.edgecolor':'#b1bdc8','text.color':ink,'axes.titlecolor':ink,'axes.labelcolor':ink,'xtick.color':ink,'ytick.color':ink,'axes.titlepad':10,'axes.titlelocation':'left'})
files=[]
for pll in [False,True]:
 if not pll:
  names=['NORC','NOADPT','TONLY','BONLY','BOTH'];colors=['#7c8a99','#355c93','#c77924','#9063ad',teal]
  st=70;data=[df[df.run==n][['Speed_fed_LPF_rpm','J_equ']].values for n in m.run]
  src='PLL_NEW    /    70–100 s    /    NORC、NOADPT 按 82 Hz，三个自适应组按 75 Hz 估算'
  bands=[(4.5,5.6),(9,11.2)];pair=[1,4]
 else:
  names=['NOPLL','PLL'];colors=['#355c93',teal];st=45;data=[df[df.run==n][['Speed_fed_LPF_rpm','J_equ']].values for n in ['NOPLL','PLL_MU_0.010']]
  src='PLL_MU_2    /    45–75 s    /    按 75 Hz 估算    /    PLL 步长 MU = 0.010'
  bands=[(g-w,g+w) for g,w in zip([5.1,10.2,15.3,20.4,25.5,7.83,19.77,27.6,35.47],[.5]*5+[.2,.2,.5,.2])]
  pair=[0,1]
 N=len(data);Y=[u[:,0]-u[:,0].mean() for u in data];J=np.array([u[:,1].reshape(30,-1).mean(1) for u in data])
 V=np.array([2*abs(np.fft.rfft(y))[:1126]/len(y) for y in Y]);f=np.arange(1126)/30
 vs=[V[:,(f>=a-1e-6)&(f<=b+1e-6)] for a,b in bands]
 amp=np.array([v.max(1) for v in vs]);rms=np.array([np.linalg.norm(v,axis=1)/2**.5 for v in vs])
 vals=[J.mean(1),np.array([y.std() for y in Y]),np.linalg.norm(rms[:2],axis=0)]
 if not pll:assert np.allclose(np.vstack(vals+[amp[0],amp[1]]),m.iloc[:,[7,6,12,9,11]].values.T)
 else:
  tab=pd.read_csv(out/'PLL_vs_NOPLL.csv').iloc[:9]
  assert np.allclose(amp,tab.iloc[:,4:6]) and np.allclose(rms,tab.iloc[:,7:9])
 def page(title,subtitle):
  fig=plt.figure(figsize=(14,8.5))
  fig.text(.054,.92,title,size=21,weight='bold');fig.text(.054,.864,subtitle,size=12,color=teal)
  fig.text(.054,.034,src,size=10,color='#50677c');fig.text(.944,.034,'%02d  /  06'%(len(files)+1),ha='right')
  return fig
 def save(name):
  for ax in fig.axes:ax.grid(axis='y',alpha=.22);ax.set_axisbelow(True)
  files.append(name+'.png');fig.savefig(out/files[-1],dpi=190);plt.close(fig)
 fig=page('双通道自适应的 J 和转速 RMS 在五组中最低' if not pll else '开启 PLL 后，J 降低 34.29%，转速 RMS 降低 35.26%',
 '相对 NOADPT，BOTH 的 J 降低 60.79%，一、二次合成 RMS 降低 48.90%。三个自适应组均开启 PLL。' if not pll else '双通道寻优，锁相每 10 ms 更新，解调周期为 1 ms。两组均使用控制器记录的 J。')
 ax=fig.add_axes([.075,.51,.88,.27])
 for j,c,l in zip(J,colors,names):ax.plot(st+.5+np.arange(30),j,lw=2,label=l,color=c)
 ax.set_xlim(st,st+30);ax.set_title('代价函数 J  ·  每秒均值');ax.set_xlabel('相对时间（s）')
 ax.legend(loc='lower right',bbox_to_anchor=(1,1),ncol=N,frameon=False)
 for k,(v,label) in enumerate(zip(vals,['J 均值','去偏转速 RMS（rpm）','1× 与 2× 合成 RMS（rpm）'])):
  ax=fig.add_axes([.075+.31*k,.129,.264,.237]);ax.set_title(label)
  bars=ax.bar(names,v,color=colors,width=.59);ax.set_ylim(0,max(v)*1.25);ax.tick_params(axis='x',labelsize=9)
  ax.bar_label(bars,fmt='%.1f' if k==0 else '%.3f',padding=4,fontsize=10)
 save('pll_summary' if pll else 'adapt_summary')
 fig=page('PLL 与 NOPLL 的转速波形' if pll else '双通道自适应与固定参数重复控制的转速波形','各组减去本段均值后平移至 300 rpm，保留原始波动。独立采集，曲线未做相位同步。')
 for k,(a,b) in enumerate([(st,st+30),(st+15,st+17)]):
  ax=fig.add_axes([.08,.525-.39*k,.88,.265])
  for i in pair:
   y=Y[i];ax.plot(st+np.arange(len(y))*30/len(y),y+300,color=colors[i],lw=1 if not k else 1.85,label=names[i],alpha=.84)
  ax.set_xlim(a,b);ax.set_ylabel('转速（rpm）');ax.set_title('30 s 全段' if not k else '中段放大  ·  2 s');ax.legend(ncol=2,frameon=False,loc='lower right',bbox_to_anchor=(1,1))
  if k:ax.set_xlabel('相对时间（s）')
 save('pll_speed' if pll else 'adapt_speed')

 if not pll:
  fig=page('双通道自适应降低了一次和二次频带的峰值','上排显示 NOADPT 与 BOTH 的单边幅值谱，下排比较五组频带内的最大幅值。频率分辨率为 0.033 Hz。')
  for k,(a,b) in enumerate(bands):
   ax=fig.add_axes([.074+k*.47,.526,.411,.264])
   for i in pair:ax.plot(f,V[i],color=colors[i],lw=1.8,label=names[i])
   ax.set_xlim(a,b);ax.set_ylim(0,6.3);ax.set_title(f'{k+1}× 候选频带（Hz）');ax.legend(frameon=False,loc='upper right');ax.set_ylabel('幅值（rpm）')
   ax=fig.add_axes([.074+k*.47,.125,.411,.265]);ax.set_title(f'{k+1}× 峰值（rpm）');ax.set_ylim(0,6.3)
   ax.bar_label(ax.bar(names,amp[k],color=colors,width=.62),fmt='%.3f',padding=3)
  save('adapt_frequency')
 else:
  fig=page('开启 PLL 后，一次频带减弱，二次峰值升高','二次峰值升高 44.83%，该频带 RMS 升高 5.19%。1× 至 5× 以 5.1 Hz 的整数倍为中心，搜索范围为 ±0.5 Hz。')
  for k,(v,label) in enumerate([(amp,'单边峰值（rpm）'),(rms,'频带 RMS（rpm）')]):
   ax=fig.add_axes([.065,.53-k*.387,.897,.265]);ax.set_title(label);ax.set_ylim(0,5.2)
   for i in pair:ax.bar_label(ax.bar(np.arange(9)+(i-.5)*.39,v[:,i],width=.38,color=colors[i],label=names[i]),fmt='%.2f',padding=3,fontsize=10)
   ax.set_xticks(range(9),['1×','2×','3×','4×','5×','7.83 Hz','19.77 Hz','27.60 Hz','35.47 Hz']);ax.legend(loc='lower right',bbox_to_anchor=(1,1),ncol=2,frameon=False)
  fig.text(.065,.079,'27.60 Hz 取 ±0.5 Hz，其余独立谱线取 ±0.2 Hz。',fontsize=10)
  save('pll_frequency')
tex=r'''\documentclass{article}
\usepackage[paperwidth=280mm,paperheight=170mm,margin=0pt]{geometry}
\usepackage{graphicx}
\pagestyle{empty}
\begin{document}
'''+'\n'.join(r'\noindent\includegraphics[width=\paperwidth,height=\paperheight]{'+n+r'}\clearpage' for n in files)+r'\end{document}'
(out/'charts.tex').write_text(tex)
