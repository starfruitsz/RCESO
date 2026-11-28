function probe_user_model()
src = 'C:\Users\28447\xwechat_files\wxid_bkd61uw8907922_7d0e\msg\file\2026-11\PMSM_2Loop_ADRC.slx';
dst = 'D:\Desktop\RCESO\_probe';
if ~exist(dst,'dir'), mkdir(dst); end
copyfile(src, fullfile(dst,'PMSM_2Loop_ADRC.slx'));
cd(dst);
mdl = 'PMSM_2Loop_ADRC';
if bdIsLoaded(mdl), close_system(mdl,0); end
load_system(mdl);
fprintf('=== solver: %s  step %s  stop %s ===\n', get_param(mdl,'Solver'), get_param(mdl,'FixedStep'), get_param(mdl,'StopTime'));
b = find_system(mdl,'SearchDepth',1,'Type','Block');
fprintf('=== %d top-level blocks ===\n', numel(b));
for i=1:numel(b)
    bt = get_param(b{i},'BlockType');
    nm = get_param(b{i},'Name');
    fprintf('%-28s %s\n', bt, nm);
end
fprintf('\n=== charts ===\n');
rt = sfroot;
chs = rt.find('-isa','Stateflow.EMChart');
for i=1:numel(chs)
    s = chs(i).Script;
    nl = find(s==newline,1);
    if isempty(nl), head=s; else, head=s(1:min(nl-1,120)); end
    fprintf('[%d] %s | ts=%s | in=%d out=%d\n     %s\n', i, chs(i).Path, chs(i).SampleTime, numel(chs(i).Inputs), numel(chs(i).Outputs), head);
end
fprintf('\n=== constants / gains ===\n');
cs = find_system(mdl,'SearchDepth',1,'BlockType','Constant');
for i=1:numel(cs), fprintf('CONST %-24s = %s\n', get_param(cs{i},'Name'), get_param(cs{i},'Value')); end
gs = find_system(mdl,'SearchDepth',1,'BlockType','Gain');
for i=1:numel(gs), fprintf('GAIN  %-24s = %s\n', get_param(gs{i},'Name'), get_param(gs{i},'Gain')); end
fprintf('\nDONE\n');
end
