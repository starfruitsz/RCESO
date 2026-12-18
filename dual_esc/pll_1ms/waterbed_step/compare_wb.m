function compare_wb(which)
% Run from this folder. Simulation only. No on-disk SLX edits.
if nargin<1, which=1:4; end
m='FOC_Tadapt6_300';
assert(~bdIsLoaded(m),'Close FOC_Tadapt6_300 first');
load_system(m); cleanup=onCleanup(@()close_system(m,0));
rt=sfroot; ch=rt.find('-isa','Stateflow.EMChart','Path',[m '/T_adapt']);
rc=rt.find('-isa','Stateflow.EMChart','Path',[m '/RCESO_SL']);
orig=rc.Script; fid=fopen('step.new','r');src=native2unicode(fread(fid,inf,'*uint8')','GBK');fclose(fid);
% Columns: nominal b0, normalized rate, noise seed, open upper limit.
cases=[160.925 .05 20261018 1];
for k=1:size(cases,1)
    nom=cases(k,1);g=cases(k,2);seed=cases(k,3);wide=cases(k,4);
    set_param([m '/b0_nom'],'Value',num2str(nom,12));
    rc.Script=replace1(orig,'20261018',sprintf('%d',seed));
    for on=which
        s=replace1(src,'MODE       = int32(3);','MODE       = int32(2);');
        s=replace1(s,'0.0005,    0.0005',sprintf('0.0005,    %.6f',g));
        s=replace1(s,'0.015,     0.040','0.020,     0.030');
        s=replace1(s,'0.0075,    0.020','0.010,     0.015');
        limits=[-.500 5 -.525 5.025];
        if wide, limits=[-.945 Inf -.990 Inf]; end
        old={'-0.050 ]','0.300 ]','-0.110 ]','0.360 ]'};
        for q=1:4
            s=replace1(s,old{q},sprintf('%.3f ]',limits(q)));
        end
        wb=0.1*double(mod(on,2)==0); adaptive=on>=3;
        if ~adaptive,s=replace1(s,'cfg.B_PEN_EN = true;', 'cfg.B_PEN_EN = false;');end
        s=replace1(s,'LAM_WB     = single(0.0);',sprintf('LAM_WB     = single(%.1f);',wb));
        % Use unused T angle output to record post-update b0 center ratio.
        s=replace1(s,'tErr=double(phaseDeg(1));','tErr=1+double(z(2,1));');
        % Log raw cost components using display ports in simulation only
        s=replace1(s,'J_delta   = double(J_d);','J_delta   = double(e12_raw);');
        ch.Script=replace1(s,'J_equ     = double(j_equ_lp);','J_equ     = double(enon_raw);');
        fprintf('Batch %d, case %d\n',k,on);
        o=sim(m,'StopTime','300');
        t=o.log_wm.Time; y=o.log_wm.Data*30/pi; a=o.log_b0_err_deg.Data;
        c=o.log_T_err_deg.Data; b=o.log_b0hat.Data; other=o.log_Jequ.Data;
        e12=o.log_Jd.Data; J=e12+wb*other; Tnom=o.log_Tnom.Data;
        assert(all(isfinite([y a c b J]),'all') && t(end)==300);
        idx=t>=15 & t<300;
        fprintf('peak %.4f end %.4f mean rpm %.2f RMS %.2f J %.2f\n',max(c),c(end),mean(y(idx)),std(y(idx),1),mean(J(idx)));
        save(sprintf('wb_%d.mat',on),'e12','other','adaptive','wb','Tnom','t','y','a','c','b','J','nom','g','seed','wide','on','-v7');
    end
end
disp('DONE')
end
function s=replace1(s,a,b)
assert(count(s,a)==1,'Unexpected chart version at %s',a);
s=strrep(s,a,b);
end