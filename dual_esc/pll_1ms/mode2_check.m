function mode2_check
fid=fopen('mode2_diag/T_b0_adapt.m','r');
s=native2unicode(fread(fid,inf,'*uint8')','GBK');fclose(fid);
fid=fopen('bench/T_b0_adapt.m','r');
base=native2unicode(fread(fid,inf,'*uint8')','GBK');fclose(fid);
tmp=tempname;mkdir(tmp);addpath(tmp);cleanup=onCleanup(@()finish_check(tmp));
for i=1:4
 names={'diag_two','base_two','base_three','diag_three'};
 src=base;
 if i==1,src=s;elseif i==2,src=strrep(base,'MODE       = int32(3);','MODE       = int32(2);');end
 if i==4,src=strrep(s,'MODE       = int32(2);','MODE       = int32(3);');end
 fid=fopen(fullfile(tmp,[names{i} '.m']),'w');fwrite(fid,unicode2native(strrep(src,'= T_b0_adapt(',['= ' names{i} '(']),'GBK'));fclose(fid);
end
rehash
for test=1:2
 clear diag_two base_two base_three diag_three
 A=zeros(22000,3);
 for k=1:22000
  p=2*pi*(k-5001)/10000;
  y=300+4*sin(2*pi*k/200)*sqrt(1+.15*(sin(3*p)+sin(6*p)));
  if test==2,y=300;end
  [t,eb,~,~,b,code]=diag_two(y,200000,.2);
  [t1,eb1,~,~,b1,e1]=base_two(y,200000,.2);
  [~,eb3,~,~,b3,~]=base_three(y,200000,.2);
  [~,eb4,~,~,b4,~]=diag_three(y,200000,.2);
  assert(eb4==eb3 && b4==b3)
  assert(t==t1 && abs(t-.2)<1e-6 && b==b1 && e1==360 && eb==eb1 && isfinite(b3) && isfinite(eb3))
  A(k,:)=[code eb b];
 end
 disp(unique(A(:,1))')
 assert(all(A(5001:14999,1)==365))
 if test==1
  steps=find(A(:,1)==374 | A(:,1)==376);
  assert(any(A(:,1)==377) && all(mod(steps-15000,10)==7))
  assert(numel(steps)>=50 && all(diff(steps(1:50))==10))
  assert(all(A(steps(1:49)+1,1)==373))
 else
  assert(all(A(15000:end,2)==360))
 end
end
[~,~,~,~,~,code]=diag_two(0,200000,.2);assert(code==361)
fid=fopen(fullfile(tmp,'gate_status.m'),'w');
src=s(strfind(s,'function [r,deg,statusCode]=pll_tick'):end);
fwrite(fid,unicode2native(strrep(src,'=pll_tick(','=gate_status('),'GBK'));fclose(fid);rehash
cfg.ASSIST=true;cfg.PLL_ENABLE=true;cfg.ATAN2_APPROX=true;cfg.SQRT_OPT=true;cfg.RECHECK_S=single(30);cfg.MIN1=single([.005 .0025]);cfg.MIN2=single([.003 .0015]);cfg.RMIN=single([.5 .25]);
v=single([0 0 0 0; .001 0 0 0;.1 0 .001 0;.1 0 0 .1]);
cfg.MU=single(.001);cfg.TAN_EXIT=single(tand(60));cfg.TAN_LOST=single(tand(75));cfg.SEEK=true;
cfg.K.min1Sq=cfg.MIN1.^2;cfg.K.min2Sq=cfg.MIN2.^2;cfg.K.rminSq=cfg.RMIN.*cfg.RMIN;
cfg.K.cosMu=cos(cfg.MU);cfg.K.sinMu=sin(cfg.MU);
cfg.GRAD_PROP=true;cfg.G_DEAD=single([0.015 0.008]);
cfg.K.gradInvSpan=single(1)./max(single([0.100 0.080])-cfg.G_DEAD,single(1e-6));
for i=1:4
 [~,deg,c]=gate_status(single([0 1 1 0 0 0 0 0]),v(i,:)',single(i>1),false,cfg,2);
 assert((deg==360)==(i<=2) && c==365+i)
end
[~,~,c]=gate_status(single([0 2 1 0 1 0 0 0]),single([0;.1;0;0]),single(1),false,cfg,2);
assert(c==378)
disp('DIAG_PASS')
end
function finish_check(tmp)
clear diag_two base_two base_three diag_three
clear gate_status
rmpath(tmp)
if exist(fullfile(tmp,'gate_status.m'),'file'),delete(fullfile(tmp,'gate_status.m'));end
for f={'diag_two.m','base_two.m','base_three.m','diag_three.m'},delete(fullfile(tmp,f{1}));end
rmdir(tmp)
end
