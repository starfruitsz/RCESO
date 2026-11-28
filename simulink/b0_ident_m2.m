function [b0out, duout] = b0_ident_m2(iq, u, ge1, e1, v, w, wref)
%#codegen
% 两段式高频注入 b0 在线辨识 —— 撞频鲁棒版
% 在 b0_ident_m.m（直算法版）基础上增加三项：
%   1) 每 burst 按转速自适应选频（半整数规则 + 距离判据 + 无解则跳窗）
%   2) 每 burst 随机化注入初相（黄金分割序列，确定性伪随机）
%   3) 跨 burst 复数累加后再取模（相干平均，压掉同频相干干扰）
%
% 时序（burst 周期 10 s，与 b0_ident_m 相同）：
%   0.0-0.2 s   注入建稳态（不采集）
%   0.2-1.2 s   窗A：注入段 SDFT（1000 拍）
%   1.2 s       停注入
%   5.0-6.0 s   窗B：静默段 SDFT（1000 拍）
%   6.0 s       本 burst 结束：累加复数分子/分母；满 m_avg 个 burst 后出一次 bq
%   10.0 s      下一 burst
% 估计式（反演式，复数累加后取模）：
%   N_i = (D_A - D_B) + b0*(U_A - U_B),  D_i = Q_A - Q_B
%   bq  = |sum N_i| / |sum D_i|
%   D = V + Sd*E1 + beta1*G1 + (beta2/Sd)*G2
% ==================== 顶层可调参数 ====================
dT     = 1e-3;
amp    = 0.05;
wave   = 0;
b0_init= 536.4;
b0lo   = 300;
b0hi   = 900;
wo     = 500;
kp     = 75.36;
upd_on = 1;
t_start= 8.0;
w_gate = 0;
w_ss   = 0.02;
tau_w  = 0.2;
w_hold = 0.1;
% ---- 时序（拍）----
n_inj  = 200;
n_win  = 1000;
n_atB  = 5000;
n_end  = 6000;
n_per  = 10000;
% ---- 选频 ----
% 候选：整数 Hz，落在 [f_min, f_max]，且离最近轴系谐波 >= d_min [Hz]
% 距离判据：d(f) = |f/frot - round(f/frot)| * frot
f_min  = 45;
f_max  = 80;
d_min  = 2.0;
f_pref = 65;      % 距离相同时优先靠近它
% ---- 跨 burst 复数平均 ----
% m_avg = 1 表示不平均（等价于逐 burst 取模，用于对照）
m_avg  = 8;
% ---- 反演式仍需要的守卫：K = |D|/(m*amp) ----
k_lo   = 0.60;
k_hi   = 1.60;
% ---- 更新律 ----
warm   = 3;
nident = 12;      % 以“输出次数”计：12 次 x m_avg burst
nfrz   = 6;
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
if abs(wrd) > 1e-9
    yd = wd/wrd;
else
    yd = 0;
end
persistent init ph acc nacc active tick nxtick tstart el
persistent dA uA qA b0v goal gv base bvalid nest blast nblast nburst frozen wlp wcnt
persistent dg_en dg_num dg_den dg_bq dg_k dg_f
persistent AN AD navg
persistent fcur cyc sdC b1 bc wv
if isempty(init)
    init = 1; ph = 0;
    acc = zeros(1,14); nacc = 0; active = 0;
    tick = 0; nxtick = round(t_start/dT); tstart = 0;
    dA = 0; uA = 0; qA = 0;
    b0v = b0_init; goal = b0_init; gv = 0; wlp = wd; wcnt = 0;
    base = 0; bvalid = 0; nest = 0;
    blast = zeros(1,6); nblast = 0; nburst = 0; frozen = 0;
    dg_en = 0; dg_num = 0; dg_den = 0; dg_bq = 0; dg_k = 0; dg_f = 0;
    AN = 0 + 0i; AD = 0 + 0i; navg = 0;
    b1 = 2*wo;
    fcur = f_pref;
    cyc = fcur*dT;
    sdC = (exp(1i*2*pi*fcur*dT) - 1)/dT;
    bc  = (wo*wo)/sdC;
    wv = 0;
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
        % ---- 选频：整数 Hz 中取“离最近轴系谐波最远”的那个 ----
        frot = abs(wd)/(2*pi);
        fsel = 0; dbest = -1;
        if frot > 0.5
            for fc = f_min:f_max
                rat = fc/frot;
                dist = abs(rat - round(rat))*frot;
                if dist >= d_min
                    score = dist - 0.01*abs(fc - f_pref);
                    if score > dbest
                        dbest = score; fsel = fc;
                    end
                end
            end
        else
            fsel = f_pref; dbest = 0;
        end
        if fsel > 0
            fcur = fsel;
            cyc  = fcur*dT;
            sdC  = (exp(1i*2*pi*fcur*dT) - 1)/dT;
            bc   = (wo*wo)/sdC;
            % ---- 注入初相随机化（黄金分割序列） ----
            ph = mod(0.6180339887*double(nburst + 1), 1);
            active = 1; tstart = tick;
            nacc = 0; acc(:) = 0;
            dg_f = fcur;
        else
            % 无合格频点：跳过本 burst，不更新
            nxtick = tick + n_per;
        end
    end
