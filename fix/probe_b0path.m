function probe_b0path()
ws = 'D:\Desktop\RCESO\fix';
cd(ws);
mdl = 'PMSM_2Loop_ADRC';
if bdIsLoaded(mdl), close_system(mdl,0); end
load_system(mdl);
base = [mdl '/ADRC Speed Control1'];
% 1) Saturation 参数与连接
fprintf('=== Saturation ===\n');
try
    fprintf('  UpperLimit=%s  LowerLimit=%s\n', get_param([base '/Saturation'],'UpperLimit'), get_param([base '/Saturation'],'LowerLimit'));
catch e, fprintf('  %s\n', e.message); end
% 2) ID1 out1 去向链
fprintf('=== ID1 out1 链路 ===\n');
cur = [base '/ID1'];
for step=1:8
    ph = get_param(cur,'PortHandles');
    l = get_param(ph.Outport(1),'Line');
    if l<=0, fprintf('  %s out1 无连线\n', cur); break; end
    db = get_param(l,'DstBlockHandle');
    if isempty(db), break; end
    nb = db(1);
    nm = get_param(nb,'Name'); bt = get_param(nb,'BlockType');
    extra = '';
    try, extra = get_param(nb,'OutDataTypeStr'); catch, end
    try, extra = [extra ' IC=' get_param(nb,'InitialCondition')]; catch, end
    try, extra = [extra ' U=' get_param(nb,'UpperLimit') ' L=' get_param(nb,'LowerLimit')]; catch, end
    fprintf('  %-22s (%s) %s\n', nm, bt, extra);
    cur = nb;
end
% 3) b0hat 出 ADRC 后去哪
fprintf('=== b0hat 去向 ===\n');
ph = get_param([base '/b0hat'],'PortHandles');
l = get_param(ph.Inport(1),'Line');
if l>0
    sb = get_param(l,'SrcBlockHandle'); fprintf('  b0hat <- %s\n', get_param(sb,'Name'));
end
l2 = get_param(ph.Outport(1),'Line');
if l2>0
    db = get_param(l2,'DstBlockHandle');
    for j=1:numel(db), fprintf('  b0hat -> %s (%s)\n', get_param(db(j),'Name'), get_param(db(j),'BlockType')); end
end
% 4) ADRC 内部 Gains 的具体去向
fprintf('=== Data Type Conversion3 (u 输入) ===\n');
try
    fprintf('  OutDataTypeStr=%s\n', get_param([base '/Data Type Conversion3'],'OutDataTypeStr'));
catch e, fprintf('  %s\n', e.message); end
fprintf('DONE\n');
end
