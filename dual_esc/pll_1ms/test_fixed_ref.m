function test_fixed_ref(slowCenters,slowPLL)
if nargin<2,slowPLL=false;end
if nargin==0,slowCenters=false;end
% Require fixed-size arrays, as in the embedded ID1 build.
base=fileparts(mfilename('fullpath'));
fid=fopen(fullfile(base,'dual_diag','T_b0_adapt.m'),'rb');
src=fread(fid,inf,'*uint8')'; fclose(fid);
scratch=tempname; mkdir(scratch);
cwd=pwd; cleanup=onCleanup(@()cd(cwd));
cd(scratch)
cfg=coder.config('lib');
cfg.TargetLang='C';
cfg.TargetLangStandard='C89/C90 (ANSI)';
cfg.EnableVariableSizing=false;
cfg.GenCodeOnly=true;
for mode=[3 1 2]
    code=strrep(char(src),'MODE       = int32(2);',sprintf('MODE       = int32(%d);',mode));
    code=strrep(code,'PLL_10MS = true','PLL_10MS = false');
    code=strrep(code,'_ADAPT_10MS = true','_ADAPT_10MS = false');
    if slowPLL
        code=strrep(code,'PLL_10MS = false','PLL_10MS = true');
        assert(contains(code,'PLL_10MS = true'))
    end
    if slowCenters
        code=strrep(code,'T_ADAPT_10MS = false','T_ADAPT_10MS = true');
        code=strrep(code,'B0_ADAPT_10MS = false','B0_ADAPT_10MS = true');
        assert(contains(code,'T_ADAPT_10MS = true') && contains(code,'B0_ADAPT_10MS = true'))
    end
    assert(contains(code,sprintf('MODE       = int32(%d);',mode)))
    fid=fopen('T_b0_adapt.m','wb'); fwrite(fid,uint8(code),'uint8'); fclose(fid);
    clear T_b0_adapt
    rehash
    out=fullfile(scratch,sprintf('mode%d',mode));
    codegen('-config',cfg,'T_b0_adapt','-args',{0,0,0},'-d',out);
    fprintf('PASS fixed-size C generation, MODE=%d, %s\n',mode,out)
end
end
