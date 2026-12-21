function mode2_diag_sim
for r=300
 m=sprintf('FOC_Tadapt6_%d',r);
 load_system(m);
 rt=sfroot; ch=rt.find('-isa','Stateflow.EMChart','Path',[m '/T_adapt']);
 fid=fopen('mode2_diag/T_b0_adapt.m','r');src=native2unicode(fread(fid,inf,'*uint8')','GBK');fclose(fid);
 src=legacy_model_script(src);
 assert(~isempty(regexp(src,'MODE\s*=\s*int32\(2\);','once')))
 src=strrep(src,char(13),'');
 ch.Script=src;
 fprintf('START %d\n',r)
 o=sim(m,'StopTime','22');
 t=o.log_wm.Time; y=o.log_wm.Data*30/pi;eb=o.log_b0_err_deg.Data;et=o.log_T_err_deg.Data;
 T=o.log_That.Data;Tn=o.log_Tnom.Data;b=o.log_b0hat.Data;J=o.log_Jequ.Data;
 assert(all(isfinite([y eb et T Tn b J]),'all'))
 fprintf('RPM %d changed %d %d valid %d %d\n',r,nnz(diff(eb)),nnz(diff(et)),nnz(eb~=360),nnz(et~=360))
 disp(unique(et)')
 assert(any(et==365) && any(et>=366) && max(abs(T-Tn))<1e-6 && max(b)>min(b))
 save(sprintf('mode2_diag_%d.mat',r),'t','y','eb','et','b','T','Tn','J','-v7')
 close_system(m,0)
end
disp('DONE')
end
