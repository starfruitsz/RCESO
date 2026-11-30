function [b0out, duout] = b0_ident_m6_lite(iq, u, ge1, e1, v, w, wref)
%#codegen
% 【重要】本块不做任何标幺化/归一化：
%   u、iq、w 三个输入一律按原始值使用，不除以 IBASE、wref 或任何常数。
%   唯一的比值是 r_ss = |w-wlp|/|w|，用于稳态判据，是同一信号自身的相对量。
% b0 在线辨识 —— 四波零和权重版（RAM 最小）
%
% 原理：M_k = b*A_k*K + f（f 为模长恒定的复相量）
%   取零和权重 w_k：sum(w)=0（消 f），sum(w*A)=1（归一化信号）
%   最小方差权重：w_k = (A_k - mean(A)) / sum((A-mean(A))^2)
%   A = [0.05 0.09 0.13 0.17]  ->  w = [-7.5 -2.5 +2.5 +7.5]
%   估计：CN = sum(w_k * Sd*Y_k)，CD = sum(w_k * Q_k)，b = |CN|/|CD|
%
% 时序（burst 4 s，周期 10 s；波间隔 1 s）：
%   波k 起点 (k-1)*1.0 s，注入 0.5 s，采集 0.1~0.5 s（400 拍 = 26 整周期）
%   波间隔 1.0 s 满足：65 Hz x 1 s = 65 整周期；f_rot x 1 s 为整数圈
%   y 严格等于 w（不做归一化）
% ==================== 参数 ====================
dT     = 1e-3;
f_inj  = 65;
A1 = 0.05; A2 = 0.09; A3 = 0.13; A4 = 0.17;   % 四波幅值
W1 = -7.5; W2 = -2.5; W3 = 2.5; W4 = 7.5;      % 零和权重
wave   = 0;
b0_init= 34000;
b0lo   = 5000;
b0hi   = 80000;
kp     = 75.36;
upd_on = 1;
t_start= 8.0;
w_ss   = 0.02;
tau_w  = 0.2;
w_hold = 0.1;
n_set  = 100;     % 0.1 s 建稳态
n_win  = 400;     % 0.4 s 采集
n_wave = 1000;    % 1.0 s 波间隔
n_bur  = 4000;    % 4.0 s burst
n_per  = 10000;   % 10 s 周期
al     = 0.85;
warm_b = 3;
k_lo   = 0.00;
k_hi   = 1.60;
d1     = 0.10;
d2     = 0.20;
dmax   = 0.50;
abase  = 0.30;
mu     = 0.35;
nfrz   = 4;
nident = 6;       % 6 次更新（每次 10 s）
% ---- 类型统一 ----
iqd  = double(iq);
wd   = double(w);
yd   = wd;
persistent init ph acc nacc active tick nxtick tstart el
persistent b0v goal gv base bvalid nest blast nblast nburst frozen wlp wcnt
persistent CN CD AW navg
persistent cyc sdC
if isempty(init)
    init = 1; ph = 0;
    acc = zeros(1,4); nacc = 0; active = 0;
    tick = 0; nxtick = round(t_start/dT); tstart = 0;
    b0v = b0_init; goal = b0_init; gv = 0; wlp = wd; wcnt = 0;
    base = 0; bvalid = 0; nest = 0;
    blast = zeros(1,4); nblast = 0; nburst = 0; frozen = 0;
    CN = 0 + 0i; CD = 0 + 0i; AW = 0; navg = 0;
    cyc = f_inj*dT;
    sdC = (exp(1i*2*pi*f_inj*dT) - 1)/dT;
end
% ---- b0 低通 ----
if gv ~= 0
    b0v = b0v + (1 - exp(-dT/(50/kp)))*(goal - b0v);
    if abs(goal - b0v) <= 1e-4*abs(goal)
        b0v = goal; gv = 0;
    end
end
% ---- 转速低通 ----
wlp = wlp + (wd - wlp)*min(dT/max(tau_w, dT), 1);
if abs(wd) > 1e-6
    r_ss = abs(wd - wlp)/abs(wd);
else
    r_ss = 1;
