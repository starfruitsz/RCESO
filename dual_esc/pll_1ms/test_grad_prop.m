function test_grad_prop
% Verify deadband, proportional linear ramp, saturation, snapshot hold,
% b0 outward penalty isolation, and GRAD_PROP=false legacy equivalence
% across all five standalone T_b0_adapt.m entrypoints.
base = fileparts(mfilename('fullpath'));
tmp = tempname; mkdir(tmp); addpath(tmp);
cleanup = onCleanup(@()finish(tmp));

cfg.ASSIST = false; cfg.PLL_ENABLE = true; cfg.ATAN2_APPROX = false;
cfg.SQRT_OPT = true; cfg.RMIN = single([.25 .25]);
cfg.K.min1Sq = single([1e-6 1e-6]); cfg.K.min2Sq = cfg.K.min1Sq;
cfg.K.rminSq = cfg.RMIN.^2;
cfg.K.cosMu = single(cos(.01)); cfg.K.sinMu = single(sin(.01));
cfg.K.bMin = single(0.0005);
cfg.T_ADAPT_10MS = true; cfg.B0_ADAPT_10MS = true;
cfg.GATE_MS = int32(100); cfg.gateDue = false; cfg.snapshot = true;
cfg.GAMMA = single([.0005 .05]); cfg.DT = single(.001);
cfg.DMIN = single([-.1 -.5]); cfg.DMAX = single([.1 5]);
cfg.B_PEN_EN = true; cfg.B_PEN_K = single(1.0); cfg.B_PEN_10MS = true;
gDead = single([0.015 0.008]);
gSat  = single([0.100 0.080]);
cfg.GRAD_PROP = true; cfg.G_DEAD = gDead;
cfg.K.gradInvSpan = single(1) ./ (gSat - gDead);

folders = {fileparts(fileparts(base)), base, fullfile(base,'bench'), ...
    fullfile(base,'dual_diag'), fullfile(base,'mode2_diag')};

for f = 1:numel(folders)
    fid = fopen(fullfile(folders{f},'T_b0_adapt.m'),'rb');
    s = native2unicode(fread(fid,inf,'*uint8')','GBK'); fclose(fid);
    s = s(strfind(s,'function [r,deg'):end);
    clear grad_probe
    fid = fopen(fullfile(tmp,'grad_probe.m'),'wb');
    fwrite(fid,unicode2native(strrep(s,'=pll_tick(','=grad_probe('),'GBK')); fclose(fid);
    rehash

    for i = 1:2
        start = 5*(i-1);
        midU = single(0.5)*(gDead(i) + gSat(i));

        % 1. Inside deadband (at and below G_DEAD): holds center, resets streak.
        for uMag = [single(0), single(0.5)*gDead(i), gDead(i)]
            r = initial(i); r(i,6) = single(1); r(i,7) = single(200);
            cfg.GRAD_PROP = true; cfg.snapshot = true;
            for k = 0:2
                cfg.gateDue = (k == 0);
                v = single([uMag; 0; 1; 0]);
                [r,~] = grad_probe(r,v,single(1),false,cfg,i,true,single(1),single(0),true,int32(start+k));
            end
            assert(r(i,1)==0 && r(i,6)==0 && r(i,7)==0 && r(i,11)==0)
        end

        % 2. Linear midpoint: scale == 0.5, held cleanly in r(i,11) across ticks 0..2.
        for sgn = [single(1), single(-1)]
            r = initial(i); r(i,6) = sgn; r(i,7) = single(200);
            cfg.GRAD_PROP = true; cfg.snapshot = true;
            for k = 0:2
                cfg.gateDue = (k == 0);
                v = single([sgn*midU; 0; 1; 0]);
                if k > 0, v = -v; end % Intervening ticks must not overwrite held scale.
                [r,~] = grad_probe(r,v,single(1),false,cfg,i,true,single(1),single(0),true,int32(start+k));
                if k < 2, assert(r(i,1)==0); end
            end
            assert(abs(double(r(i,11)) - double(sgn)*0.5) < 1e-6)
            expected = -double(sgn) * 0.5 * double(cfg.GAMMA(i)) * 0.004; % ticks = 203-199 = 4
            assert(abs(double(r(i,1)) - expected) < 1e-9)
        end

        % 3. Saturated region (at and above G_SAT): equals exact GRAD_PROP=false step.
        for uMag = [gSat(i), single(2)*gSat(i)]
            rP = initial(i); rP(i,6) = single(1); rP(i,7) = single(200);
            rL = rP;
            for k = 0:2
                cfg.gateDue = (k == 0);
                v = single([uMag; 0; 1; 0]);
                cfg.GRAD_PROP = true;
                [rP,~] = grad_probe(rP,v,single(1),false,cfg,i,true,single(1),single(0),true,int32(start+k));
                cfg.GRAD_PROP = false;
                [rL,~] = grad_probe(rL,v,single(1),false,cfg,i,true,single(1),single(0),true,int32(start+k));
            end
            assert(rP(i,1) == rL(i,1) && rP(i,11) == single(1))
        end

        % 4. GRAD_PROP=false uses full step even inside deadband (legacy parity).
        rL = initial(i); rL(i,6) = single(1); rL(i,7) = single(200);
        cfg.GRAD_PROP = false; cfg.snapshot = true;
        for k = 0:2
            cfg.gateDue = (k == 0);
            v = single([0.5*gDead(i); 0; 1; 0]);
            [rL,~] = grad_probe(rL,v,single(1),false,cfg,i,true,single(1),single(0),true,int32(start+k));
        end
        assert(abs(double(rL(i,1)) + double(cfg.GAMMA(i))*0.004) < 1e-9)

        % 5. b0 outward penalty is NOT polluted by proportional scale.
        if i == 2
            cfg.GRAD_PROP = true; cfg.snapshot = true;
            r = initial(i); r(i,1) = single(0.5); r(i,6) = single(-1); r(i,7) = single(200);
            for k = 0:2
                cfg.gateDue = (k == 0);
                v = single([-midU; 0; 1; 0]); % direction = +1 (outward from +0.5)
                [r,~] = grad_probe(r,v,single(1),false,cfg,i,true,single(1),single(0),true,int32(start+k));
            end
            baseRate = double(cfg.GAMMA(2)) / (1 + 0.5^2);
            expected = 0.5 + 0.5 * baseRate * 0.004;
            assert(abs(double(r(i,1)) - expected) < 1e-6)
        end
    end
    fprintf('PASS proportional+deadband gradient: %s\n', folders{f});
end
end

function r = initial(i)
r = zeros(2,12,'single');
r(i,2:7) = single([4 1 0 1 1 200]);
r(i,12) = 370;
end

function finish(tmp)
clear grad_probe
rmpath(tmp)
delete(fullfile(tmp,'grad_probe.m'))
rmdir(tmp)
end
