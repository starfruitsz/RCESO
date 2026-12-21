function test_dynamic
clear T_b0_adapt
assert(nargin('T_b0_adapt')==3 && nargout('T_b0_adapt')==6)
for k=1:18000
 [t,eb,~,~,b,et]=T_b0_adapt(300+sin(k*.0314),200000,.2);
 assert(all(isfinite([t b eb et])))
end
[t,eb,~,~,b,et]=T_b0_adapt(0,200000,.2);assert(t==.2 && isfinite(b) && b>0 && eb==360 && et==360)
disp('ROOT_PASS')
end
