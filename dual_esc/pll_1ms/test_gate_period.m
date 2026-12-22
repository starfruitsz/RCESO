function test_gate_period
% Trace the input gate and the independent demodulation gate in a copy.
base=fileparts(mfilename('fullpath'));
fid=fopen(fullfile(base,'dual_diag','T_b0_adapt.m'),'rb');
src=native2unicode(fread(fid,inf,'*uint8')','GBK');fclose(fid);
tmp=tempname;mkdir(tmp);addpath(tmp);
cleanup=onCleanup(@()finish(tmp));
for period=[100 37 1 10]
    s=strrep(src,'params.GATE_MS = int32(100);',sprintf('params.GATE_MS = int32(%d);',period));
    s=strrep(s,'T_err_deg] = T_b0_adapt','T_err_deg,dbg] = period_gate_probe');
    s=strrep(s,'T_err_deg] = dual_pll','T_err_deg,due] = dual_pll');
    s=strrep(s,'bErr,tErr] = dual_pll','bErr,tErr,due] = dual_pll');
    s=strrep(s,'cmd=z(:,1);','due=[false false]; cmd=z(:,1);');
    s=strrep(s,'tracking=z(i,2)==2;','due(i)=cfg.gateDue; tracking=z(i,2)==2;');
    if period==10
        s=strrep(s,'MODE       = int32(2);','MODE       = int32(3);');
        assert(contains(s,'cfg.PLL_10MS = true;') && contains(s,'cfg.DEMOD_10MS = true;'))
    else
        s=strrep(s,'cfg.PLL_10MS = true;','cfg.PLL_10MS = false;');
    end
    s=strrep(s,'J_equ     = double(j_equ_lp);','dbg=[double(gateNow) double(due) double(freeze_cnt)]; J_equ     = double(j_equ_lp);');
    clear period_gate_probe
    fid=fopen(fullfile(tmp,'period_gate_probe.m'),'wb');fwrite(fid,unicode2native(s,'GBK'));fclose(fid);rehash
    N=16100;
    trace=zeros(N,4);
    for k=1:N
        p=2*pi*(k-5001)/10000;
        y=300+4*sin(2*pi*k/200)*sqrt(1+.15*(sin(3*p)+sin(6*p)));
        [~,~,~,~,~,~,trace(k,:)]=period_gate_probe(y,200000,.2);
    end
    assert(isequal(find(trace(:,1))',1:period:N))
    assert(isequal(find(trace(:,3))',15005:10:N))
    if period==10
        assert(isequal(find(trace(:,2))',15000:10:N))
        fprintf('PASS BOTH: 10 ms direction gates align with PLL slots 0 and 5\n')
        continue
    end
    assert(~any(trace(:,2)))
    % Align to a valid gate and change speed immediately afterwards.
    for k=N+1:ceil(N/period)*period+1
        period_gate_probe(300,200000,.2);
    end
    % At 1 ms the LP error can retrigger the timer until it settles.
    lastTrip=0;
    for k=1:period*(1+ceil(1100/period))
        [~,~,~,~,~,~,d]=period_gate_probe(300,200000,.16);
        if d(4)==1000 && d(1),lastTrip=k;end
        if k==period,assert(lastTrip==period);end
        assert((d(4)>0)==(k>=period && k<lastTrip+period*ceil(1000/period)))
    end
    assert(d(4)==0)
    % Nonfinite data must not poison accumulators while a decision is held.
    for fault=1:4
        for k=1:2*period
            y=300;T=.16;
            if k<=period
                if fault==1,y=0;elseif fault==2,y=NaN;elseif fault==3,T=.26;else,T=NaN;end
            end
            [t,eb,j,e,b,code]=period_gate_probe(y,200000,T);
            assert(all(isfinite([t eb j e b code])))
            if k>=period && k<2*period
                assert(code==361+(fault>2))
            else
                assert(code~=361 && code~=362)
            end
        end
    end
    fprintf('PASS gate %d ms: clocks, freeze, zero speed, NaN, T limits and recovery\n',period)
end
end

function finish(tmp)
clear period_gate_probe
rmpath(tmp)
delete(fullfile(tmp,'period_gate_probe.m'))
rmdir(tmp)
end
