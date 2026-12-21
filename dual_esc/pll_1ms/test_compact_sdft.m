function test_compact_sdft
% Compare compact and full demodulation on identical inputs, including restart.
base = fileparts(mfilename('fullpath'));
src = fileread_gbk(fullfile(base,'dual_diag','T_b0_adapt.m'));
scratch = tempname;
mkdir(scratch);
addpath(scratch);
cleanup = onCleanup(@()finish(scratch));
for mode = 1:3
  for slow = [false true]
    s = strrep(src,'MODE       = int32(2);',sprintf('MODE       = int32(%d);',mode));
    s = regexprep(s,'cfg.PLL_10MS = (true|false);','cfg.PLL_10MS = false;');

    if slow, s=strrep(s,'cfg.PLL_10MS = false;', 'cfg.PLL_10MS = true;'); end
    old=strrep(s,'cfg,zeros(4,1,''single''))','cfg,zeros(8,1,''single''))');
    assert(~strcmp(old,s))
    write_copy(scratch,'full_window_ref',old);
    write_copy(scratch,'compact_window_test',s);
    clear full_window_ref compact_window_test
    rehash
    A = zeros(41000,6); B = A;
    for k = 1:size(A,1)
        p = 2*pi*(k-5001)/10000;
        y = 300+4*sin(2*pi*k/200)*sqrt(1+.15*(sin(3*p)+sin(6*p)+sin(5*p)+sin(10*p)));
        if k==25001, y=0; end
        [A(k,1),A(k,2),A(k,3),A(k,4),A(k,5),A(k,6)] = full_window_ref(y,300000,.2);
        [B(k,1),B(k,2),B(k,3),B(k,4),B(k,5),B(k,6)] = compact_window_test(y,300000,.2);
    end

    assert(isequal(A,B) && all(isfinite(B(:))))
    col=2; if mode==1, col=6; end
    assert(nnz(abs(B(:,col))<=180)>1000)
    fprintf('PASS mode=%d slow=%d all six outputs identical\n',mode,slow)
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
clear full_window_ref compact_window_test
rmpath(folder)
delete(fullfile(folder,'full_window_ref.m'),fullfile(folder,'compact_window_test.m'))
rmdir(folder)
end
