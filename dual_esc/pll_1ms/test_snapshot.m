function test_snapshot
% Compare each scheduled read against the full-rate block interpolator.
base=fileparts(mfilename('fullpath'));
tmp=tempname;mkdir(tmp);addpath(tmp);
cleanup=onCleanup(@()finish(tmp));
fid=fopen(fullfile(base,'bench','T_b0_adapt.m'),'rb');
src=native2unicode(fread(fid,inf,'*uint8')','GBK');fclose(fid);
s=src(strfind(src,'function [fit,ready,edge]=block_sdft'):strfind(src,'function [r,deg]')-1);
for name={'read_fast','read_slow'}
    fid=fopen(fullfile(tmp,[name{1} '.m']),'wb');
    fwrite(fid,unicode2native(strrep(s,'block_sdft',name{1}),'GBK'));fclose(fid);
end
rehash
for width=[4 8]
    clear read_fast read_slow
    count=0;
    for k=1:32237
        reset=k==1 || k==21038;
        if reset,age=0;end
        age=age+1;
        j=single(1+sin(k*.01)); ref=single(cos((1:width)'*.005*k));
        take=age<=10000 || mod(age,10)==0;
        [a,r,e]=read_fast(j,ref,reset,true,true);
        [b,t,f]=read_slow(j,ref,reset,true,take);
        assert(r==t && e==f && r==(age>=10000) && e==(mod(age,100)==0))
        if take
            assert(isequal(a,b))
            count=count+r;
        else
            assert(all(b==0))
        end
    end
    fprintf('PASS %d AC terms: %d exact full-window reads including wrap and refill\n',width,count)
end
end

function finish(tmp)
clear read_fast read_slow
rmpath(tmp)
delete(fullfile(tmp,'read_fast.m'),fullfile(tmp,'read_slow.m'))
rmdir(tmp)
end