end
if active
    el = tick - tstart;
    % 相位推进 + 波形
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
    if el < n_inj
        du = amp*wv;
    elseif el < n_inj + n_win
        du = amp*wv;
        acc(1) = acc(1) + e1d*c;   acc(2) = acc(2) + e1d*s;
        acc(3) = acc(3) + vd*c;    acc(4) = acc(4) + vd*s;
        acc(5) = acc(5) + ud*c;    acc(6) = acc(6) + ud*s;
        acc(7) = acc(7) + iqd*c;   acc(8) = acc(8) + iqd*s;
        acc(11)= acc(11)+ ge1d*c;  acc(12)= acc(12)+ ge1d*s;
        acc(13)= acc(13)+ ge1d*c;  acc(14)= acc(14)+ ge1d*s;
        nacc = nacc + 1;
        if nacc >= n_win
            kk = 2/nacc;
            E1 = kk*(acc(1) - 1i*acc(2));
            Vc = kk*(acc(3) - 1i*acc(4));
            Uc = kk*(acc(5) - 1i*acc(6));
            Qc = kk*(acc(7) - 1i*acc(8));
            G1 = kk*(acc(11) - 1i*acc(12));
            G2 = kk*(acc(13) - 1i*acc(14));
            D  = Vc + sdC*E1 + b1*G1 + bc*G2;
            dA = D; uA = Uc; qA = Qc;
            acc(:) = 0; nacc = 0;
        end
    elseif el < n_atB
        du = 0;
    elseif el < n_atB + n_win
        du = 0;
        acc(1) = acc(1) + e1d*c;   acc(2) = acc(2) + e1d*s;
        acc(3) = acc(3) + vd*c;    acc(4) = acc(4) + vd*s;
        acc(5) = acc(5) + ud*c;    acc(6) = acc(6) + ud*s;
        acc(7) = acc(7) + iqd*c;   acc(8) = acc(8) + iqd*s;
        acc(11)= acc(11)+ ge1d*c;  acc(12)= acc(12)+ ge1d*s;
        acc(13)= acc(13)+ ge1d*c;  acc(14)= acc(14)+ ge1d*s;
        nacc = nacc + 1;
        if nacc >= n_win
            kk = 2/nacc;
            E1 = kk*(acc(1) - 1i*acc(2));
            Vc = kk*(acc(3) - 1i*acc(4));
            Uc = kk*(acc(5) - 1i*acc(6));
            Qc = kk*(acc(7) - 1i*acc(8));
            G1 = kk*(acc(11) - 1i*acc(12));
            G2 = kk*(acc(13) - 1i*acc(14));
            D  = Vc + sdC*E1 + b1*G1 + bc*G2;
            % ---- 本 burst 的复数分子/分母（在注入相位参考系里）----
            Ni = (dA - D) + b0v*(uA - Uc);
            Di = qA - Qc;
            AN = AN + Ni;
            AD = AD + Di;
            navg = navg + 1;
            dg_en = abs(E1); dg_num = abs(Ni); dg_den = abs(Di);
            active = 0;
            nburst = nburst + 1;
            if navg >= m_avg
                % ---- 相干平均后出一次估计 ----
                dsum = abs(AD)/m_avg;          % 平均后的 |dI|
                navg_ok = 0;
                bq = 0;
                if dsum > 0.25*amp
                    kk_iu = dsum/amp;
                    if (k_lo <= 0) || ((kk_iu >= k_lo) && (kk_iu <= k_hi))
                        bq = abs(AN)/abs(AD);
                        bq = min(max(bq, b0lo), b0hi);
                        dg_bq = bq; dg_k = kk_iu;
                        navg_ok = 1;
                    else
                        dg_bq = 0; dg_k = kk_iu;
                    end
                else
                    dg_bq = 0; dg_k = 0;
                end
                AN = 0 + 0i; AD = 0 + 0i; navg = 0;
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
                if nburst >= nident*m_avg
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
                nxtick = tstart + n_per;
            end
            acc(:) = 0; nacc = 0;
        end
    else
        active = 0;
        nxtick = tstart + n_per;
        acc(:) = 0; nacc = 0;
    end
end
b0out = b0v;
duout = du;
end
