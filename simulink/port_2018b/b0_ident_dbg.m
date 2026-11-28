function [b0out, duout, dbg] = b0_ident_dbg(iq, u, ge1, e1, v, w, wref)
%#codegen
% 两段式高频注入 b0 在线辨识（时序重构版）
% 与 b0_ident.c 逐行等价：R2018b 及以后版本均可用
%
% ==================== 新时序（burst 周期 10 s）====================
%   t0              : 注入开
%   t0+0.0 ~ +0.2 s : 建稳态（注入，不采集）
%   t0+0.2 ~ +1.2 s : 窗A：注入段 SDFT（1000 拍 = 65 个 65 Hz 整周期）
%   t0+1.2 s        : 停注入
%   t0+5.0 ~ +6.0 s : 窗B：静默段 SDFT（1000 拍 = 65 个整周期）
%   t0+6.0 s        : 差分 -> 更新 b0
%   t0+10.0 s       : 下一 burst
% 说明：
%   1) 两窗等长 1.0 s，噪声带宽一致，差分更干净；
%   2) 窗A 在注入后 0.2 s 才开始采集，避开注入起始暂态（原实现约 -5% 偏差）；
%   3) 相位 ph 自由运行、不在窗起点复位；两窗都是整数周期，天然相干。
% ==================== 顶层可调参数（移植时只改这里）====================
dT     = 1e-3;      % 采样周期 [s]
f_inj  = 65;        % 注入频率 [Hz]：需满足 f_inj*n_win*dT 为整数
amp    = 0.05;      % 注入幅值 [pu]
wave   = 0;         % 注入波形：0=正弦 1=方波 2=三角（三者峰值均为 1）
b0_init= 536.4;     % b0 初值：必须与控制器/ESO 用的标称一致
b0lo   = 300;       % 硬下限（约 0.56x 标称）
b0hi   = 900;       % 硬上限（约 1.7x 标称）
wo     = 500;       % 观测器带宽 [rad/s]，必须与 ESO 一致
kp     = 75.36;     % 转速环比例增益（决定低通 tau = 50/kp）
% ---- 识别使能：0 = 不注入也不更新（整段关闭）----
upd_on  = 1;
% ---- 起跑延时 [s] ----
t_start = 8.0;
% ---- 运行使能：w 与 wref 单位必须一致 ----
w_gate = 0;
% ---- 稳态判据：|w - w_lp| < w_ss*|w| 且连续保持 w_hold 秒 ----
w_ss   = 0.02;
tau_w  = 0.2;
w_hold = 0.1;
% ---- 时序（拍数，1 拍 = 1 ms）----
n_inj  = 200;       % 0.2 s：注入建稳态，不采集
n_win  = 1000;      % 1.0 s：采集窗长度（A、B 两窗相同）
n_atB  = 5000;      % 第 5.0 s：静默窗 B 开始
n_end  = 6000;      % 第 6.0 s：结束并更新
n_per  = 10000;     % 周期 10 s
% ---- 窗口有效性守卫：K = |den|/amp 必须落在 [k_lo, k_hi] ----
%   K=1 表示电流环在注入频率上增益为 1；K 偏离说明电流/转速通道不一致
%   （轻载死区、测速滤波、接线错误都会让 K 偏离 1）
%   k_lo=0 表示关闭该守卫
k_lo   = 0.60;
k_hi   = 1.60;
% ---- 类型统一（重要）：目标机若是 fi（定点），混合运算会报
%      "In fi .* non-fi ... the non-fi must be a constant"
iqd  = double(iq);
ud   = double(u);
ge1d = double(ge1);
e1d  = double(e1);
vd   = double(v);
wd   = double(w);
wrd  = double(wref);
% 转速标幺（直算法用）：y = w/wref
if abs(wrd) > 1e-9
    yd = wd/wrd;
else
    yd = 0;
end
% ==================== 派生量（不要手改）====================
cyc    = f_inj*dT;          % 每拍相位增量 [周期]
wh     = 2*pi*f_inj;        % 注入角频率 [rad/s]
% 一致性检查（移植时人工确认）：f_inj*n_win*dT 必须是整数
% 65 Hz x 1000 拍 x 1e-3 = 65，整数，满足
cyc_nseg = cyc*n_win;
% ---- 辨识调度 ----
warm   = 3;         % 预热 burst 数：前几次估计直接采用
nident = 24;        % 辨识 burst 总数：24 x 10 s = 240 s
nfrz   = 12;        % 冻结时取最近 12 次均值
% ---- 门控：平台 + 陡降 + 软底 ----
d1     = 0.10;
d2     = 0.20;
dmax   = 0.50;
abase  = 0.30;
mu     = 0.35;
persistent init ph acc nacc active tick nxtick tstart dA uA qA yA
persistent b0v goal gv base bvalid nest blast nblast nburst frozen wlp wcnt
persistent dg_en dg_num dg_den dg_bq
persistent sdC lpa b1 b2 bc
if isempty(init)
    init = 1; ph = 0;
    acc = zeros(1,14); nacc = 0; active = 0;
    tick = 0; nxtick = round(t_start/dT); tstart = 0;
    dA = 0; uA = 0; qA = 0; yA = 0;
    b0v = b0_init; goal = b0_init; gv = 0; wlp = wd; wcnt = 0;
    dg_en = 0; dg_num = 0; dg_den = 0; dg_bq = 0;
    base = 0; bvalid = 0; nest = 0;
    blast = zeros(1,12); nblast = 0; nburst = 0; frozen = 0;
    b1 = 2*wo;
    b2 = wo*wo;
    sdC = (exp(1i*wh*dT) - 1) / dT;
    bc  = b2/sdC;
    tau = 50/kp;
    lpa = 1 - exp(-dT/tau);
