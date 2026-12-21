function test_trig_lut
% Compare lookup and direct trigonometry on identical inputs, including restart.
base = fileparts(mfilename('fullpath'));
src = fileread_gbk(fullfile(base,'dual_diag','T_b0_adapt.m'));
scratch = tempname;
mkdir(scratch);
addpath(scratch);
cleanup = onCleanup(@()finish(scratch));
helpers=src(strfind(src,'function [c,s] = sdft_step'):end);
write_copy(scratch,'check_tables',[sprintf('function check_tables\n') ...
    sprintf('for n=int32(20:256)\n[a,b]=sdft_step(n,single(2*pi),true); [c,d]=sdft_step(n,single(2*pi),false); assert(max(abs([a-c,b-d]))<1e-7); end\n') ...
    sprintf('for i=0:6, for n=0:9999, [s,c]=ref_lookup(int32(n),single(i)); a=2*pi*i*n/10000; assert(max(abs(double([s c])-[sin(a) cos(a)]))<4e-8); end; end\nend\n') helpers]);
rehash
check_tables
disp('PASS: 237 SDFT lengths and 70000 phase samples')
for mode = 1:3
  for slow = [false true]
    s = strrep(src,'MODE       = int32(2);',sprintf('MODE       = int32(%d);',mode));
    s = regexprep(s,'cfg.PLL_10MS = (true|false);','cfg.PLL_10MS = false;');

    if slow, s=strrep(s,'cfg.PLL_10MS = false;', 'cfg.PLL_10MS = true;'); end
    old=strrep(strrep(s,'REF_LUT = true;', 'REF_LUT = false;'),'SDFT_LUT = true;', 'SDFT_LUT = false;');
    assert(~strcmp(old,s))
    write_copy(scratch,'direct_trig_test',old);
    write_copy(scratch,'lookup_trig_test',s);
    clear direct_trig_test lookup_trig_test
    rehash
    A = zeros(41000,6); B = A;
    for k = 1:size(A,1)
        p = 2*pi*(k-5001)/10000;
        y = 300+4*sin(2*pi*k/200)*sqrt(1+.15*(sin(3*p)+sin(6*p)+sin(5*p)+sin(10*p)));
        if k==25001, y=0; end
        [A(k,1),A(k,2),A(k,3),A(k,4),A(k,5),A(k,6)] = direct_trig_test(y,300000,.2);
        [B(k,1),B(k,2),B(k,3),B(k,4),B(k,5),B(k,6)] = lookup_trig_test(y,300000,.2);
    end

    assert(all(isfinite(B(:))) && isequal(A(:,[3 4]),B(:,[3 4])))
    fprintf('max abs T, b0, status changes: %.6g %.6g %d\n',max(abs(A(:,1)-B(:,1))), ...
        max(abs(A(:,5)-B(:,5))),nnz((A(:,[2 6])~=B(:,[2 6])) & (A(:,[2 6])>180 | B(:,[2 6])>180)))
    assert(max(abs(A(:,1)-B(:,1)))<1e-5 && max(abs(A(:,5)-B(:,5)))<1)
    col=2; if mode==1, col=6; end
    assert(nnz(abs(B(:,col))<=180)>1000)
    fprintf('PASS mode=%d slow=%d cost identical, commands within tolerance\n',mode,slow)
  end
end
end

function s=fileread_gbk(path)
fid=fopen(path,'r'); s=native2unicode(fread(fid,inf,'*uint8')','GBK'); fclose(fid);
end

function write_copy(folder,name,s)
fid=fopen(fullfile(folder,[name '.m']),'w');
fwrite(fid,unicode2native(strrep(s,'= T_b0_adapt(',['= ' name '(']),'GBK'));
fclose(fid);
end

function finish(folder)
clear check_tables direct_trig_test lookup_trig_test
delete(fullfile(folder,'check_tables.m'))
rmpath(folder)
delete(fullfile(folder,'direct_trig_test.m'),fullfile(folder,'lookup_trig_test.m'))
rmdir(folder)
end
