function test_sdft
 n=(0:30499)';f=[5 10 3 6];p=n*(2*pi/10000)*f;
 ref=zeros(numel(n),8);ref(:,1:2:8)=sin(p);ref(:,2:2:8)=cos(p);
 j=2+.15*sin(.0047*n)+.1*cos(.00313*n)+.00002*n+ref*[.3;.2;-.2;.05;.16;-.13;.15;-.18];
 fit=zeros(numel(n),9);
 for k=1:numel(n)
  [v,ready,edge]=block_sdft(single(j(k)),single(ref(k,:)'),k==1);
  assert(ready==(k>=10000) && edge==(mod(k,100)==0))
  fit(k,:)=v';
 end
 z=[j,2*j.*ref];
 cs=[zeros(1,9);cumsum(z)];
 exact=(cs(10001:end,:)-cs(1:end-10000,:))/10000;
 e=abs(exact-fit(10000:end,:));
 fprintf('max edge error %.8g, intra-block %.8g\n',max(e(1:100:end,:),[],'all'),max(e,[],'all'));
 assert(max(e(1:100:end,:),[],'all')<2e-5 && max(e,[],'all')<.01)
cfg.A1=single([.02 .03]);cfg.A2=cfg.A1/2;cfg.DMIN=single([-.1 -.5]);cfg.DMAX=single([.1 5]);cfg.OUT_MIN=single([-.13 -.55]);cfg.OUT_MAX=single([.13 5.05]);cfg.GAMMA=single([.0005 .0005]);cfg.DT=single(.001);cfg.MU=single(.001);
cfg.B_PEN_EN=true;cfg.B_PEN_K=single(1);cfg.B_GMIN=single(.0005);
cfg.N=int32(10000);cfg.CYCLES=single([5 3]);cfg.ASSIST=true;cfg.RECHECK_S=single(30);cfg.MIN1=single([.005 .0025]);cfg.MIN2=single([.003 .0015]);cfg.RMIN=single([.5 .25]);
cfg.TAN_LOCK=single(tand(30));cfg.TAN_EXIT=single(tand(60));cfg.TAN_LOST=single(tand(75));cfg.SEEK=false;
out=zeros(25000,2);
for k=1:25000
 x1=p(k,1)+deg2rad(42);x2=p(k,3)-deg2rad(83);
 j=1+.1*(sin(x1)+sin(2*x1)-sin(x2)-sin(2*x2));
 [~,~,eb,et]=dual_pll(j,.1,200000,3,cfg);out(k,:)=[eb et];
end
disp(out([9999 10000 10001 11000 12000],:))
assert(max(abs(out(10000,:)-[-83 42]))<.01)
assert(max(abs(out(12000,:)))<.07)
[~,~,eb,et]=dual_pll(1,.1,200000,-1,cfg);assert(eb==360 && et==360)
for k=1:9999
 [~,~,eb,et]=dual_pll(1,.1,200000,3,cfg);assert(eb==360 && et==360)
end
save('synthetic.mat','out','-v7')
% Weak 2X, low R, low fundamental, recovery, and unchanged T gate.
cfg.SEEK=true;
r=single([0 1 1 0 0 0 0 0]);
weak=single([.003;.001;0;0]);
[rt,dt]=pll_tick(r,weak,single(1),true,cfg,1);assert(dt==360 && rt(2)==3)
for k=1:500
 [r,deg]=pll_tick(r,weak,single(1),true,cfg,2);
 assert(abs(deg)<=90 && r(1)==0 && r(2)==3 && r(7)==0)
end
assert(abs(deg)<.1)
[r,deg]=pll_tick(r,single([.001;0;0;0]),single(1),true,cfg,2);
assert(deg==360)
r=single([0 1 1 0 0 0 0 0]);
[r,deg]=pll_tick(r,single([.004;0;0;.002]),single(1),true,cfg,2);
assert(deg==0 && r(2)==3 && r(1)==0)
for k=1:80
 [r,deg]=pll_tick(r,single([.004;0;.002*(-1)^k;0]),single(1),true,cfg,2);
 assert(r(2)~=2 && r(1)==0)
end
r=single([0 1 1 0 0 0 0 0]);
for k=1:250
 [r,deg]=pll_tick(r,single([.004;0;.002;0]),single(1),mod(k,100)==50,cfg,2);
 assert((r(2)==2)==(k>=50))
 if k<250,assert(r(1)==0);end
end
assert(abs(double(r(1))*200000+.1)<1e-5)
% Verify every ramp position against the original block sum (two wraps).
k=(10000:size(fit,1))'; old=k-mod(k,100)-10000;
ramp=(cs(k+1,:)-cs(old+1,:)-(mod(k,100)/100).*(cs(old+101,:)-cs(old+1,:)))/10000;
err=max(abs(ramp-fit(10000:end,:)),[],'all');
assert(err<2e-5);fprintf('RAMP_ERR %.9g\n',err)
for i=1:2
 r=single([0 2 1 0 1 0 0 0]);
 for k=1:10199
  before=r(1);
  [r,~]=pll_tick(r,single([.03;0;.01;0]),single(1),mod(k,100)==0,cfg,i);
  assert((before~=r(1))==(k>=200))
 end
 assert(abs(double(r(1))+.005)<1e-8)
 fprintf('Channel %d 10000 updates delta %.9g\n',i,r(1))
 r(1)=cfg.DMIN(i);
 [r,~]=pll_tick(r,single([.03;0;.01;0]),single(1),false,cfg,i);
 assert(r(1)==cfg.DMIN(i) && r(8)==0)
end
disp('B0_GATE_PASS')
% Rows: channel, center, direction, expected rate, enable, minimum.
for row=[2 1 1 .025 1 .0005;2 1 -1 .05 1 .0005;2 -.25 -1 .05/1.0625 1 .0005; ...
         2 -.25 1 .05 1 .0005;2 1 1 .05 0 .0005;2 2 1 .02 1 .02; ...
         2 1 1 .05 1 .10;1 .05 1 .0005 1 0;2 0 -1 .05 1 .0005]'
 cc=cfg;cc.GAMMA=single([.0005 .05]);cc.B_PEN_EN=logical(row(5));cc.B_GMIN=single(row(6));
 signU=-row(3); r=single([row(2) 2 1 0 signU signU 200 0]);
 [next,~]=pll_tick(r,single([.03*signU;0;.01;0]),single(1),false,cc,row(1));
 actual=double(next(1))-double(r(1))-double(next(8));
 assert(abs(actual-row(3)*row(4)*.001)<1e-10)
end
disp('ASYMMETRIC_RATE_PASS')
% Two independent clocks, window hold, and permanent 2X with center movement.
for assist=[true false]
 cfg.ASSIST=assist; cfg.RECHECK_S=single(2);
 dual_pll(1,.2,150000,-1,cfg);
 out=zeros(25000,2);
 for k=1:25000
  a1=2*pi*(k-1)*[5 3]/10000;
  j=1+.1*sum(sin(a1)+sin(2*a1));
  [tt,bb]=dual_pll(j,.2,150000,3,cfg);
  out(k,:)=[tt/.2 bb/150000]-1-double(cfg.A1).*sin(a1);
 end
 for i=1:2
  locked=10000+49*(i-1); start=locked+2001;
  k=(1:25000)';
  twice=double(cfg.A2(i))*sin(4*pi*(k-1)*cfg.CYCLES(i)/10000);
  if assist
   twice(locked+1:start-1)=0;
   twice(start+10001+49*(i-1):start+12000+49*(i-1))=0;
  end
  center=out(:,i)-double(twice);
  assert(max(abs(diff(center)))<2e-6)
  if assist
   assert(max(abs(center(start:start+9999)-center(start)))<2e-6)
   assert(center(start+11800)<center(start)-.0006)
  else
   assert(center(end)<-.007)
  end
 end
 fprintf('ASSIST %d passed both injection and center checks\n',assist)
end
% Opposite 2X sign during the forced window must invalidate the old quadrant.
cfg.ASSIST=true;
dual_pll(1,.2,150000,-1,cfg);
for k=1:22001
 p1=2*pi*(k-1)*5/10000;
 j=1+.1*(sin(p1)+(1-2*(k>12000))*sin(2*p1));
 [~,~,~,et]=dual_pll(j,.2,150000,1,cfg);
end
assert(abs(et)>150 && abs(et)<=180)
disp('QUADRANT_FLIP_PASS')
disp('PASS')
end

function [Tcmd,bCmd,bErr,tErr] = dual_pll(J,Tnom,b0,mode,cfg)
% Direct block SDFT, phase tracking every valid millisecond.
persistent z n last timer
if isempty(n)
    timer=zeros(2,1,'int32');
    z=zeros(2,8,'single'); n=int32(0); last=int32(0);
end
j=single(J); t=single(Tnom); m=int32(0);
if mode==1 || mode==2 || mode==3, m=int32(mode); end
if mode==-1, z(1,1)=single(0); end % Reset only the T center on invalid speed.
if ~isfinite(j) || j<0 || ~isfinite(t) || t<single(.02) || t>single(.25)
    m=int32(0);
end
reset=(last~=m || m==0);
if reset
    timer(:)=int32(0);
    z(:,2:8)=single(0); z(:,3)=single(1); n=int32(0);
    if m==1 || m==3, z(1,2)=single(1); end
    if m==2 || m==3, z(2,2)=single(1); end
    last=m;
end
cmd=z(:,1); phaseDeg=single([360 360]);
if m>0
    phi=single(n)*single(2*pi/10000);
    ref=zeros(8,1,'single');
    for i=1:2
        off=(i-1)*4;
        p=cfg.CYCLES(i)*phi; s=sin(p); c=cos(p);
        ref(off+1:off+4)=[s;c;single(2)*s*c;c*c-s*s];
        if z(i,2)==0, continue; end
        v=z(i,1)+cfg.A1(i)*s;
        % Positive timer counts 1X-only ticks. Negative timer fills a fresh 2X window.
        if ~cfg.ASSIST
            timer(i)=int32(0);
        elseif timer(i)>=max(int32(1),int32(round(cfg.RECHECK_S/cfg.DT)))
            timer(i)=-cfg.N;
        end
        if ~cfg.ASSIST || z(i,2)~=2 || timer(i)<0
            v=v+cfg.A2(i)*ref(off+3);
        end
        cmd(i)=min(cfg.OUT_MAX(i),max(cfg.OUT_MIN(i),v));
    end
    [fit,ready,edge]=block_sdft(j,ref,reset);
    if ready
        for i=1:2
            if z(i,2)==0, continue; end
            k=2+(i-1)*4;
            tracking=z(i,2)==2;
            checking=timer(i)<0;
            localCfg=cfg;
            localCfg.SEEK=cfg.SEEK && ~checking;
            if ~checking || tracking
                [z(i,:),phaseDeg(i)]=pll_tick(z(i,:),fit(k:k+3),fit(1),edge,localCfg,i);
            else
                phaseDeg(i)=single(360);
            end
            if checking
                timer(i)=timer(i)+int32(1);
                if timer(i)==0
                    % Reacquire from fresh 1X/2X data; discard old quadrant only.
                    z(i,2)=single(3); z(i,5:7)=single(0);
                end
            elseif cfg.ASSIST && tracking && z(i,2)==2
                timer(i)=timer(i)+int32(1);
            else
                timer(i)=int32(0);
            end
        end
    end
    n=n+int32(1);
    if n==cfg.N,n=int32(0);end
end
bErr=double(phaseDeg(2)); tErr=double(phaseDeg(1));
Tcmd=double(t*(single(1)+cmd(1)));
bCmd=double(b0)*double(single(1)+cmd(2));
end

function [fit,ready,edge]=block_sdft(j,ref,reset)
% Direct J and J*reference sums. 100 complete blocks, 100 ticks each.
% Intra-block interpolation expires a fraction of the oldest block.
persistent hist col tick filled cur total rebuilt
if isempty(col)
    hist=zeros(9,100,'single'); col=int32(1); tick=int32(0); filled=int32(0);
    cur=zeros(9,1,'single'); total=cur; rebuilt=cur;
end
if reset
    col=int32(1); tick=int32(0); filled=int32(0);
    cur(:)=single(0); total(:)=single(0); rebuilt(:)=single(0);
end
cur=cur+[j;j*ref];
tick=tick+int32(1);
edge=tick==100;
if edge
    hist(:,col)=cur;
    col=col+int32(1); if col>100,col=int32(1);end
    if filled<100,filled=filled+int32(1);end
    total=rebuilt+cur;
    cur(:)=single(0); rebuilt(:)=single(0); tick=int32(0);
    sums=total;
else
    sums=cur;
    if filled>=99
        slot=col+tick; if slot>100,slot=slot-int32(100);end
        rebuilt=rebuilt+hist(:,slot);
        if filled==100
            % k new samples replace k/100 of the original oldest block.
            fraction=single(tick)*single(.01);
            sums=total+cur-fraction*hist(:,col);
        end
    end
end
ready=filled==100;
fit=sums*single(.0002);
fit(1)=sums(1)*single(.0001);
end

function [r,deg]=pll_tick(r,v,dc,edge,cfg,i)
% r: center, mode, C, S, reference sign, consecutive direction, good ticks, rounding residual
deg=single(360); dcOK=isfinite(dc) && dc>single(1e-10);
v=v/max(dc,single(1e-10));
X=v(1); Y=v(2); U=v(3); V=v(4);
a=X*X+Y*Y; b=U*U+V*V;
C=r(3); S=r(4); u=X*C-Y*S; q=X*S+Y*C;
good=dcOK && all(isfinite(v)) && a>cfg.MIN1(i)^2;
fundOK=good;
dual=r(2)~=2;
confirmed=true;
if dual || ~cfg.ASSIST
    good=good && b>cfg.MIN2(i)^2;
    if good
        R=((X*X-Y*Y)*U+single(2)*X*Y*V)/(a*sqrt(b));
        good=isfinite(R) && abs(R)>=cfg.RMIN(i);
        if good
            if ~dual && sign(R)~=r(5)
                dual=true; r(2)=single(3); r(6:7)=single(0);
            end
            r(5)=sign(R);
        end
    end
end
if ~good
    r(2)=single(3);r(5:7)=single(0);
    if i~=2 || ~fundOK,return;end
    % Fundamental alone gives phase modulo 180 deg only. Stay in dual mode.
    confirmed=false;
    sigma=single(1);
    if u<0,sigma=single(-1);end
else
    sigma=r(5);
end
w=sigma*u;
deg=atan2(sigma*q,w)*single(180/pi);
if dual
    % b0: require a stable 2X sign for 50 ms before dropping 2X.
    if i==2 && confirmed
        if r(6)~=sigma,r(6)=sigma;r(7)=single(0);end
        r(7)=min(single(50),r(7)+single(1));
        confirmed=r(7)>=single(50);
    end
    if confirmed && w>0 && abs(q)<cfg.TAN_EXIT*w
        r(2)=single(2);r(6:7)=single(0);
    end
elseif w<=0 || abs(q)>=cfg.TAN_LOST*w
    r(2)=single(3);r(5:7)=single(0);return
end
% Eq.70: rotate every valid tick, including capture, without a phase dead band.
d=-sigma*sign(q);
if d~=0
    r(3)=cos(cfg.MU)*C-d*sin(cfg.MU)*S;
    r(4)=cos(cfg.MU)*S+d*sin(cfg.MU)*C;
end
if edge,r(3:4)=r(3:4)/sqrt(r(3)^2+r(4)^2);end
% Require 200 valid ticks, then integrate every millisecond.
if dual,return;end
if ~cfg.SEEK || w<=0 || abs(q)>=cfg.TAN_LOCK*w
    r(6:7)=single(0);
else
    if sign(u)~=r(6),r(6)=sign(u);r(7)=single(0);end
    r(7)=min(single(200),r(7)+single(1));
    if r(7)>=200
        % Compensated single-precision addition, discard residual at limits.
        rate=cfg.GAMMA(i);
        direction=-r(6);
        if i==2 && cfg.B_PEN_EN && r(1)*direction>0
            rate=max(min(rate,cfg.B_GMIN),rate/(single(1)+cfg.B_PEN_K*r(1)*r(1)));
        end
        inc=rate*cfg.DT*direction-r(8);
        candidate=r(1)+inc;
        r(8)=(candidate-r(1))-inc;
        if candidate>=cfg.DMAX(i) || candidate<=cfg.DMIN(i),r(8)=single(0);end
        r(1)=min(cfg.DMAX(i),max(cfg.DMIN(i),candidate));
    end
end
end
