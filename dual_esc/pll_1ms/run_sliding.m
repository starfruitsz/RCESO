function run_sliding
for r=[300 600]
 m=sprintf('FOC_Tadapt6_%d',r);
 load_system(m);
 rt=sfroot; ch=rt.find('-isa','Stateflow.EMChart','Path',[m '/T_adapt']);
 fid=fopen(sprintf('%d.new',r),'r');src=native2unicode(fread(fid,inf,'*uint8')','GBK');fclose(fid);
 ch.Script=src;save_system(m);
 fprintf('START %d\n',r)
 o=sim(m,'StopTime','60');
 t=o.log_wm.Time; y=o.log_wm.Data*30/pi;eb=o.log_b0_err_deg.Data;et=o.log_T_err_deg.Data;
 T=o.log_That.Data;Tn=o.log_Tnom.Data;b=o.log_b0hat.Data;J=o.log_Jequ.Data;
 assert(all(isfinite([y eb et T Tn b J]),'all'))
 fprintf('RPM %d changed %d %d valid %d %d\n',r,nnz(diff(eb)),nnz(diff(et)),nnz(eb~=360),nnz(et~=360))
 save(sprintf('run%d.mat',r),'t','y','eb','et','b','T','Tn','J','-v7')
 close_system(m,0)
end
disp('DONE')
end
