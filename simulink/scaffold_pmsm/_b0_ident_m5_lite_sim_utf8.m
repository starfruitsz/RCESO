function [b0out, duout] = b0_ident_m5_lite_sim(iq, u, ge1, e1, v, w, wref)
%#codegen
% b0 在线辨识 —— 双幅值差分版（RAM 精简）
%
% 原理：同一 burst 内用两个不同幅值注入，背景干扰与幅值无关，差分即消掉：
%   M1 = b*A1*I + c ,  M2 = b*A2*I + c
%   b  = |Sd*(Y2-Y1)| / |I2-I1|
% 时序（burst 周期 5 s，总注入 0.9 s）：
%   0.00-0.10 s  幅值 A1 注入，建稳态（不采集）
%   0.10-0.50 s  窗A：A1=0.05，采集 400 拍（26 个 65 Hz 整周期）
%   0.50-0.90 s  窗B：A2=0.10，采集 400 拍（紧挨，无额外建立）
%   0.90 s       停注入，出结果
%   5.00 s       下一 burst
% 两窗间隔 0.4 s 必须同时满足：
%   65 Hz x 0.4 s = 26 整周期   （注入相位对齐）
%   f_rot x 0.4 s 为整数圈     （轴系谐波相位对齐，300/450/600 rpm 满足）
% 估计式（直算法分子，不含 b0，结构上不会自乘/漂移）：
%   N_i = Sd*(Y_B - Y_A),  D_i = I_B - I_A
%   bq  = |sum N_i| / |sum D_i|   （带遗忘因子的递推复数平均）
% ==================== 顶层可调参数 ====================
dT     = 1e-3;
f_inj  = 65;
amp1   = 0.05;      % 窗A 注入幅值 [pu]
amp2   = 0.10;      % 窗B 注入幅值 [pu]
wave   = 0;         % 0=正弦 1=方波 2=三角
b0_init= 536.4;
b0lo   = 300;
b0hi   = 900;
kp     = 75.36;
upd_on = 1;
t_start= 8.0;
w_gate = 0;
w_ss   = 0.02;
tau_w  = 0.2;
w_hold = 0.1;
% ---- 时序（拍）----
n_set  = 100;      % 每波内部：0.1 s 建稳态       % 0.10 s 建稳态
n_win  = 400;      % 每波内部：0.4 s 采集窗       % 0.40 s 采集窗（26 个整周期）
% ---- 递推复数平均 ----
al     = 0.85;      % 遗忘因子（等效窗 ~6.7 个 burst）
warm_b = 3;         % 前 3 个 burst 只累加不更新
% ---- 守卫：K = |D|/((amp2-amp1)*AW) ----
k_lo   = 0.00;      % 0 = 关闭（首轮建议关闭）
k_hi   = 1.60;
% ---- 更新律 ----
warm   = 3;
nident = 24;
nfrz   = 4;
d1     = 0.10;
d2     = 0.20;
dmax   = 0.50;
abase  = 0.30;
mu     = 0.35;
% ---- 类型统一 ----
iqd  = double(iq);
ud   = double(u);
ge1d = double(ge1);
e1d  = double(e1);
vd   = double(v);
wd   = double(w);
wrd  = double(wref);
% y 严格等于 w（不做任何归一化/除法）
yd = wd/wrd;
persistent init ph acc nacc active tick nxtick tstart el
persistent dA qA b0v goal gv base bvalid nest blast nblast nburst frozen wlp wcnt
persistent AN AD AW navg
persistent cyc sdC
if isempty(init)
    init = 1; ph = 0;
    acc = zeros(1,4); nacc = 0; active = 0;
    tick = 0; nxtick = round(t_start/dT); tstart = 0;
    dA = 0; qA = 0;
    b0v = b0_init; goal = b0_init; gv = 0; wlp = wd; wcnt = 0;
    base = 0; bvalid = 0; nest = 0;
    blast = zeros(1,4); nblast = 0; nburst = 0; frozen = 0;
    AN = 0 + 0i; AD = 0 + 0i; AW = 0; navg = 0;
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
% ---- 转速低通 + 稳态计时 ----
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
    if abs(wrd) > 1e-6
        r_w = abs(wd)/abs(wrd);
    else
        r_w = 1;
    end
    ok_w  = (w_gate <= 0) || (abs(wrd) < 1e-6) || (r_w >= w_gate);
    ok_ss = (w_ss <= 0) || (wcnt >= round(w_hold/dT));
    if ok_w && ok_ss
        % 注入初相随机化（黄金分割序列）
        ph = mod(0.6180339887*double(nburst + 1), 1);
        active = 1; tstart = tick;
        nacc = 0; acc(:) = 0;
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
    if el < 500
        du = amp1*wv;
        if el >= n_set
        acc(1) = acc(1) + iqd*c;   acc(2) = acc(2) + iqd*s;
        acc(3) = acc(3) + yd*c;    acc(4) = acc(4) + yd*s;
        nacc = nacc + 1;
        if nacc >= n_win
            kk = 2/nacc;
            Qc = kk*(acc(1) - 1i*acc(2));
            Yc = kk*(acc(3) - 1i*acc(4));
            dA = Yc; qA = Qc;
            acc(:) = 0; nacc = 0;
        end
        end
    elseif el < 1000
        du = 0;
    elseif el < 1500
        du = amp2*wv;
        if el >= 1000 + n_set
        acc(1) = acc(1) + iqd*c;   acc(2) = acc(2) + iqd*s;
        acc(3) = acc(3) + yd*c;    acc(4) = acc(4) + yd*s;
        nacc = nacc + 1;
        if nacc >= n_win
            kk = 2/nacc;
            Qc = kk*(acc(1) - 1i*acc(2));
            Yc = kk*(acc(3) - 1i*acc(4));
            % 双幅值差分：背景与幅值无关，差分消掉
            Ni = sdC*(Yc - dA);
            Di = Qc - qA;
            % 递推复数平均
            AN = al*AN + Ni;
            AD = al*AD + Di;
            AW = al*AW + 1;
            navg = navg + 1;
            active = 0;
            nburst = nburst + 1;
            if navg >= warm_b
                dsum = abs(AD)/(AW*(amp2 - amp1));
                navg_ok = 0;
                bq = 0;
                if abs(Di) > 1e-6
                    if (k_lo <= 0) || ((dsum >= k_lo) && (dsum <= k_hi))
                        bq = abs(AN)/abs(AD);
                        bq = min(max(bq, b0lo), b0hi);
                        navg_ok = 1;
                    end
                end
                if navg_ok > 0
                    if ~bvalid
                        base = bq; bvalid = 1; goal = bq; gv = 1; nest = 1;
                    elseif nest < warm
                        base = bq; goal = bq; gv = 1; nest = nest + 1;
                    else
                        dd = abs(bq - base)/max(abs(base),1e-9);
                        if dd <= d1
                            wgt = 1;
                        elseif dd <= dmax
                            wgt = exp(-(dd - d1)/max(d2,1e-9));
                        else
                            wgt = exp(-(dmax - d1)/max(d2,1e-9));
                        end
                        goal = b0v + abase*wgt*(bq - b0v); gv = 1;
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
                        b0v = min(max(b0v, b0lo), b0hi);
                        nburst = 0;
                        nxtick = tick + round(60/dT);
                    end
                end
            end
            if frozen == 0
                nxtick = tstart + round(5/dT);
            end
            acc(:) = 0; nacc = 0;
        end
        end
    else
        active = 0;
        nxtick = tstart + round(5/dT);
        acc(:) = 0; nacc = 0;
    end
end
b0out = b0v;
duout = du;
end