end
if (w_ss > 0) && (r_ss < w_ss)
    wcnt = wcnt + 1;
else
    wcnt = 0;
end
% ---- 调度 ----
tick = tick + 1;
du = 0;
if (upd_on ~= 0) && (~active) && (~frozen) && (tick >= nxtick)
    ok_ss = (w_ss <= 0) || (wcnt >= round(w_hold/dT));
    if ok_ss
        ph = mod(0.6180339887*double(nburst + 1), 1);
        active = 1; tstart = tick;
        nacc = 0; acc(:) = 0;
        CN = 0 + 0i; CD = 0 + 0i;
    end
end
if active
    el = tick - tstart;
    ph = ph + cyc;
    if ph >= 1, ph = ph - 1; end
    c = cos(2*pi*ph); s = sin(2*pi*ph);
    if wave == 1
        if s >= 0, wv = 1; else, wv = -1; end
    elseif wave == 2
        a4 = ph*4;
        if a4 < 1,        wv = a4;
        elseif a4 < 3,    wv = 2 - a4;
        else,             wv = a4 - 4;
        end
    else
        wv = s;
    end
    if el < n_bur
        kk = floor(el/n_wave) + 1;
        tw = el - (kk - 1)*n_wave;
        if kk == 1
            amp = A1; wgt = W1;
        elseif kk == 2
            amp = A2; wgt = W2;
        elseif kk == 3
            amp = A3; wgt = W3;
        else
            amp = A4; wgt = W4;
        end
        if tw < 500
            du = amp*wv;
            if tw >= n_set
                acc(1) = acc(1) + iqd*c;   acc(2) = acc(2) + iqd*s;
                acc(3) = acc(3) + yd*c;    acc(4) = acc(4) + yd*s;
                nacc = nacc + 1;
                if nacc >= n_win
                    kk2 = 2/nacc;
                    Qc = kk2*(acc(1) - 1i*acc(2));
                    Yc = kk2*(acc(3) - 1i*acc(4));
                    % 零和权重累加：sum(w)=0 消 f
                    CN = CN + wgt*sdC*Yc;
                    CD = CD + wgt*Qc;
                    AW = AW + abs(wgt);
                    acc(:) = 0; nacc = 0;
                end
            end
        else
            du = 0;
        end
    else
        % ---- burst 结束：出一次估计 ----
        active = 0;
        nburst = nburst + 1;
        navg = navg + 1;
        dsum = abs(CD);
        ok_b = 0;
        bq = 0;
        if dsum > 1e-9
            if (k_lo <= 0) || ((dsum >= k_lo) && (dsum <= k_hi))
                bq = abs(CN)/abs(CD);
                bq = min(max(bq, b0lo), b0hi);
                ok_b = 1;
            end
        end
        if ok_b > 0
            if ~bvalid
                base = bq; bvalid = 1; goal = bq; gv = 1; nest = 1;
            else
                dd = abs(bq - base)/max(abs(base),1e-9);
                if dd <= d1
                    wgt2 = 1;
                elseif dd <= dmax
                    wgt2 = exp(-(dd - d1)/max(d2,1e-9));
                else
                    wgt2 = exp(-(dmax - d1)/max(d2,1e-9));
                end
                goal = b0v + abase*wgt2*(bq - b0v); gv = 1;
                base = base + mu*(bq - base);
                nest = nest + 1;
            end
            if nblast < nfrz
                nblast = nblast + 1; blast(nblast) = bq;
            else
                blast(1:nfrz-1) = blast(2:nfrz); blast(nfrz) = bq;
            end
        end
        if nburst >= nident
            nf = nblast;
            if nf >= 1
                bs = 0;
                for i = 1:nf
                    bs = bs + blast(i);
                end
                b0v = bs/nf; goal = b0v; gv = 0; frozen = 1;
                nxtick = tick + round(3600/dT);
            else
                nxtick = tick + round(60/dT);
            end
        else
            nxtick = tstart + n_per;
        end
        acc(:) = 0; nacc = 0;
        CN = 0 + 0i; CD = 0 + 0i; AW = 0;
    end
end
b0out = b0v;
duout = du;
end
