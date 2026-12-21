function verify_dual_diag(useRecursive)
fid=fopen('dual_diag/T_b0_adapt.m','r');
src=native2unicode(fread(fid,inf,'*uint8')','GBK');fclose(fid);
if nargin==1
 assert(islogical(useRecursive) && isscalar(useRecursive))
 value='false';
 if useRecursive,value='true';end
 src=regexprep(src,'cfg\.REF_RECURSIVE = (true|false);',['cfg.REF_RECURSIVE = ' value ';']);
end
src=legacy_model_script(src);
m='FOC_Tadapt6_300';
load_system(m); finish=onCleanup(@()close_system(m,0));
rt=sfroot; ch=rt.find('-isa','Stateflow.EMChart','Path',[m '/T_adapt']);
modes=[1 2 3 2];
for trial=1:4
 mode=modes(trial);
 ch.Script=strrep(strrep(src,char(13),''),'MODE       = int32(2);',sprintf('MODE       = int32(%d);',mode));
 % Accelerate the interval for tests only. Keep the 10 s observation window.
 if trial==4
  ch.Script=strrep(ch.Script,'cfg.ASSIST = false;','cfg.ASSIST = true;');
  ch.Script=strrep(ch.Script,'params.RECHECK_S = single(30);','params.RECHECK_S = single(2);');
 end
 fprintf('START mode %d\n',mode)
 o=sim(m,'StopTime','32');
 eb=o.log_b0_err_deg.Data;et=o.log_T_err_deg.Data;
 T=o.log_That.Data;Tn=o.log_Tnom.Data;b=o.log_b0hat.Data;
 assert(all(isfinite([eb et T Tn b]),'all'))
 if mode==3
  assert(all(eb<=360 & et<=360) && any(eb~=360 & et~=360))
 else
  if mode==1
   code=eb;deg=et;assert(max(b)-min(b)<1e-6 && max(abs(T-Tn))>1e-6)
  else
   code=et;deg=eb;assert(max(abs(T-Tn))<1e-6 && max(b)>min(b))
  end
  disp(unique(code)')
  assert(all(code>=360 & code<=379) && any(code==365) && any(code==374 | code==376))
  if trial==4
   assert(nnz(code==379)>=10000)
  else
   assert(~any(code==378 | code==379))
  end
  assert(all(abs(deg)<=180 | deg==360) && any(deg~=360))
 end
 fprintf('PASS mode %d\n',mode)
end
end
