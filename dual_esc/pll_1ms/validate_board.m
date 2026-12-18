Simulink.fileGenControl('set','CacheFolder',fullfile(pwd,'slprj','boardwb'),'createDir',true)
verify_dual_diag
cd dual_diag
cfg=coder.config('lib');
codegen -config cfg T_b0_adapt -args {300,300000,.2,4000} -c -d ../slprj/wb_diag
disp('BOARD_PASS')
