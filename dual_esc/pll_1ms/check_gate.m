function check_gate
% Trace local variables in a temporary copy of the bench source.
fid=fopen('bench/T_b0_adapt.m','r');
s=native2unicode(fread(fid,inf,'*uint8')','GBK');fclose(fid);
s=strrep(s,'T_err_deg] = T_b0_adapt','T_err_deg,dbg] = gate_probe');
s=strrep(s,'T_err_deg] = dual_pll','T_err_deg,st] = dual_pll');
s=strrep(s,'bErr,tErr] = dual_pll','bErr,tErr,st] = dual_pll');
s=strrep(s,'bErr=double(phaseDeg(2))','st=[double(n) double(z(:,1)'') double(readyFlag)]; bErr=double(phaseDeg(2))');
s=strrep(s,'if m>0','readyFlag=false; if m>0');
s=strrep(s,'    if ready','    readyFlag=ready; if ready');
s=strrep(s,'J_equ     = double(j_equ_lp);','dbg=[st double(sd_fill<sd_n) double(freeze_cnt>0) double(cfg.SEEK) double(j_hold)]; J_equ     = double(j_equ_lp);');
tmp=tempname;mkdir(tmp);addpath(tmp);
cleanup=onCleanup(@()remove_probe(tmp));
fid=fopen(fullfile(tmp,'gate_probe.m'),'w');fwrite(fid,unicode2native(s,'GBK'));fclose(fid);
rehash
gate=str2double(regexp(s,'params[.]GATE_MS = int32[(]([0-9]+)[)]','tokens','once'));
D=zeros(ceil(22000/gate)*gate,8); yphase=0;
for k=1:size(D,1)
 T=.2;
 if k>=8501 && k<10001,T=.19;end
 if k>=16101 && k<18101,T=.18;end
 if k>=19601,T=.209;end
 yphase=yphase+2*pi*.001/T;
 p=2*pi*(k-5001)/10000;
 y=300+4*sin(yphase)*sqrt(1+.2*(sin(5*p)+sin(10*p)+sin(3*p)+sin(6*p)));
 [~,~,~,~,~,~,D(k,:)]=gate_probe(y,200000,T);
end
assert(all(D(5001:end,1)==mod((1:17000)',10000)))
assert(~any(D(1:14999,4)) && all(D(15000:end,4)))
% Refill inhibits updates when observed by the input gate.
refill=D(1+gate*floor((0:size(D,1)-1)'/gate),5)>0;
mask=refill | D(:,6)>0;mask(1:15000)=false;
assert(any(D(15001:end,5)) && any(D(15001:end,6)) && any(D(15001:end,7)))
assert(~any(D(mask,7)))
chg=[0;sum(abs(diff(D(:,2:3))),2)];
assert(~any(chg(mask)))
dj=[0;diff(D(:,8))];assert(~any(dj(refill)))
[~,eb,~,~,b,et,d]=gate_probe(0,200000,.2);
assert(d(1)==0 && ~d(4) && eb==360 && et==360)
assert(d(2)==0 && d(3)==D(end,3) && d(3)~=0)
assert(b==200000*double(single(1)+single(d(3))))
for speed=[0 NaN 300]
 [~,~,~,~,held,~,state]=gate_probe(speed,200000,.2);
 assert(held==b && state(3)==d(3))
end
fprintf('GATE_PASS: refill %d ticks, speed guard %d ticks, ready %d continuous ticks, center changes %d\n',sum(D(15001:end,5)),sum(D(15001:end,6)),sum(D(:,4)),nnz(chg));
end
function remove_probe(tmp)
clear gate_probe
rmpath(tmp)
delete(fullfile(tmp,'gate_probe.m'))
rmdir(tmp)
end
