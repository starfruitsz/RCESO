function test_dynamic
src=fileread('core.txt');
assert(contains(strrep(fileread('test_sdft.m'),char(13),''),strrep(strtrim(src),char(13),'')));
% The .new model snapshots are outside the standalone MATLAB scope.
for file={'T_b0_adapt.m','bench/T_b0_adapt.m'}
 fid=fopen(file{1},'r');s=native2unicode(fread(fid,inf,'*uint8')','GBK');fclose(fid);
 assert(contains(strrep(s,char(13),''),strrep(strtrim(src),char(13),'')))
end
for k=1:18000
 [t,~,eb,~,~,b,et]=T_b0_adapt(300+sin(k*.0314),200000,.2,5);
 assert(all(isfinite([t b eb et])))
end
[t,~,eb,~,~,b,et]=T_b0_adapt(0,200000,.2,5);assert(t==.2 && b==200000 && eb==360 && et==360)
disp('ROOT_PASS')
end
