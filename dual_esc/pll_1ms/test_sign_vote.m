function test_sign_vote
% Test fresh signs between gate decisions, including ties and outliers.
base=fileparts(mfilename('fullpath'));
tmp=tempname;mkdir(tmp);addpath(tmp);
cleanup=onCleanup(@()finish(tmp));
cfg.ASSIST=false; cfg.PLL_ENABLE=true; cfg.ATAN2_APPROX=false;
cfg.SQRT_OPT=true; cfg.RMIN=single([.25 .25]);
cfg.K.min1Sq=single([1e-6 1e-6]); cfg.K.min2Sq=cfg.K.min1Sq;
cfg.K.rminSq=cfg.RMIN.^2;
cfg.K.cosMu=single(cos(.01));cfg.K.sinMu=single(sin(.01));
cfg.T_ADAPT_10MS=true;cfg.B0_ADAPT_10MS=true;
cfg.GATE_MS=int32(100);cfg.gateDue=false;cfg.snapshot=false;
cfg.GAMMA=single([.0005 .05]);cfg.DT=single(.001);
cfg.DMIN=single([-.1 -.5]);cfg.DMAX=single([.1 5]);cfg.B_PEN_EN=false;
cfg.GRAD_PROP=true;cfg.G_DEAD=single([0.015 0.008]);
cfg.K.gradInvSpan=single(1)./max(single([0.100 0.080])-cfg.G_DEAD,single(1e-6));
for folder={fileparts(fileparts(base)),base,fullfile(base,'bench'),...
        fullfile(base,'dual_diag'),fullfile(base,'mode2_diag')}
    fid=fopen(fullfile(folder{1},'T_b0_adapt.m'),'rb');
    s=native2unicode(fread(fid,inf,'*uint8')','GBK');fclose(fid);
    s=s(strfind(s,'function [r,deg'):end);
    clear vote_probe
    fid=fopen(fullfile(tmp,'vote_probe.m'),'wb');
    fwrite(fid,unicode2native(strrep(s,'=pll_tick(','=vote_probe('),'GBK'));fclose(fid);
    rehash

    for i=1:2
        % Each center must ignore PLL polarity at fixed phase and fixed J.
        cfg.snapshot=true;
        start=5*(i-1);
        for g=[1 -1]
            for polar=[1 -1]
                r=initial(i);r(i,5)=-polar;r(i,6)=g;
                for k=0:2
                    cfg.gateDue=k==0;
                    v=single([g;.1;polar;0]);
                    if k>0,v=-v;end % Intervening samples must be ignored.
                    [r,~]=vote_probe(r,v,single(1),false,cfg,i,true,single(1),single(0),true,int32(start+k));
                    assert(r(i,5)==polar && r(i,4)==-polar*cfg.K.sinMu)
                    if k<2,assert(r(i,1)==0);end
                end
                assert(sign(r(i,1))==-g && r(i,7)==209)
            end
        end
        % With C=0 and S=1 the projection is -Y even when X is positive.
        r=initial(i);r(i,3:4)=single([0 1]);r(i,6)=-1;
        for k=0:2
            cfg.gateDue=k==0;
            [r,~]=vote_probe(r,single([.1;1;-1;0]),single(1),false,cfg,i,true,single(1),single(0),true,int32(start+k));
        end
        assert(r(i,1)>0)
        % Reversing the gradient at fixed sigma restarts confirmation.
        r=initial(i);
        for k=0:202
            cfg.gateDue=mod(k,10)==0;
            [r,~]=vote_probe(r,single([-1;0;1;0]),single(1),false,cfg,i,true,single(1),single(0),true,int32(mod(start+k,10)));
            if k<202,assert(r(i,1)==0);end
        end
        assert(r(i,1)>0 && r(i,5)==1)
        cfg.gateDue=true;
        [r,~]=vote_probe(r,single([0;1;-1;0]),single(1),false,cfg,i,true,single(1),single(0),true,int32(start));
        assert(r(i,7)==0 && r(i,11)==0)
        cfg.snapshot=false;cfg.gateDue=false;
        for bal=[6 5 4 0 10]
            for center=[false true]
                r=initial(i);
                if center,r(i,6)=single(sign(bal-5));end
                slot=5*(i-1)+2*center;
                for k=1:10
                    % Minority samples can be ten times stronger than the majority.
                    mag=single(1+9*(k>bal));
                    pol=single(2*(k<=bal)-1);
                    if center
                        v=single([pol*mag;0;1;0]);
                    else
                        v=single([1;pol*mag*.05;1;0]);
                    end
                    tick=int32(mod(slot+k,10));
                    [r,~]=vote_probe(r,v,single(1),false,cfg,i,center,single(1),single(0),~center,tick);
                    if k<10,assert(r(i,1)==0 && r(i,4)==0);end
                end
                direction=sign(5-bal);
                if center
                    assert(abs(double(r(i,1))-direction*double(cfg.GAMMA(i))*.01)<1e-10)
                else
                    assert(r(i,4)==direction*cfg.K.sinMu && r(i,1)==0)
                end
                assert(all(r(i,9:11)==0) && all(r(3-i,:)==0))
            end
        end
        % 4 positive, 3 negative, 3 zero votes. Ties hold; zeros abstain.
        r=initial(i);
        for k=1:10
            tick=int32(mod(5*(i-1)+k,10));
            v=single([1;.1*(double(k<=4)-double(k>4 && k<=7));1;0]);
            [r,~]=vote_probe(r,v,single(1),false,cfg,i,false,single(1),single(0),true,tick);
        end
        assert(r(i,4)==-cfg.K.sinMu)
        % A gate failure clears the partial PLL and blocks center updates.
        r=initial(i);r(i,7)=190;
        for k=1:10
            tick=int32(mod(5*(i-1)+k,10));cfg.gateDue=(k==5 || k==6);
            v=single([1;.1;1;0]);if k==5,v(:)=0;end
            [r,~]=vote_probe(r,v,single(1),false,cfg,i,true,single(1),single(0),true,tick);
            if k==5,assert(r(i,12)==367 && all(r(i,9:10)==0));end
        end
        assert(r(i,4)==0 && r(i,1)==0)
        cfg.gateDue=false;
    end
    fprintf('PASS signed gradient, PLL polarity and 10-tick voting: %s\n',folder{1})
end
end

function r=initial(i)
r=zeros(2,12,'single');
r(i,2:7)=single([4 1 0 1 1 209]);
r(i,12)=370;
end

function finish(tmp)
clear vote_probe
rmpath(tmp)
delete(fullfile(tmp,'vote_probe.m'))
rmdir(tmp)
end
