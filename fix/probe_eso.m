function probe_eso()
ws = 'D:\Desktop\RCESO\fix';
cd(ws);
mdl = 'PMSM_2Loop_ADRC';
if bdIsLoaded(mdl), close_system(mdl,0); end
load_system(mdl);
base = [mdl '/ADRC Speed Control1'];
fprintf('=== ESO2 blocks ===\n');
b = find_system([base '/ESO2'],'SearchDepth',1,'Type','Block');
for i=1:numel(b)
    bt=get_param(b{i},'BlockType'); nm=get_param(b{i},'Name');
    extra='';
    try, extra=get_param(b{i},'Gain'); catch, end
    try, extra=get_param(b{i},'Expr'); catch, end
    try, extra=get_param(b{i},'Value'); catch, end
    fprintf('  %-18s %-16s %s\n', bt, nm, char(extra));
end
fprintf('=== ESO2 outports ===\n');
ph = get_param([base '/ESO2'],'PortHandles');
for k=1:numel(ph.Outport)
    l=get_param(ph.Outport(k),'Line');
    if l>0
        db=get_param(l,'DstBlockHandle');
        for j=1:numel(db), fprintf('  out%d -> %s\n', k, get_param(db(j),'Name')); end
    end
end
fprintf('=== Fcn / Divide in ADRC ===\n');
for nm = {'Fcn','Divide','Gain','Gain1','Gain2'}
    blk=[base '/' nm{1}];
    try
        fprintf('  %s: ', nm{1});
        try, fprintf('Expr=%s ', get_param(blk,'Expr')); catch, end
        try, fprintf('Gain=%s ', get_param(blk,'Gain')); catch, end
        try, fprintf('Inputs=%s ', get_param(blk,'Inputs')); catch, end
        fprintf('\n');
    catch
    end
end
fprintf('=== ADRC 内部 ESO2 的输入 ===\n');
ph = get_param([base '/ESO2'],'PortHandles');
for k=1:numel(ph.Inport)
    l=get_param(ph.Inport(k),'Line');
    if l>0, sb=get_param(l,'SrcBlockHandle'); fprintf('  ESO2 in%d <- %s\n', k, get_param(sb,'Name')); end
end
fprintf('DONE\n');
end
