function test_harmonic_cost
% Run from pll_1ms. Test the public outputs at the first full window.
% J_equ has no EMA history at that point. Test all five standalone copies.
base = fileparts(mfilename('fullpath'));
folders = {fullfile(base,'..','..'),base,fullfile(base,'bench'), ...
    fullfile(base,'dual_diag'),fullfile(base,'mode2_diag')};
origin = pwd;
restore = onCleanup(@() cd(origin));
weights = [1 1 .30 .30 .30 .10];
signals = [eye(6)*8; 2 3 4 5 6 7; zeros(1,6)];
for f = 1:numel(folders)
    cd(folders{f});
    for N = [20 100 200 250]
        for a = signals'
            clear T_b0_adapt
            t = (0:N-1)'*(2*pi/N);
            y = 300 + sin(t*(1:6) + (1:6)*0.37)*a;
            for k = 1:N
                [~,~,jd,j] = T_b0_adapt(y(k),300000,N/1000);
                if k < N, assert(j == 0 && jd == 0); end
            end
            expected = 50 * weights * (a.^2);
            assert(abs(j-expected) < 2, 'J error %.5g at N=%d',j-expected,N)
            assert(abs(jd-50*sum(a(1:2).^2)) < .5)
        end
    end
    % Sliding windows, then change from 200 to 100 samples. Check that
    % the old cost decays to the new pure 5x target after the EMA settles.
    clear T_b0_adapt
    for k = 1:18000
        if k <= 2000
            T = .2; y = 300 + 8*cos(2*pi*k/200);
        else
            T = .1; y = 300 + 8*sin(2*pi*5*k/100);
        end
        [th,be,jd,j,bh,te] = T_b0_adapt(y,300000,T);
        assert(all(isfinite([th,be,jd,j,bh,te])))
        if k >= 200 && k <= 2000, assert(abs(j-3200)<10); end
    end
    assert(abs(j-960)<3 && jd<.1)
    fprintf('PASS %s, 5x after resize = %.5f\n',which('T_b0_adapt'),j)
end
clear T_b0_adapt
end
