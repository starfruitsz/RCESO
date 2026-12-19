function ramp_check
cfg.A1=single([.02 .03]);cfg.A2=cfg.A1/2;cfg.DMIN=single([-.1 -.5]);cfg.DMAX=single([.1 5]);cfg.OUT_MIN=single([-.13 -.55]);cfg.OUT_MAX=single([.13 5.05]);cfg.GAMMA=single([.0005 .0005]);cfg.DT=single(.001);cfg.MU=single(.001);
cfg.B_PEN_EN=true;cfg.B_PEN_K=single(1);cfg.B_GMIN=single(.0005);
cfg.N=int32(10000);cfg.CYCLES=single([5 3]);cfg.ASSIST=true;cfg.RECHECK_S=single(30);cfg.MIN1=single([.005 .0025]);cfg.MIN2=single([.003 .0015]);cfg.RMIN=single([.5 .25]);
cfg.TAN_LOCK=single(tand(30));cfg.TAN_EXIT=single(tand(60));cfg.TAN_LOST=single(tand(75));cfg.SEEK=false;
u=zeros(26000,3);
for k=1:26000
 p=2*pi*(k-1)/10000;
 ang=10+40*(k>13000);
 x1=5*p+deg2rad(ang);x2=3*p-deg2rad(25);
 j=1+.1*(sin(x1)+sin(2*x1)-sin(x2)-sin(2*x2));
 [~,~,eb,et,C,S]=dual_pll(j,.1,200000,3,cfg);
 u(k,:)=[ang -atan2d(S,C) et];
end
assert(u(16000,2)>15 && abs(u(25000,2)-50)<.1);
disp(u([13000 14000 16000 18000 23000 25000],:))
save('step.mat','u','-v7')
test_dynamic
end
function [Tcmd,bCmd,bErr,tErr,C0,S0] = dual_pll(J,Tnom,b0,mode,cfg)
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
C0=z(1,3);S0=z(1,4);bErr=double(phaseDeg(2)); tErr=double(phaseDeg(1));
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
