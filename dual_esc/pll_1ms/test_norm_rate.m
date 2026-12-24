function test_norm_rate
% Exercise rate boundaries and compare both optimizations on the same input.
base=fileparts(mfilename('fullpath'));
fid=fopen(fullfile(base,'dual_diag','T_b0_adapt.m'),'rb');
src=native2unicode(fread(fid,inf,'*uint8')','GBK');fclose(fid);
scratch=tempname; mkdir(scratch); addpath(scratch);
cleanup=onCleanup(@()finish(scratch));
part=src(strfind(src,'function rate=b_outward_rate'):end);
part=part(1:strfind(part,'function [c,s] = advance_ref')-1);
write_copy(scratch,'b_outward_rate',part);
rehash
g=single(.05); lo=single(.0005); k=single(1);
for n=0:29
    x=single(.3+.00005*n);
    v=b_outward_rate(x,single(1),g,lo,k,n==0,true);
    if mod(n,10)==0, expected=g/(1+k*x*x); end
    assert(v==expected)
end
assert(b_outward_rate(x,single(-1),g,lo,k,false,true)==g)
assert(b_outward_rate(-x,single(-1),g,lo,k,false,true)==g/(1+k*x*x))
x=single(.9);
assert(b_outward_rate(x,single(1),g,lo,k,true,true)==g/(1+k*x*x))
assert(b_outward_rate(x,single(1),g,lo,single(200),true,true)==lo)
assert(b_outward_rate(single(0),single(1),g,lo,k,false,true)==g)
disp('PASS outward hold, return, crossing, restart, rate floor')
for mode=[3 2 1]
    s=strrep(src,'MODE       = int32(2);',sprintf('MODE       = int32(%d);',mode));
    norm=strrep(s,'cfg.B_PEN_10MS = true;','cfg.B_PEN_10MS = false;');
    ref=strrep(norm,'cfg.MERGE_NORM = true;','cfg.MERGE_NORM = false;');
    assert(~strcmp(s,norm) && ~strcmp(ref,norm))
    write_copy(scratch,'old_rate_ref',ref);
    write_copy(scratch,'combined_norm',norm);
    write_copy(scratch,'slow_b_rate',s);
    clear old_rate_ref combined_norm slow_b_rate
    rehash
    A=zeros(38000,6); B=A; C=A;
    for n=1:size(A,1)
        p=2*pi*(n-5001)/10000;
        y=300+4*sin(2*pi*n/200)*sqrt(1+.15*(sin(3*p)+sin(6*p)+sin(5*p)+sin(10*p)));
        if n==23001, y=0; end
        [A(n,1),A(n,2),A(n,3),A(n,4),A(n,5),A(n,6)]=old_rate_ref(y,300000,.2);
        [B(n,1),B(n,2),B(n,3),B(n,4),B(n,5),B(n,6)]=combined_norm(y,300000,.2);
        [C(n,1),C(n,2),C(n,3),C(n,4),C(n,5),C(n,6)]=slow_b_rate(y,300000,.2);
    end
    assert(all(isfinite(C(:))) && isequal(A(:,3:4),C(:,3:4)))
    assert(isequal(B(:,1:4),C(:,1:4)))
    assert(max(abs(C(:,5)-B(:,5)))<300000*1e-4)
    if mode==2
        % A held outward rate can reach the lower stop one sample earlier.
        d=find(B(:,6)~=C(:,6));
        assert(numel(d)<=1 && all(d>1 & d<size(A,1)))
        if ~isempty(d)
            assert(B(d,6)==374 && C(d,6)==375 && B(d+1,6)==375 && C(d+1,6)==375)
            assert(B(d+1,5)==C(d+1,5))
            fprintf('Lower stop reached one tick earlier at %d\n',d)
        end
    else
        assert(isequal(B(:,6),C(:,6)))
    end
    % With GRAD_PROP=true, MERGE_NORM may shift linear-ramp u by ~1 single ULP.
    assert(isequal(A(:,1),B(:,1)) && max(abs(A(:,5)-B(:,5)))<=300000*1e-6)
    assert(isequal(A(:,[2 6])>180,C(:,[2 6])>180))
    if mode==2, assert(isequal(A(:,6),B(:,6))); end
    if mode==1, assert(isequal(A(:,2),C(:,2))); end
    fprintf('PASS MODE=%d: max angle diff %.8g deg, max b0 diff %.8g, max relative to nominal %.6g%%\n',mode,max(max(abs(A(:,[2 6])-B(:,[2 6])))),max(abs(C(:,5)-B(:,5))),max(abs(C(:,5)-B(:,5)))/3000)
end
end
function write_copy(folder,name,s)
fid=fopen(fullfile(folder,[name '.m']),'wb');
fwrite(fid,unicode2native(strrep(s,'= T_b0_adapt(',['= ' name '(']),'GBK'));fclose(fid);
end
function finish(folder)
clear old_rate_ref combined_norm slow_b_rate b_outward_rate
rmpath(folder)
for key={'old_rate_ref','combined_norm','slow_b_rate','b_outward_rate'}
    f=fullfile(folder,[key{1} '.m']); if isfile(f), delete(f); end
end
rmdir(folder)
end
