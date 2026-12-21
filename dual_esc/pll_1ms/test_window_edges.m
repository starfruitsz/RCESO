function test_window_edges(previous)
% Compare an archived source with the current one across changing SDFT lengths.
base = fileparts(mfilename('fullpath'));
src = fileread_gbk(fullfile(base,'dual_diag','T_b0_adapt.m'));
scratch = tempname;
mkdir(scratch);
addpath(scratch);
cleanup = onCleanup(@()finish(scratch));
ref=fileread_gbk(previous);
for mode=[3 2 1]
    st=sprintf('MODE       = int32(%d);',mode);
    write_copy(scratch,'full_window_ref',strrep(ref,'MODE       = int32(2);',st));
    write_copy(scratch,'compact_window_test',strrep(src,'MODE       = int32(2);',st));
    clear full_window_ref compact_window_test
    rehash
    T=repelem([.20 .1 .25 .02 .2 .207 .219 .23 .27 .20 .10 .20],2600);
    A=zeros(1,6); B=A;
    for k=1:numel(T)
        y=300+4*sin(2*pi*k/200)+2*cos(2*pi*k/37)+mod(k,3);
        if k==20124, y=0; end
        [A(1),~,A(2),A(3),A(4),A(5),A(6)] = full_window_ref(y,300000,T(k),4000);
        [B(1),B(2),B(3),B(4),B(5),B(6)] = compact_window_test(y,300000,T(k));
        assert(isequal(A,B) && all(isfinite(B)), 'Mismatch at tick %d mode %d',k,mode)
    end
    fprintf('PASS MODE=%d %d ticks including window changes, invalid T and restart\n',mode,numel(T))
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
