function check_bench
homeDir=pwd;
restore=onCleanup(@()cd(homeDir));
cd('bench')
clear T_b0_adapt
assert(strcmpi(which('T_b0_adapt'),fullfile(pwd,'T_b0_adapt.m')))
for k=1:18000
 [t,eb,~,~,b,et]=T_b0_adapt(-300+sin(k*.0314),200000,.2);
 assert(all(isfinite([t b eb et])))
end
assert(b~=200000)
[t,eb,~,~,b,et]=T_b0_adapt(0,200000,.2);
assert(t==.2 && isfinite(b) && b>0 && eb==360 && et==360)
disp('BENCH_PASS')
end
