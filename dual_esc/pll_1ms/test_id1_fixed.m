function test_id1_fixed
% Compile an unsaved MATLAB Function block with variable-size signals disabled.
base=fileparts(mfilename('fullpath'));
fid=fopen(fullfile(base,'dual_diag','T_b0_adapt.m'),'rb');
src=native2unicode(fread(fid,inf,'*uint8')','GBK'); fclose(fid);
[~,mdl]=fileparts(tempname);
new_system(mdl);
cleanup=onCleanup(@()close_system(mdl,0));
set_param(mdl,'Solver','FixedStepDiscrete','FixedStep','0.001','SupportVariableSizeSignals','off');
blk=[mdl '/ID1'];
add_block('simulink/User-Defined Functions/MATLAB Function',blk);
chart=find(sfroot,'-isa','Stateflow.EMChart','Path',blk);
chart.Script=src;
for k=1:3
    port=['In' num2str(k)];
    add_block('simulink/Sources/In1',[mdl '/' port],'PortDimensions','1','SampleTime','0.001');
    add_line(mdl,[port '/1'],['ID1/' num2str(k)]);
end
for k=1:6
    port=['Out' num2str(k)];
    add_block('simulink/Sinks/Out1',[mdl '/' port]);
    add_line(mdl,['ID1/' num2str(k)],[port '/1']);
end
for mode=[2 1 3]
    chart.Script=strrep(src,'MODE       = int32(2);',sprintf('MODE       = int32(%d);',mode));
    set_param(mdl,'SimulationCommand','update');
    fprintf('PASS Simulink ID1 fixed dimensions MODE=%d\n',mode)
end
end
