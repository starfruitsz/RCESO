function verify_all
test_sdft
ramp_check
check_bench
check_gate
mode2_check
for r=[300 600]
 m=sprintf('FOC_Tadapt6_%d',r);
 load_system(m);
 rt=sfroot; ch=rt.find('-isa','Stateflow.EMChart','Path',[m '/T_adapt']);
 fid=fopen(sprintf('%d.new',r),'r');src=native2unicode(fread(fid,inf,'*uint8')','GBK');fclose(fid);
 assert(strcmp(strtrim(ch.Script),strtrim(src)))
 close_system(m,0)
end
disp('ALL_PASS')
end
