function run_b0_v3()
cd('D:\Desktop\RCESO\simulink\scaffold_pmsm');
mdl='pmsm_foc';
names = {'m2_base8','m2_base1','m2_low250','m2_Jdiv2'};
b0i   = [536.4 536.4 250 536.4];
b0l   = [300 300 50 300];
b0h   = [900 900 900 2000];
Jv    = [1.89e-5 1.89e-5 1.89e-5 9.45e-6];
MA    = [8 1 8 8];
for k=1:numel(names)
  fprintf('==== CASE %s  init=%g m_avg=%d ====\n', names{k},b0i(k),MA(k));
  if bdIsLoaded(mdl), close_system(mdl,0); end
  load_system(mdl);
  rt = sfroot; ch = rt.find('-isa','Stateflow.EMChart','Path',[mdl '/ID']);
  s = fileread('_b0_ident_m2_utf8.m');
  s = regexprep(s,'b0_init=\s*[0-9.]+;', sprintf('b0_init= %.6g;',b0i(k)),'once');
  s = regexprep(s,'b0lo\s*=\s*[0-9.]+;', sprintf('b0lo   = %.6g;',b0l(k)),'once');
  s = regexprep(s,'b0hi\s*=\s*[0-9.]+;', sprintf('b0hi   = %.6g;',b0h(k)),'once');
  s = regexprep(s,'m_avg  = [0-9]+;', sprintf('m_avg  = %d;',MA(k)),'once');
  ch.Script = s; ch.SampleTime='1e-3';
  set_param([mdl '/PMSM'],'Mechanical',sprintf('[%g 0 4 0]',Jv(k)));
  set_param(mdl,'StopTime','200');
  t0=tic; out = sim(mdl); el=toc(t0);
  tb = out.blog.time; yb = squeeze(out.blog.signals.values);
  yd = squeeze(out.dulog.signals.values);
  yf = out.flog.signals.values; w = yf(:,11);
  q = @(tt) interp1(tb,yb,tt);
  fprintf('  b0@50/85/90/120/165/199 = %.1f %.1f %.1f %.1f %.1f %.1f\n', q(50),q(85),q(90),q(120),q(165),q(199));
  fprintf('  wm mean=%.2f std=%.2f | sim=%.1fs\n', mean(w),std(w),el);
end
fprintf('DONE\n');
end
