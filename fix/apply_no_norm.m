function apply_no_norm()
ws = 'D:\Desktop\RCESO\fix';
cd(ws);
mdl = 'PMSM_2Loop_ADRC';
if bdIsLoaded(mdl), close_system(mdl,0); end
load_system(mdl);
rt = sfroot;
ch = rt.find('-isa','Stateflow.EMChart','Path',[mdl '/ADRC Speed Control1/ID1']);
s = fileread('_ID1_script_utf8.m');
ch.Script = s;
% 校验脚本里确实没有除法
hasDiv = ~isempty(strfind(s,'wd/wrd'));
fprintf('脚本含 wd/wrd: %d\n', hasDiv);
hasYd = ~isempty(strfind(s,'yd = wd;'));
fprintf('脚本含 yd = wd;: %d\n', hasYd);
out = [ws '\PMSM_2Loop_ADRC_fix2.slx'];
save_system(mdl, out);
fprintf('已保存: %s\n', out);
close_system(mdl,0);
fprintf('DONE\n');
end
