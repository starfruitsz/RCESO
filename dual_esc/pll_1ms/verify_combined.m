function verify_combined
% Reproduce the D experiment from current simulation source, in memory only.
m='FOC_Tadapt6_300';assert(~bdIsLoaded(m));
load_system(m); cleanup=onCleanup(@()close_system(m,0));
rt=sfroot; ch=rt.find('-isa','Stateflow.EMChart','Path',[m '/T_adapt']);
fid=fopen('300.new','r');src=native2unicode(fread(fid,inf,'*uint8')','GBK');fclose(fid);
set_param([m '/b0_nom'],'Value','160.925');
s=strrep(src,'MODE       = int32(3);','MODE       = int32(2);');
s=strrep(s,'0.015,     0.040','0.020,     0.030');
s=strrep(s,'0.0075,    0.020','0.010,     0.015');
old={'-0.050 ]','0.300 ]','-0.110 ]','0.360 ]'};
limits=[-.945 Inf -.990 Inf];
for q=1:4
 assert(count(s,old{q})==1)
 s=strrep(s,old{q},sprintf('%.3f ]',limits(q)));
end
ch.Script=strrep(s,'tErr=double(phaseDeg(1));','tErr=1+double(z(2,1));');
o=sim(m,'StopTime','300');
ref=load('waterbed_step/wb_4.mat');
assert(isequal(o.log_wm.Data*30/pi,ref.y) && isequal(o.log_T_err_deg.Data,ref.c))
assert(isequal(o.log_b0_err_deg.Data,ref.a) && isequal(o.log_b0hat.Data,ref.b))
disp('D_REPLAY_PASS')
end