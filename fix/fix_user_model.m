function fix_user_model()
ws = 'D:\Desktop\RCESO\fix';
cd(ws);
mdl = 'PMSM_2Loop_ADRC';
if bdIsLoaded(mdl), close_system(mdl,0); end
load_system(mdl);
base = [mdl '/ADRC Speed Control1'];
% --- 1) Constant2 去向 ---
ph = get_param([base '/Constant2'],'PortHandles');
l = get_param(ph.Outport(1),'Line');
fprintf('Constant2 value = %s\n', get_param([base '/Constant2'],'Value'));
if l > 0
    db = get_param(l,'DstBlockHandle');
    for j=1:numel(db)
        fprintf('  Constant2 -> %s (%s)\n', get_param(db(j),'Name'), get_param(db(j),'BlockType'));
    end
else
    fprintf('  Constant2 无输出连线\n');
end
% --- 2) ID1 in7 现状 ---
ph = get_param([base '/ID1'],'PortHandles');
l7 = get_param(ph.Inport(7),'Line');
if l7 > 0
    sb = get_param(l7,'SrcBlockHandle');
    fprintf('ID1 in7 现接: %s (%s)\n', get_param(sb,'Name'), get_param(sb,'BlockType'));
end
% --- 3) 改接 ---
try
    delete_line(base, 'RefFilter/1', 'ID1/7');
    fprintf('已删除 RefFilter->ID1/7\n');
catch e
    fprintf('删除连线失败: %s\n', e.message);
end
try
    add_line(base, 'Constant2/1', 'ID1/7', 'autorouting','on');
    fprintf('已添加 Constant2->ID1/7\n');
catch e
    fprintf('添加连线失败: %s\n', e.message);
end
% --- 4) 校验 ---
ph = get_param([base '/ID1'],'PortHandles');
l7 = get_param(ph.Inport(7),'Line');
if l7 > 0
    sb = get_param(l7,'SrcBlockHandle');
    fprintf('改后 ID1 in7 <- %s\n', get_param(sb,'Name'));
end
% --- 5) 另存 ---
out = [ws '\PMSM_2Loop_ADRC_fix.slx'];
save_system(mdl, out);
fprintf('已保存: %s\n', out);
fprintf('DONE\n');
end