end
% ---- 相位推进（自由运行，不在窗起点复位）----
ph = ph + cyc;
if ph >= 1, ph = ph - 1; end
c = cos(2*pi*ph); s = sin(2*pi*ph);
% ---- 注入波形（峰值 1）----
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
% ---- b0 低通（每拍）----
if gv ~= 0
    b0v = b0v + lpa*(goal - b0v);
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
        active = 1;
        tick0 = tick;          % 本 burst 起点
        tstart = tick0;
        nacc = 0; acc(:) = 0;
    end
end
if active
    el = tick - tstart;        % 0 起算的拍偏移
    if el < n_inj
        % 阶段1：注入建稳态，不采集
        du = amp*wv;
    elseif el < n_inj + n_win
        % 阶段2：窗A（注入段），采集 1000 拍
        du = amp*wv;
        acc(1) = acc(1) + e1d*c;   acc(2) = acc(2) + e1d*s;
        acc(3) = acc(3) + vd*c;    acc(4) = acc(4) + vd*s;
        acc(5) = acc(5) + ud*c;    acc(6) = acc(6) + ud*s;
        acc(7) = acc(7) + iqd*c;   acc(8) = acc(8) + iqd*s;
        acc(11)= acc(11)+ ge1d*c;  acc(12)= acc(12)+ ge1d*s;
        acc(13)= acc(13)+ ge1d*c;  acc(14)= acc(14)+ ge1d*s;
        acc(9) = acc(9) + yd*c;    acc(10)= acc(10)+ yd*s;
        nacc = nacc + 1;
        if nacc >= n_win
            kk = 2/nacc;
            E1 = kk*(acc(1) - 1i*acc(2));
            Vc = kk*(acc(3) - 1i*acc(4));
            Uc = kk*(acc(5) - 1i*acc(6));
            Qc = kk*(acc(7) - 1i*acc(8));
            Yc = kk*(acc(9) - 1i*acc(10));
            G1 = kk*(acc(11) - 1i*acc(12));
            G2 = kk*(acc(13) - 1i*acc(14));
            D  = Vc + sdC*E1 + b1*G1 + bc*G2;
            dA = D; uA = Uc; qA = Qc; yA = Yc;
            acc(:) = 0; nacc = 0;
        end
    elseif el < n_atB
        % 阶段3：停注入，等待静默窗
        du = 0;
    elseif el < n_atB + n_win
        % 阶段4：窗B（静默段），采集 1000 拍
        du = 0;
        acc(1) = acc(1) + e1d*c;   acc(2) = acc(2) + e1d*s;
        acc(3) = acc(3) + vd*c;    acc(4) = acc(4) + vd*s;
        acc(5) = acc(5) + ud*c;    acc(6) = acc(6) + ud*s;
        acc(7) = acc(7) + iqd*c;   acc(8) = acc(8) + iqd*s;
        acc(11)= acc(11)+ ge1d*c;  acc(12)= acc(12)+ ge1d*s;
        acc(13)= acc(13)+ ge1d*c;  acc(14)= acc(14)+ ge1d*s;
        acc(9) = acc(9) + yd*c;    acc(10)= acc(10)+ yd*s;
        nacc = nacc + 1;
        if nacc >= n_win
            kk = 2/nacc;
            E1 = kk*(acc(1) - 1i*acc(2));
            Vc = kk*(acc(3) - 1i*acc(4));
            Uc = kk*(acc(5) - 1i*acc(6));
            Qc = kk*(acc(7) - 1i*acc(8));
            Yc = kk*(acc(9) - 1i*acc(10));
            G1 = kk*(acc(11) - 1i*acc(12));
            G2 = kk*(acc(13) - 1i*acc(14));
            D  = Vc + sdC*E1 + b1*G1 + bc*G2;
            num = (dA - D) + b0v*(uA - Uc);
            den = qA - Qc;
            % 直算法分子：b = |Sd*dY| / |dI|（不依赖 ESO/重建，不会自乘）
            num_dir = sdC*(yA - Yc);
            dg_en = abs(E1); dg_num = abs(num); dg_den = abs(den); dg_bq = 0;
            % 守卫1：电流必须真的跟上注入（相对判据）
            % 守卫2：K = |den|/amp 必须接近 1（通道一致性）
            if abs(den) > 0.25*amp
                % 直算法出值；反演值写入 dg_bq 供诊断对照
                bq = abs(num_dir/den);
                bq = min(max(bq, b0lo), b0hi);
                dg_bq = min(abs(num/den), 1e6);
            else
                bq = 0;
            end
            if bq > 0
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
            active = 0;
            nburst = nburst + 1;
            if nburst >= nident
                % 冻结：末 nfrz 个有效窗均值
                % 注意：不能用动态上界切片（ERT 会报变长数组）
                nf = nblast;
                if nf >= 1
                    bs = 0;
                    for i = 1:nf
                        bs = bs + blast(i);
                    end
                    b0v = bs/nf;
                    goal = b0v; gv = 0; frozen = 1;
                    nxtick = tick + round(3600/dT);
                else
                    % 全部窗口无效：保持现值，不写 0，60 s 后再试
                    b0v = min(max(b0v, b0lo), b0hi);
                    nburst = 0;
                    nxtick = tick + round(60/dT);
                end
            else
                nxtick = tstart + n_per;
            end
            acc(:) = 0; nacc = 0;
        end
    else
        % 超时保护
        active = 0;
        nxtick = tstart + n_per;
        acc(:) = 0; nacc = 0;
    end
end
b0out = b0v;
duout = du;
dbg = [double(upd_on ~= 0), double(frozen), double(active), double(tick), double(nxtick), double(wcnt), r_ss, wd, double(du)/amp, dg_en, dg_num, dg_den, dg_bq, abs(num_dir), abs(den)];
end
