function test_adapt_period
% Observe centers directly, without confusing the 1 ms dither with adaptation.
base=fileparts(mfilename('fullpath'));
tmp=tempname; mkdir(tmp); addpath(tmp);
cleanup=onCleanup(@()finish(tmp));
N=17800;
k=(1:N)'; p=2*pi*(k-5001)/10000;
y=300+4*sin(2*pi*k/200).*sqrt(1+.15*(sin(3*p)+sin(6*p)+sin(5*p)+sin(10*p)));
for test=0:5
    mode=3; folder='bench';
    if test>=4,mode=test-3;folder='dual_diag';end
    slow=[test==1 || test>=3,test>=2];
    fid=fopen(fullfile(base,folder,'T_b0_adapt.m'),'rb');
    s=native2unicode(fread(fid,inf,'*uint8')','GBK');fclose(fid);
    s=strrep(s,'MODE       = int32(2);',sprintf('MODE       = int32(%d);',mode));
    if test==3
        assert(contains(s,'cfg.PLL_10MS = true;') && contains(s,'cfg.DEMOD_10MS = true;'))
        assert(contains(s,'cfg.T_ADAPT_10MS = true;') && contains(s,'cfg.B0_ADAPT_10MS = true;'))
    end
    s=strrep(s,'_ADAPT_10MS = true','_ADAPT_10MS = false');
    if slow(1),s=strrep(s,'T_ADAPT_10MS = false','T_ADAPT_10MS = true');end
    if slow(2),s=strrep(s,'B0_ADAPT_10MS = false','B0_ADAPT_10MS = true');end
    if test>=4,s=strrep(s,'DISPLAY_10MS = true','DISPLAY_10MS = false');end
    s=strrep(s,'T_err_deg] = T_b0_adapt(','T_err_deg,st] = period_probe(');
    s=strrep(s,'T_err_deg] = dual_pll','T_err_deg,st] = dual_pll');
    s=strrep(s,'bErr,tErr] = dual_pll','bErr,tErr,st] = dual_pll');
    s=strrep(s,'bErr=double(phaseDeg(2))','st=double(z(:,1))''; bErr=double(phaseDeg(2))');
    % Briefly inhibit integration in the middle of a ten-tick interval.
    s=strrep(s,'seek=cfg.SEEK && ~checking;', ...
        'seek=cfg.SEEK && ~checking && n~=int32(1504);');
    clear period_probe
    fid=fopen(fullfile(tmp,'period_probe.m'),'wb');
    fwrite(fid,unicode2native(s,'GBK'));fclose(fid);rehash
    center=zeros(N,2); codes=zeros(N,2);
    for t=1:N
        [~,codes(t,1),~,~,~,codes(t,2),center(t,:)]=period_probe(y(t),200000,.2);
    end
    if test==0,reference=center;end
    for i=1:2
        if mode~=3 && mode~=i,continue;end
        idx=find(diff(center(:,i))~=0)+1;
        assert(numel(idx)>100)
        if ~slow(i)
            assert(isequal(center(:,i),reference(:,i)))
        else
            assert(all(mod(idx-15000,10)==2+5*(i-1)))
            assert(~any(idx>=16505 & idx<16705))
            if mode==3
                % At each slot integrate only the eligible milliseconds.
                dir=sign([0;diff(reference(:,i))]);
                slot=(15000+2+5*(i-1):10:N)';
                assert(isequal(idx,slot(dir(slot)~=0)))
                rates=[.0005 .05];
                for t=idx'
                    count=1;
                    while count<10 && dir(t-count)==dir(t),count=count+1;end
                    prev=center(t-1,i);
                    rate=rates(i);
                    if i==2 && dir(t)*prev>0,rate=rate/(1+prev^2);end
                    expected=prev+dir(t)*rate*count*.001;
                    assert(abs(center(t,i)-expected)<2e-8)
                end
            else
                assert(all(ismember(codes(idx,i),[374 376])))
                assert(any(codes(:,i)==373))
            end
        end
        fprintf('MODE %d slow [%d %d] channel %d changes %d\n',mode,slow,i,numel(idx))
    end
end
disp('ADAPT_PERIOD_PASS')
end

function finish(tmp)
clear period_probe
rmpath(tmp)
delete(fullfile(tmp,'period_probe.m'))
rmdir(tmp)
end
