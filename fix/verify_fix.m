function verify_fix()
ws = 'D:\Desktop\RCESO\fix';
cd(ws);
mdl = 'PMSM_2Loop_ADRC_fix';
if bdIsLoaded(mdl), close_system(mdl,0); end
load_system(mdl);
base = [mdl '/ADRC Speed Control1'];
ph = get_param([base '/ID1'],'PortHandles');
for k=1:numel(ph.Inport)
    l = get_param(ph.Inport(k),'Line');
    if l>0
        sb = get_param(l,'SrcBlockHandle');
        fprintf('in%d <- %-22s (%s)\n', k, get_param(sb,'Name'), get_param(sb,'BlockType'));
    else
        fprintf('in%d <- <none>\n', k);
    end
end
fprintf('Constant2 = %s\n', get_param([base '/Constant2'],'Value'));
fprintf('OK\n');
end
