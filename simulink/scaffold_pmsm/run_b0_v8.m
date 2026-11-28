function run_b0_v8()
cd('D:\Desktop\RCESO\simulink\scaffold_pmsm');
mdl='pmsm_foc';
% 用例：{算法, 干扰频率Hz, 干扰幅值Nm}
cases = {
  'm5', 0,    0
  'm5', 65.0, 0.02
  'm5', 65.4, 0.02
  'm6', 0,    0
  'm6', 65.0, 0.02
  'm6', 65.4, 0.02
};
BTRUE = 536.4*62.832;   % 33698
for k=1:size(cases,1)
  alg = cases{k,1}; fi = cases{k,2}; fa = cases{k,3};
  fprintf('==== %s  fint=%.1f  amp=%.3f ====\n', alg, fi, fa);
  if bdIsLoaded(mdl), close_system(mdl,0); end
  load_system(mdl);
  rt = sfroot; ch = rt.find('-isa','Stateflow.EMChart','Path',[mdl '/ID']);
  if strcmp(alg,'m5')
      s = fileread('_b0_ident_m5_lite_utf8.m');
      s = regexprep(s,'nident = 24;','nident = 8;');
  else
      s = fileread('_b0_ident_m6_lite_utf8.m');
  end
  s = regexprep(s,'b0_init=\s*[0-9.]+;', 'b0_init= 34000;','once');
  s = regexprep(s,'b0lo\s*=\s*[0-9.]+;', 'b0lo   = 5000;','once');
  s = regexprep(s,'b0hi\s*=\s*[0-9.]+;', 'b0hi   = 80000;','once');
  ch.Script = s; ch.SampleTime = '1e-3';
  set_param([mdl '/PMSM'],'Mechanical','[1.89e-5 0 4 0]');
  if fa > 0
      set_param([mdl '/TLf'],'Amplitude',sprintf('%g',fa),'Frequency',sprintf('%g',2*pi*fi),'Phase','0');
  else
      set_param([mdl '/TLf'],'Amplitude','0');
  end
  set_param(mdl,'StopTime','150');
  t0=tic; out = sim(mdl); el=toc(t0);
  tb = out.blog.time; yb = squeeze(out.blog.signals.values);
  q = @(tt) interp1(tb,yb,tt);
  vals = [q(30) q(50) q(80) q(120) q(149)];
  err = 100*(vals(end)-BTRUE)/BTRUE;
  fprintf('  b0@30/50/80/120/149 = %.0f %.0f %.0f %.0f %.0f\n', vals);
  fprintf('  final=%.0f  err=%.2f%%  (true=%.0f)  | sim=%.1fs\n', vals(end), err, BTRUE, el);
end
fprintf('DONE\n');
end
