function probe_user_model3()
dst = 'D:\Desktop\RCESO\_probe';
cd(dst);
mdl = 'PMSM_2Loop_ADRC';
if bdIsLoaded(mdl), close_system(mdl,0); end
load_system(mdl);
base = [mdl '/ADRC Speed Control1'];
% RefFilter 内容
fprintf('=== RefFilter ===\n');
b = find_system([base '/RefFilter'],'SearchDepth',1,'Type','Block');
for i=1:numel(b)
    bt=get_param(b{i},'BlockType'); nm=get_param(b{i},'Name');
    extra='';
    try, extra=get_param(b{i},'Gain'); catch, end
    try, extra=get_param(b{i},'Value'); catch, end
    fprintf('  %-18s %-18s %s\n', bt, nm, extra);
end
% RefFilter 的输入源
ph = get_param([base '/RefFilter'],'PortHandles');
for k=1:numel(ph.Inport)
    l=get_param(ph.Inport(k),'Line');
    if l>0, sb=get_param(l,'SrcBlockHandle'); fprintf('  RefFilter in%d <- %s (%s)\n',k,get_param(sb,'Name'),get_param(sb,'BlockType')); end
end
% 常数
fprintf('=== constants in ADRC ===\n');
cs = find_system(base,'SearchDepth',1,'BlockType','Constant');
for i=1:numel(cs), fprintf('  %-14s = %s\n', get_param(cs{i},'Name'), get_param(cs{i},'Value')); end
% gains in ADRC
gs = find_system(base,'SearchDepth',1,'BlockType','Gain');
for i=1:numel(gs), fprintf('  GAIN %-10s = %s\n', get_param(gs{i},'Name'), get_param(gs{i},'Gain')); end
% speedfed 的上级来源
fprintf('=== speedfed source ===\n');
ph2 = get_param(base,'PortHandles');
for k=1:numel(ph2.Inport)
    l=get_param(ph2.Inport(k),'Line');
    if l>0
        sb=get_param(l,'SrcBlockHandle');
        fprintf('  ADRC in%d <- %s (%s)\n', k, get_param(sb,'Name'), get_param(sb,'BlockType'));
    end
end
fprintf('DONE\n');
end
