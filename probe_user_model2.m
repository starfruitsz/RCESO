function probe_user_model2()
dst = 'D:\Desktop\RCESO\_probe';
cd(dst);
mdl = 'PMSM_2Loop_ADRC';
if bdIsLoaded(mdl), close_system(mdl,0); end
load_system(mdl);
ids = {[mdl '/ADRC Speed Control1/ID1'], [mdl '/ADRC Speed Control1/ID2']};
for c=1:numel(ids)
    blk = ids{c};
    if ~exist_block(blk), fprintf('MISSING %s\n', blk); continue; end
    fprintf('\n===== %s =====\n', blk);
    ph = get_param(blk,'PortHandles');
    for k=1:numel(ph.Inport)
        l = get_param(ph.Inport(k),'Line');
        if l > 0
            sbh = get_param(l,'SrcBlockHandle');
            fprintf('  in%d <- %-22s (%s)\n', k, get_param(sbh,'Name'), get_param(sbh,'BlockType'));
        else
            fprintf('  in%d <- <unconnected>\n', k);
        end
    end
    for k=1:numel(ph.Outport)
        l = get_param(ph.Outport(k),'Line');
        if l > 0
            dbh = get_param(l,'DstBlockHandle');
            for j=1:numel(dbh)
                fprintf('  out%d -> %-22s (%s)\n', k, get_param(dbh(j),'Name'), get_param(dbh(j),'BlockType'));
            end
        end
    end
end
fprintf('\n=== DSM names ===\n');
ds = find_system(mdl,'BlockType','DataStoreMemory');
for i=1:numel(ds), fprintf('  %-24s = %s\n', get_param(ds{i},'Name'), get_param(ds{i},'DataStoreName')); end
fprintf('\n=== ADRC Speed Control1 blocks ===\n');
b = find_system([mdl '/ADRC Speed Control1'],'SearchDepth',1,'Type','Block');
for i=1:numel(b), fprintf('  %-26s %s\n', get_param(b{i},'BlockType'), get_param(b{i},'Name')); end
fprintf('DONE\n');
end

function tf = exist_block(b)
try
    get_param(b,'BlockType'); tf = true;
catch
    tf = false;
end
end
