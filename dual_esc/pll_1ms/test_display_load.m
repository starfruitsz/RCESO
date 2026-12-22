function test_display_load
% Compare display rates at fixed 1 ms PLL on identical inputs, including reacquisition.
base = fileparts(mfilename('fullpath'));
src = fileread_gbk(fullfile(base,'dual_diag','T_b0_adapt.m'));
scratch = tempname;
mkdir(scratch);
addpath(scratch);
cleanup = onCleanup(@()finish(scratch));
gate=str2double(regexp(src,'params[.]GATE_MS = int32[(]([0-9]+)[)]','tokens','once'));
stop=1+ceil(25000/gate)*gate;
restart=stop+gate+9999;
for mode = 1:3
    s = strrep(src,'MODE       = int32(2);',sprintf('MODE       = int32(%d);',mode));
    s = regexprep(s,'cfg.PLL_10MS = (true|false);','cfg.PLL_10MS = false;');
    s=strrep(s,'cfg.DISPLAY_10MS = true;', 'cfg.DISPLAY_10MS = false;');
    write_copy(scratch,'fast_phase',s);
    write_copy(scratch,'slow_phase',strrep(s,'cfg.DISPLAY_10MS = false;','cfg.DISPLAY_10MS = true;'));
    clear fast_phase slow_phase
    rehash
    A = zeros(41000,6); B = A;
    for k = 1:size(A,1)
        p = 2*pi*(k-5001)/10000;
        y = 300+4*sin(2*pi*k/200)*sqrt(1+.15*(sin(3*p)+sin(6*p)+sin(5*p)+sin(10*p)));
        if k==stop, y=0; end
        [A(k,1),A(k,2),A(k,3),A(k,4),A(k,5),A(k,6)] = fast_phase(y,300000,.2);
        [B(k,1),B(k,2),B(k,3),B(k,4),B(k,5),B(k,6)] = slow_phase(y,300000,.2);
    end
    if mode~=3, assert(isequal(A,B)); continue; end
    % Keep status codes and validity timing exact. Only valid angles may differ.
    cols = [1 3 4 5];
    if mode==1, cols=[cols 2]; elseif mode==2, cols=[cols 6]; end
    assert(isequal(A(:,cols),B(:,cols)) && all(isfinite(B(:))))
    for j=setdiff([2 6],cols)
        assert(isequal(A(:,j)==360,B(:,j)==360))
        valid = abs(B(:,j))<=180;
        assert(nnz(valid)>1000 && any(A(valid,j)~=B(valid,j)))
        assert(all(~valid(stop:(restart-1))))
        changes = find(diff(B(:,j))~=0 & valid(1:end-1) & valid(2:end));
        phase = 5*(j==2)+4*contains(src,'cfg.SHIFT_DISPLAY = true;');
        scheduled = changes+1;
        assert(isequal(B(scheduled,j),A(scheduled,j)))
        assert(isequal(A([15000 restart],j),B([15000 restart],j)))
        assert(all(mod(changes(changes<stop-1)+1-15000,10)==phase))
        assert(all(mod(changes(changes>(restart-1))+1-restart,10)==phase))
    end
    fprintf('PASS MODE=%d: control, cost, validity, status, 10 ms phase schedule\n',mode)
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
clear fast_phase slow_phase
rmpath(folder)
delete(fullfile(folder,'fast_phase.m'),fullfile(folder,'slow_phase.m'))
rmdir(folder)
end
