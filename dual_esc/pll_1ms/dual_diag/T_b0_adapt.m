function [T_hat, b0_err_deg, J_delta, J_equ, b0hat, T_err_deg] = T_b0_adapt(y, b0, T)
%#codegen
% 1 ms RCESO 双参数自适应。MODE=2 第2口为 b0 角度，第6口为 b0 状态码。MODE=1 仍用第2口显示 T 状态码。
% 输入1 y 为测量转速。零速或非有限时直通 T，保留 b0 寻优中心并暂停注入。
% 输入2 b0 接固定正标称增益，不得接旧 v 或回接 b0hat。
% 输入3 T 为独立标称机械周期(s)。
% 输出5 b0hat = b0*(1+delta_b)，包含探索。启动等待及关闭时直通。
% MODE=3 双参数，1 仅周期，2 仅增益，0 直通。
% 默认持续双频注入，PLL 仅补偿相位，解调及寻优每 1 ms 更新。
% 切窗或换速只冻结寻优中心，保留注入和锁相历史。切窗补齐前沿用上次有效代价。
%   输出（全 double，直接匹配 Simulink / ESO2 链路及 Scope 调试）：
%     T_hat     : 自适应修正后的重复周期 T*(1 + delta) (s)
%     Phase: [-180,180] deg, 360 invalid. Valid display: 1 ms or staggered 10 ms.
%     J_delta   : 1x/2x 主要谐波指标 (A1^2 + A2^2)/A0^2（100 ms 平滑，用于监测主谐波抑制）
%     J_equ     : smoothed weighted cost for display only (about 1 s).
%
% 算法结构（固定采样周期 dT = 1e-3 s，每 1 ms 实时更新）：
%   1) SDFT + 帕塞瓦尔能量正交分解（单共享环形缓冲 sd_buf(256 single) = 1024 B）：
%      E_k = 2*|S_k|^2/N^2, k=1..5. J_delta retains the 1x/2x metric.
%      Ewb = max(Etot - sum(E_k),0), Etot excludes DC.
%      J_raw = (E1 + E2 + sum(lambda_k*E_k, k=3..5) + LAM_WB*Ewb)/E_REF.
%      每周期后台精确重同步清零 32 位 single 漂移。

MODE       = int32(2); % 1：T 诊断，2：b0 诊断，3：双通道角度
EVAL_N     = int32(0);  % 0 按 T 跟踪；恒速实验可选 300 rpm 设 200，600 rpm 设 100
% ==================== 用户可调参数 (全 single / int32) ====================
dT         = single(1e-3);          % 控制采样周期 1 ms (fs = 1000 Hz)
EN_ADAPT   = int32(1);              % 自适应总开关：1 = 按 MODE 使能，0 = 关闭自适应（T_hat = T，内部代价和监测量照常计算）
ED_T0      = single(5.0);           % 启动等待时间 (s)，避开上电瞬态

% ========== 双通道锁相寻优 (MODE=1/2/3) 每行左列 T，右列 b0 ==========
% 相对 T 和固定标称 b0 的比例，0.01 表示 1%。GAMMA 为每秒归一化中心变化率。
%                              T         b0
cfg.A1       = single([      0.020,     0.030 ]); % 基频搜索抖动幅度
cfg.A2       = single([      0.010,     0.015 ]); % 倍频搜索抖动幅度，锁定后停用
params.GAMMA    = single([     0.0005,    0.0500 ]); % T、b0 每秒最大变化率
cfg.B_PEN_EN = true;           % 仅 b0 中心远离初值时减小步长
cfg.B_PEN_K  = single(1.0);    % 衰减分母 1 + K * delta_b^2
params.B_GMIN   = single(0.0005); % 最小速率 /s，受 GAMMA(2) 上限约束
cfg.GRAD_PROP = true;          % true: 带死区比例饱和梯度，抑制极限环；false: 纯符号定速
params.G_DEAD = single([0.015, 0.008]); % 归一化同相梯度死区 |u|<=G_DEAD 时保持中心
params.G_SAT  = single([0.100, 0.080]); % 归一化同相梯度饱和点 |u|>=G_SAT 时取满速率
cfg.DT       = dT;
cfg.DMIN     = single([     -0.100,    -0.500 ]); % delta 中心下限
cfg.DMAX     = single([      0.100,     5.000 ]); % delta 中心上限
cfg.OUT_MIN  = single([     -0.1225,   -0.525 ]); % 含抖动的总输出下限
cfg.OUT_MAX  = single([      0.1225,    5.025 ]); % 含抖动的总输出上限
% 调整中心或幅度后，建议总限幅给 A1+A2 留足空间，避免削顶引入谐波。
% 总下限须大于 -1。捕获时 A1、A2 都须为正，关闭某路用 MODE。
cfg.N        = int32(10000);      % 固定 100 块，每块 100 拍，不单独修改 N。
cfg.ASSIST = false; % true: 倍频辅助、单频跟踪并周期复核；false: 基频和倍频始终同时注入
params.RECHECK_S = single(30); % 各通道单频跟踪秒数，到期恢复倍频至少一个完整解调窗
cfg.SEEK = true; % false 时冻结中心，仍执行注入和锁相
params.CYCLES   = single([5, 3]);    % 每窗基频周期数，默认 0.5 / 0.3 Hz
SDFT_LUT = true; % Precompute rotation for N=20..256.
REF_LUT = true; % Direct integer phase lookup when recursion is disabled.
cfg.REF_RECURSIVE = false; % true overrides REF_LUT; both false: direct sin/cos
cfg.ATAN2_APPROX = true; % true: polynomial phase output; false: direct atan2
cfg.SQRT_OPT = true; % true: squared gate and Newton normalization; false: direct sqrt
% 门限顺序为 [T b0]。b0 判向不足时仅跟踪模 180 度相位，双频保持，中心暂停。
cfg.MERGE_NORM = true; % Combine AC scaling with the shared DC reciprocal
cfg.B_PEN_10MS = true; % Hold only the outward b0 rate for ten 1 ms ticks
cfg.SHARED_INV = true; % One DC reciprocal for both channels. false: direct division
cfg.DISPLAY_10MS = true; % MODE=3 only: stagger display, not PLL or seeking
cfg.T_ADAPT_10MS = true; % T center only: false 1 ms, true 10 ms
cfg.B0_ADAPT_10MS = true; % b0 center only: false 1 ms, true 10 ms
cfg.PLL_10MS = true; % true: staggered PLL every 10 ms
params.GATE_MS = int32(100); % Input protection only. Direction gates use fixed 10 ms slots.
cfg.gateDue = false;
cfg.PLL_ENABLE = true; % true: phase tracking, false: fixed zero-phase reference
CACHE_HARMONICS = true; % Reuse the active window's 5 phasors, 5120 C28x words
cfg.SHIFT_DISPLAY = true; % Fast PLL: display slots 4/9 instead of 0/5
params.MU       = single(0.001);    % 每拍锁相步长 rad，1 ms 时对应 1 rad/s
cfg.DEMOD_10MS = true; % Slow PLL: read one 10 ms snapshot. False selects 10 votes.
cfg.snapshot = false;
params.MIN1     = single([0.005 0.0025]);    % 归一化基频响应门限
params.MIN2     = single([0.003 0.0015]);    % 归一化倍频响应门限
params.RMIN  = single([0.5 0.25]);      % 归一化 R 置信门限
cfg.TAN_EXIT = single(1.7320508);  % tan(60度)，关闭倍频注入
cfg.TAN_LOST = single(3.7320508);  % tan(75度)，重新捕获
% 信号有效时，残余角绝对值在 [60,75) 度内保持原注入模式。

% 代价函数与调试观测参数（用户自行设定）
LAM_345    = single([0.30 0.30 0.30]); % [lambda3 lambda4 lambda5], each in [0,1)
LAM_WB     = single(0.1);              % Residual AC energy outside orders 1..5
E_REF      = single(0.01);           % 综合代价 J 归一化基准 E_ref（不影响符号梯度收敛）
A0_REF     = single(0.5);          % J_delta 显示参考幅值（仅用于 J_delta 端口输出标定）

% ==================== 固定算法常量 ====================
TWO_PI     = single(6.283185307);
N_MAX      = int32(256);            % 最大基波周期点数 (支持最低 234 rpm)
N_MIN      = int32(20);             % 最小基波周期点数 (支持最高 3000 rpm)

% SDFT 与可视化观测平滑参数（仅用于 J_delta 与 J_equ 显示，不进入 J 解调链路）
SD_G       = single(5.0);           % J_delta 显示口径系数（与历史 SVF Q=5 对齐，不进入帕塞瓦尔分解）
SD_R       = single(0.99999);       % 轻微阻尼防 32 位浮点谐振发散
CA2_LP     = single(0.01);          % J_delta 显示 100 ms EMA 平滑系数
CM2_LP     = single(10.0e-4);       % J_equ display EMA, approximately 1 s
% 持久状态
persistent inited tick
% SDFT 共享缓冲与状态 + 帕塞瓦尔 O(1) 滑窗方差累加器
persistent sd_buf sd_n sd_fill
persistent sd_re sd_im bg_re bg_im bg_k
persistent w1_c w1_s p1_c p1_s inv_n bin_scale
persistent basisC basisS
persistent sum1 sum2 bg_s1 bg_s2
% 可视化显示平滑状态（仅用于 J_delta 和 J_equ 输出，不进入 J 解调）
persistent e12_disp j_equ_lp disp_init
% 换速检测与冻结
persistent T_lp freeze_cnt pll_started j_hold
persistent gateClock y_on periodOK valid_cost gateT

cfg.GATE_MS = max(int32(1),int32(params.GATE_MS)); % One tick = 1 ms
cfg.GAMMA = params.GAMMA;
cfg.REF_LUT = REF_LUT && all(params.CYCLES>=0 & ...
    params.CYCLES<=6 & params.CYCLES==fix(params.CYCLES));
cfg.CYCLES = params.CYCLES;
cfg.LUT_STEPS = uint16(params.CYCLES); % Only used for integer cycles 0..6
cfg.RMIN = params.RMIN;
cfg.G_DEAD = params.G_DEAD;
% Cache only in interpreted MATLAB. Generated code uses compile-time values.
persistent cachedParams
if coder.target('MATLAB')
    if isempty(cachedParams)
        cachedParams = fixed_params(params.MU,params.MIN1,params.MIN2,dT, ...
            params.RECHECK_S,params.GAMMA(2),params.B_GMIN,ED_T0,E_REF,params.CYCLES,params.RMIN,params.G_DEAD,params.G_SAT);
    end
    cfg.K = cachedParams;
else
    cfg.K = coder.const(@fixed_params,params.MU,params.MIN1,params.MIN2,dT, ...
            params.RECHECK_S,params.GAMMA(2),params.B_GMIN,ED_T0,E_REF,params.CYCLES,params.RMIN,params.G_DEAD,params.G_SAT);
end

cfg.snapshot = cfg.DEMOD_10MS && cfg.PLL_10MS && cfg.PLL_ENABLE && ~cfg.ASSIST;
if cfg.snapshot
    % Compile-time coefficients for the same 1 rad/s rotation limit.
    cfg.K.sinMu=cfg.K.sinMu10; cfg.K.cosMu=cfg.K.cosMu10;
end

if isempty(inited)
    inited     = int32(1);
    gateClock=int32(0); y_on=false; periodOK=false; valid_cost=false;
    gateT=single(.2);
    if isfinite(T),gateT=min(single(.25),max(single(.02),single(T)));end
    pll_started = false; j_hold = single(0);
    tick       = int32(0);

    sd_buf     = zeros(1, 256, 'single');
    if CACHE_HARMONICS
        % Each column is written during refill before its first read.
        basisC=coder.nullcopy(zeros(5,256,'single'));
        basisS=coder.nullcopy(zeros(5,256,'single'));
    end
    n0         = int32(round(single(T) / dT));
    if EVAL_N > 0, n0 = EVAL_N; end
    if n0 < N_MIN, n0 = N_MIN; end
    if n0 > N_MAX, n0 = N_MAX; end
    sd_n       = n0;
    sd_fill    = int32(0);

    sd_re = zeros(1,5,'single'); sd_im = sd_re;
    bg_re = sd_re; bg_im = sd_im;
    inv_n = single(1) / single(sd_n);
    bin_scale = single(2) * inv_n * inv_n;
    [w1_c,w1_s] = sdft_step(sd_n,TWO_PI,SDFT_LUT);
    p1_c = single(1); p1_s = single(0);
    bg_k = int32(0);

    sum1  = single(0); sum2  = single(0);
    bg_s1 = single(0); bg_s2 = single(0);

    e12_disp  = single(0);
    j_equ_lp  = single(0);
    disp_init = int32(0);

    T_lp       = single(T);
    if cfg.GATE_MS>1 || ~isfinite(T_lp),T_lp=gateT;end
    freeze_cnt = int32(0);

end

% ==================== 0. 输入类型统一与换速保护 ====================
y_s = single(y);
% Sample decisions at calls 1,101,... . Numeric sanitation is not a reset.
gateNow=cfg.GATE_MS==1 || gateClock==0;
if cfg.GATE_MS>1
    gateClock=gateClock+int32(1);
    if gateClock>=cfg.GATE_MS,gateClock=int32(0);end
end
if gateNow
    y_on=isfinite(y_s) && y_s~=0;
    periodOK=isfinite(T) && T>=.02 && T<=.25;
end
if ~isfinite(T),T=double(gateT);end
if ~isfinite(y_s), y_s = single(0); end
T_s  = single(T);
if T_s < single(0.020), T_s = single(0.020); end
if T_s > single(0.250), T_s = single(0.250); end

tick  = tick + int32(1);

% 换速保护
T_lp = T_lp + single(0.04877) * (T_s - T_lp);
if gateNow
    % Compare against the previous sampled period too: the LP may have
    % settled before the next gate. Keep the one-second hold in ms.
    if abs(T_s-T_lp)>single(.05)*T_lp || ...
            (cfg.GATE_MS>1 && abs(T_s-gateT)>single(.05)*gateT)
        freeze_cnt=int32(1000);
    elseif freeze_cnt>0
        freeze_cnt=max(int32(0),freeze_cnt-cfg.GATE_MS);
    end
    gateT=T_s;
end

% ==================== 1. 实时 SDFT + 帕塞瓦尔全频段正交分解 ====================
% bg_k is also the ring index: both reset on each period boundary.
% Do not read old slots until one full new period has overwritten them.
bg_k = bg_k + int32(1);
periodEnd = bg_k >= sd_n;
ck = p1_c; sk = p1_s;
refilling=sd_fill<sd_n;
if refilling || periodEnd
    % Only the background DFT survives a rebuild or a period boundary.
    sd_buf(bg_k) = y_s;
    if sd_fill < sd_n, sd_fill = sd_fill + int32(1); end
    for h = coder.unroll(1:5)
        if CACHE_HARMONICS
            if refilling
                basisC(h,bg_k)=ck; basisS(h,bg_k)=sk;
            else
                ck=basisC(h,bg_k); sk=basisS(h,bg_k);
            end
        end
        bg_re(h) = bg_re(h) + y_s * ck;
        bg_im(h) = bg_im(h) + y_s * sk;
        if h < 5 && (~CACHE_HARMONICS || refilling)
            next_c = ck * p1_c - sk * p1_s;
            sk = sk * p1_c + ck * p1_s;
            ck = next_c;
        end
    end
else
    x_old = sd_buf(bg_k);
    sd_buf(bg_k) = y_s;
    sum1 = sum1 + y_s - x_old;
    sum2 = sum2 + y_s * y_s - x_old * x_old;
    if sum2 < single(0.0), sum2 = single(0.0); end
    dy = y_s - x_old;
    for h = coder.unroll(1:5)
        if CACHE_HARMONICS
            ck=basisC(h,bg_k); sk=basisS(h,bg_k);
        end
        sd_re(h) = SD_R * (sd_re(h) + dy * ck);
        sd_im(h) = SD_R * (sd_im(h) + dy * sk);
        bg_re(h) = bg_re(h) + y_s * ck;
        bg_im(h) = bg_im(h) + y_s * sk;
        if h < 5 && ~CACHE_HARMONICS
            % z^(h+1) = z^h * z, z = exp(-j*theta). No higher-order trig.
            next_c = ck * p1_c - sk * p1_s;
            sk = sk * p1_c + ck * p1_s;
            ck = next_c;
        end
    end
end
bg_s1 = bg_s1 + y_s;
bg_s2 = bg_s2 + y_s * y_s;
if periodEnd
    % 精确刷新主谐振器与帕塞瓦尔累加器
    sd_re = bg_re; sd_im = bg_im;
    sum1  = bg_s1;  sum2  = bg_s2;
    bg_re(:) = single(0); bg_im(:) = single(0);
    bg_s1  = single(0); bg_s2  = single(0);
    p1_c = single(1); p1_s = single(0);
    % Reset the fundamental phasor at each mechanical period.
    bg_k = int32(0);

    % 相对滞环 (>= max(4 拍, 4% 窗长)) 避免稳态转速脉动频繁切窗清零
    n_tgt = int32(round(T_lp / dT));
    if EVAL_N > 0, n_tgt = EVAL_N; end
    if n_tgt < N_MIN, n_tgt = N_MIN; end
    if n_tgt > N_MAX, n_tgt = N_MAX; end
    dn_sd = n_tgt - sd_n;
    if dn_sd < int32(0), dn_sd = -dn_sd; end
    n_hys = int32(round(single(0.04) * single(sd_n)));
    if n_hys < int32(4), n_hys = int32(4); end
    if dn_sd >= n_hys
        sd_n      = n_tgt;
        sd_fill   = int32(0);
        sd_re(:) = single(0); sd_im(:) = single(0);
        sum1 = single(0); sum2 = single(0);
        inv_n = single(1) / single(sd_n);
        bin_scale = single(2) * inv_n * inv_n;
        [w1_c,w1_s] = sdft_step(sd_n,TWO_PI,SDFT_LUT);
    end
elseif refilling || ~CACHE_HARMONICS
    next_c = p1_c * w1_c + p1_s * w1_s;
    p1_s = p1_s * w1_c - p1_c * w1_s;
    p1_c = next_c;
end

% Total AC energy on the same mechanical window.
% During refill neither J nor the display EMA accepts a partial window.
J_raw = single(0);
if sd_fill >= sd_n
    y_avg   = sum1 * inv_n;
    etot_raw = sum2 * inv_n - y_avg * y_avg;
    if etot_raw < single(0.0), etot_raw = single(0.0); end

    % Parseval: remove all five UNWEIGHTED energies before applying LAM_WB.
    ek = bin_scale * (sd_re .* sd_re + sd_im .* sd_im);
    e12_raw = ek(1) + ek(2);
    e15_raw = e12_raw + ek(3) + ek(4) + ek(5);
    enon_raw = max(single(0), etot_raw - e15_raw);
    e_high = LAM_345(1)*ek(3) + LAM_345(2)*ek(4) + LAM_345(3)*ek(5);
    J_raw = (e12_raw + e_high + LAM_WB * enon_raw) / cfg.K.eRef;

    % 可视化观测平滑分支（仅生成 J_delta 与 J_equ 输出，不进入控制解调）
    if disp_init == int32(0)
        e12_disp  = e12_raw;
        j_equ_lp  = J_raw;
        disp_init = int32(1);
    else
        e12_disp = e12_disp + CA2_LP * (e12_raw - e12_disp); % 100 ms 平滑（供 J_delta 主指标显示）
        j_equ_lp = j_equ_lp + CM2_LP * (J_raw - j_equ_lp);
    end
end

g2_a0 = (SD_G * SD_G) / (A0_REF * A0_REF);
J_d   = e12_disp * g2_a0;


% ==================== 2. 选择唯一的寻优路径 ====================
b0hat = double(b0);
b0_err_deg = 360.0; T_err_deg = 360.0;
T_hat = double(T);

if EN_ADAPT ~= 0
    runmode = int32(0);
    % 启动一次后，换速和转速窗重建不再打断 PLL 的时钟。
    if gateNow
        valid_cost=sd_fill>=sd_n && isfinite(J_raw) && J_raw>=single(0);
    end
    if ~y_on || ~periodOK
        pll_started = false;
        j_hold = single(0);
        if ~y_on, runmode = int32(-1); end
    elseif tick > cfg.K.startTicks
        if valid_cost
            if cfg.GATE_MS==1 || isfinite(J_raw),j_hold=J_raw;end
            pll_started = true;
        end
        if pll_started, runmode = MODE; end
    end
    cfg.SEEK = cfg.SEEK && valid_cost && freeze_cnt == 0;
    % Separate fixed-size calls: no width derived from a runtime struct.
    if MODE==1 || MODE==2
        [T_hat,b0hat,b0_err_deg,T_err_deg] = dual_pll(j_hold,T,b0,runmode,cfg,zeros(4,1,'single'));
    else
        [T_hat,b0hat,b0_err_deg,T_err_deg] = dual_pll(j_hold,T,b0,runmode,cfg,zeros(8,1,'single'));
    end
    if MODE==1 || MODE==2
        startup=0.0;
        if ~y_on
            startup=361;
        elseif ~periodOK
            startup=362;
        elseif tick <= cfg.K.startTicks
            startup=363;
        elseif ~pll_started
            startup=364;
        end
        if startup~=0
            if MODE==1,b0_err_deg=startup;else,T_err_deg=startup;end
        end
    end
    if ~y_on
        T_hat = double(T);
    end
end
J_delta   = double(J_d);
J_equ     = double(j_equ_lp);
end

function [Tcmd,bCmd,bErr,tErr] = dual_pll(J,Tnom,b0,mode,cfg,ref)
coder.inline('always');
% Direct block SDFT, selectable phase tracking interval.
persistent z n last timer refC refS lastDeg phaseTick savedFit savedInv
if isempty(n)
    savedFit=zeros(1+numel(ref),1,'single'); savedInv=single(0);
    lastDeg=single([360 360]); phaseTick=int32(0);
    timer=zeros(2,1,'int32');
    % 9: PLL signed votes, 10: elapsed samples, 11: held gradient scale or center votes,
    % 12: sampled gate code. Each row has independent voting windows.
    z=zeros(2,12,'single');
    n=int32(0); last=int32(0);
    refC=ones(1,2,'single'); refS=zeros(1,2,'single');
end
j=single(J); t=single(Tnom); m=int32(0);
if mode==1 || mode==2 || mode==3, m=int32(mode); end
if mode==-1, z(1,1)=single(0); end % Reset only the T center on invalid speed.
if cfg.GATE_MS==1 && (~isfinite(j) || j<0 || ~isfinite(t) || t<single(.02) || t>single(.25))
    m=int32(0);
end
reset=(last~=m || m==0);
if reset
    lastDeg(:)=single(360); phaseTick=int32(0);
    timer(:)=int32(0);
    z(:,2:end)=single(0); z(:,3)=single(1); n=int32(0);
    refC(:)=single(1); refS(:)=single(0);
    if m==1 || m==3, z(1,2)=single(1); end
    if m==2 || m==3, z(2,2)=single(1); end
    last=m;
end
cmd=z(:,1); phaseDeg=single([360 360]);
if m>0
    phi=single(0);
    if ~cfg.REF_RECURSIVE && ~cfg.REF_LUT
        phi=single(n)*single(2*pi/10000);
    end
    for i=1:2
        if z(i,2)==0, continue; end
        if numel(ref)==4, off=0; else, off=(i-1)*4; end
        if cfg.REF_RECURSIVE
            s=refS(i); c=refC(i);
        elseif cfg.REF_LUT
            [s,c]=ref_lookup(n,cfg.LUT_STEPS(i));
        else
            p=cfg.CYCLES(i)*phi; s=sin(p); c=cos(p);
        end
        ref(off+1:off+4)=[s;c;single(2)*s*c;c*c-s*s];
        v=z(i,1)+cfg.A1(i)*s;
        % Positive timer counts 1X-only ticks. Negative timer fills a fresh 2X window.
        if cfg.ASSIST && timer(i)>=cfg.K.recheckTicks
            timer(i)=-cfg.N;
        end
        if ~cfg.ASSIST || z(i,2)~=2 || timer(i)<0
            v=v+cfg.A2(i)*ref(off+3);
        end
        cmd(i)=min(cfg.OUT_MAX(i),max(cfg.OUT_MIN(i),v));
    end
    % 2X history must always accumulate. Only interpolate it when read.
    need2x=phaseTick==0 || phaseTick==5 || cfg.PLL_10MS || cfg.T_ADAPT_10MS || cfg.B0_ADAPT_10MS;
    readNow=~cfg.snapshot || phaseTick==0;
    [fit,ready,edge]=block_sdft(j,ref,reset,need2x,readNow);
    if m==1,phaseDeg(2)=single(365);elseif m==2,phaseDeg(1)=single(365);end
    if ready
        if readNow
            invDC=single(0);
            % fit(1) stays in DC units for validation and the original floor.
            if cfg.SHARED_INV && cfg.MERGE_NORM
                invDC=single(.0002)/max(fit(1),single(1e-10));
            else
                fit(2:end)=fit(2:end)*single(.0002);
                if cfg.SHARED_INV
                    invDC=single(1)/max(fit(1),single(1e-10));
                end
            end
            if cfg.snapshot
                savedFit=fit; savedInv=invDC;
            end
        else
            % The b0 gate uses the same window as T, five ticks later.
            fit=savedFit; invDC=savedInv;
        end
        % PLL rotation and gate evaluation have separate schedules.
        slow=cfg.PLL_10MS && cfg.PLL_ENABLE && ~cfg.ASSIST;
        slowDisplay=slow || (m==3 && cfg.DISPLAY_10MS);
        % Fixed channel indices let Coder specialize T and b0 state updates.
        for i=coder.unroll(1:2)
            if z(i,2)==0, continue; end
            cfg.gateDue=phaseTick==int32(5*(i-1)); % T at 0, b0 at 5, even with fast PLL.
            if numel(ref)==4, k=2; else, k=2+(i-1)*4; end
            tracking=z(i,2)==2;
            checking=cfg.ASSIST && timer(i)<0;
            seek=cfg.SEEK && ~checking;
            held=single(360);
            displaySlot=int32(5*(i-1));
            if cfg.SHIFT_DISPLAY && ~slow
                displaySlot=displaySlot+int32(4);
            end
            if slowDisplay && phaseTick~=displaySlot
                held=lastDeg(i);
            end
            % Rechecks always use full-rate phase tracking.
            [z,phaseDeg(i),statusCode]=pll_tick(z,fit(k:k+3),fit(1),edge,cfg,i,seek,invDC,held,slow,phaseTick);
            lastDeg(i)=phaseDeg(i);
            if checking
                statusCode=single(379);
                timer(i)=timer(i)+int32(1);
                if timer(i)==0
                    % Reacquire from fresh 1X/2X data; discard old quadrant only.
                    z(i,2)=single(3); z(i,5:7)=single(0); z(i,12)=single(0);
                end
            elseif cfg.ASSIST && tracking && z(i,2)==2
                timer(i)=timer(i)+int32(1);
            elseif cfg.ASSIST
                timer(i)=int32(0);
            end
            if m==1
                phaseDeg(2)=statusCode;
            elseif m==2
                phaseDeg(1)=statusCode;
            end
        end
        phaseTick=phaseTick+int32(1);
        if phaseTick==10, phaseTick=int32(0); end
    end
    n=n+int32(1);
    if cfg.REF_RECURSIVE
        [refC,refS]=advance_ref(refC,refS,cfg.K,edge,n==cfg.N);
    end
    if n==cfg.N,n=int32(0);end
end
bErr=double(phaseDeg(2)); tErr=double(phaseDeg(1));
Tcmd=double(t*(single(1)+cmd(1)));
bCmd=double(b0)*double(single(1)+cmd(2));
end

function [fit,ready,edge]=block_sdft(j,ref,reset,need2x,readNow)
% Direct J and J*reference sums. 100 complete blocks, 100 ticks each.
% Intra-block interpolation expires a fraction of the oldest block.
persistent hist col tick filled cur total rebuilt
if isempty(col)
    hist=zeros(1+numel(ref),100,'single'); col=int32(1); tick=int32(0); filled=int32(0);
    cur=zeros(1+numel(ref),1,'single'); total=cur; rebuilt=cur;
end
if reset
    col=int32(1); tick=int32(0); filled=int32(0);
    cur(:)=single(0); total(:)=single(0); rebuilt(:)=single(0);
end
% Accumulate in place, without constructing a DC+AC temporary vector.
cur(1)=cur(1)+j;
for k=coder.unroll(1:numel(ref))
    cur(k+1)=cur(k+1)+j*ref(k);
end
tick=tick+int32(1);
edge=tick==100;
if edge
    for k=coder.unroll(1:numel(cur))
        hist(k,col)=cur(k);
        total(k)=rebuilt(k)+cur(k);
        cur(k)=single(0); rebuilt(k)=single(0);
    end
    col=col+int32(1); if col>100,col=int32(1);end
    if filled<100,filled=filled+int32(1);end
    tick=int32(0);
    sums=total;
else
    if filled>=99
        slot=col+tick; if slot>100,slot=slot-int32(100);end
        for k=coder.unroll(1:numel(cur))
            rebuilt(k)=rebuilt(k)+hist(k,slot);
        end
    end
    if ~readNow
        % History and drift-free rebuild above still run every millisecond.
        ready=filled==100;
        fit=zeros(size(cur),'single');
        return
    end
    if filled==100
        % k new samples replace k/100 of the original oldest block.
        fraction=single(tick)*single(.01);
        % Write each slot exactly once; 2X slots are zero when unused.
        sums=coder.nullcopy(zeros(size(cur),'single'));
        sums(1)=total(1)+cur(1)-fraction*hist(1,col);
        for k=coder.unroll(2:4:numel(ref))
            sums(k)=total(k)+cur(k)-fraction*hist(k,col);
            sums(k+1)=total(k+1)+cur(k+1)-fraction*hist(k+1,col);
            if need2x
                sums(k+2)=total(k+2)+cur(k+2)-fraction*hist(k+2,col);
                sums(k+3)=total(k+3)+cur(k+3)-fraction*hist(k+3,col);
            else
                sums(k+2)=single(0); sums(k+3)=single(0);
            end
        end
    else
        sums=cur;
    end
end
ready=filled==100;
fit=sums; % AC terms are scaled by the caller only when ready.
fit(1)=sums(1)*single(.0001);
end

function [r,deg,statusCode]=pll_tick(r,v,dc,edge,cfg,i,seek,invDC,held,slow,phaseTick)
coder.inline('always');
% r: center, mode, C, S, reference sign, consecutive direction, good ticks, rounding residual
% Update the full state in place. Standalone gate tests supply a single row.
row=i;
if size(r,1)==1, row=1; end
deg=single(360);
sampled=nargin>=11;
evaluate=true;
if sampled,evaluate=cfg.gateDue;end
if nargin<10, slow=false; end
if nargin==6
    % Standalone gate tests use the original six-argument entry point.
    seek=cfg.SEEK; invDC=single(0); held=single(360);
end
slowCenter=false;
if nargin>=11
    slowCenter=(i==1 && cfg.T_ADAPT_10MS) || (i==2 && cfg.B0_ADAPT_10MS);
end
snapshot=false;
if sampled,snapshot=cfg.snapshot;end
if snapshot && ~evaluate
    % Between PLL slots only maintain the 1 ms center clock and status.
    deg=held;
    gateCode=r(row,12);
    statusCode=gateCode;
    if gateCode==0,statusCode=single(365);end
    if gateCode==0,return;end
    if edge && (gateCode==370 || (i==2 && gateCode>=368))
        r(row,3:4)=normalize_pll(r(row,3:4),cfg.SQRT_OPT);
    end
    if gateCode~=370,return;end
    capturing=r(row,2)~=4;
    if capturing,statusCode=single(377);end
    confirmed=~capturing;
    gradVal=r(row,11); % Same pre-rotation gradient until the next read.
    gradSign=direction_sign(gradVal);
    gradScale=abs(gradVal);
else
    if invDC>0
        v=v*invDC;
    else
        v=v/max(dc,single(1e-10));
    end
    X=v(1); Y=v(2); U=v(3); V=v(4);
    C=r(row,3); S=r(row,4);
    showAngle=held==single(360);
    dual=r(row,2)~=2;
    confirmed=true;
    if evaluate
        gateCode=single(366);
        if isfinite(dc) && dc>single(1e-10) && all(isfinite(v))
            gateCode=single(367);
            xx=X*X; yy=Y*Y; a=xx+yy;
            if a>cfg.K.min1Sq(i)
                gateCode=single(370);
                if dual || ~cfg.ASSIST
                    b=U*U+V*V;
                    gateCode=single(368);
                    if b>cfg.K.min2Sq(i)
                        gateCode=single(369);
                        P=(xx-yy)*U+single(2)*X*Y*V;
                        [accepted,signR]=direction_gate(P,a,b,cfg.RMIN(i),cfg.K.rminSq(i),cfg.SQRT_OPT);
                        if accepted
                            gateCode=single(370);
                            % A new PLL polarity does not reverse or reset a captured center.
                        r(row,5)=signR;
                        end
                    end
                end
            end
        end
        if sampled
            r(row,12)=gateCode;
        end
    else
        gateCode=r(row,12);
        if gateCode==0 % Waiting for the first scheduled observation.
            statusCode=single(365);
            return
        end
    end
    good=gateCode==370; fundOK=gateCode>=368;
    statusCode=gateCode;
    if ~good
        r(row,2)=single(3);r(row,5:7)=single(0);
        if i~=2 || ~fundOK
            if slow,r(row,9:10)=single(0);end
            return
        end
        % Fundamental alone gives phase modulo 180 deg only. Stay in dual mode.
        confirmed=false;
        sigma=single(1);
    else
        sigma=r(row,5);
    end
    % Only PLL votes use the 1X/2X projection.
    voteSign=sigma;
    if slow && good && ~evaluate && (dual || ~cfg.ASSIST)
        voteSign=direction_sign((X*X-Y*Y)*U+single(2)*X*Y*V);
    end
    u=X; q=Y;
    if cfg.PLL_ENABLE
        q=X*S+Y*C;
        u=X*C-Y*S;
    end
    % J is demodulated against sine (X) and cosine (Y). Use its signed
    % in-phase component before the PLL step, never sigma*u or abs(u).
    gradVal=grad_response(u,cfg.G_DEAD(i),cfg.K.gradInvSpan(i),cfg.GRAD_PROP);
    gradSign=direction_sign(gradVal);
    gradScale=abs(gradVal);
    if snapshot,r(row,11)=gradVal;end
    phaseSign=sigma;
    if slow,phaseSign=voteSign;end
    if ~good
        % b0 can track modulo 180 degrees from the fundamental alone.
        phaseSign=single(1);
        if u<0,phaseSign=single(-1);end
    end
    w=phaseSign*u;
    if ~showAngle
        deg=held;
    elseif cfg.ATAN2_APPROX
        deg=atan2_approx_deg(phaseSign*q,w);
    else
        deg=atan2(phaseSign*q,w)*single(180/pi);
    end
    % Mode 4 keeps 2X active with an already confirmed direction.
    % Only fresh capture uses the confirmation counter.
    capturing = r(row,2)==1 || r(row,2)==3;
    if dual
        if capturing && i==2 && confirmed
            if r(row,6)~=sigma,r(row,6)=sigma;r(row,7)=single(0);end
            if sampled
                % Six observations spaced 10 ms apart span 50 ms.
                confirmed=evaluate && r(row,7)>=single(50);
                if evaluate,r(row,7)=min(single(50),r(row,7)+single(10));end
            else
                r(row,7)=min(single(50),r(row,7)+single(1));
                confirmed=r(row,7)>=single(50);
            end
            if ~confirmed,statusCode=single(377);end
        end
        if confirmed
            if capturing
                r(row,2)=single(4);
                r(row,6:7)=single(0);
            end
            if evaluate && cfg.ASSIST && w>0 && abs(q)<cfg.TAN_EXIT*w
                r(row,2)=single(2);
            end
        end
    elseif evaluate && cfg.ASSIST && (w<=0 || abs(q)>=cfg.TAN_LOST*w)
        r(row,2)=single(4);
        statusCode=single(378);
    end
    % Eq.70: rotate on scheduled valid samples, including capture.
    if cfg.PLL_ENABLE
        if slow && ~snapshot
            % The sign of the vote balance decides one MU step, never its size.
            r(row,9)=r(row,9)-direction_sign(phaseSign*q);
            r(row,10)=r(row,10)+single(1);
            d=single(0);
            if phaseTick==int32(5*(i-1))
                if r(row,10)==10,d=direction_sign(r(row,9));end
                r(row,9:10)=single(0);
            end
        else
            d=-phaseSign*sign(q);
        end
        if d~=0
            ds=d*cfg.K.sinMu;
            r(row,3)=cfg.K.cosMu*C-ds*S;
            r(row,4)=cfg.K.cosMu*S+ds*C;
        end
        if edge,r(row,3:4)=normalize_pll(r(row,3:4),cfg.SQRT_OPT);end
    end
end
% Count elapsed milliseconds under the held decision, not gate calls.
if ~confirmed || capturing,return;end
if statusCode~=378,statusCode=single(371);end
if ~seek,statusCode=single(372);end
if ~seek
    r(row,6:7)=single(0);
else
    if snapshot || ~slowCenter
        if gradSign~=r(row,6),r(row,6)=gradSign;r(row,7)=single(0);end
        if gradSign==0,return;end
    end
    % A new streak after reset, invalid data, reversal or a gate must
    % recompute the rate before applying the first accepted increment.
    newRun=r(row,7)<single(200);
    ticks=single(1);
    direction=-gradSign;
    if slowCenter
        r(row,7)=min(single(209),r(row,7)+single(1));
        slot=int32(2+5*(i-1));
        if snapshot
            % Use the held in-phase gradient on the staggered center slot.
            if r(row,7)<200,return;end
            statusCode=single(373);
            if phaseTick~=slot,return;end
        else
            % Full-rate demodulation: each vote uses the signed J gradient.
            if phaseTick==slot+int32(1) || r(row,7)==1
                r(row,11)=gradSign;
            else
                r(row,11)=r(row,11)+gradSign;
            end
            if r(row,7)>=200 && statusCode~=378,statusCode=single(373);end
            if phaseTick~=slot || r(row,7)<10,return;end
            majority=direction_sign(r(row,11));
            r(row,11)=single(0);
            if majority==0
                r(row,6:7)=single(0);
                return
            end
            if r(row,6)~=0 && majority~=r(row,6),r(row,7)=single(10);end
            r(row,6)=majority;
            if r(row,7)<200,return;end
            direction=-majority;
        end
        ticks=r(row,7)-single(199);
    else
        r(row,7)=min(single(200),r(row,7)+single(1));
    end
    if r(row,7)>=200
        oldCenter=r(row,1);
        % Compensated single-precision addition, discard residual at limits.
        rate=cfg.GAMMA(i);
        if i==2 && cfg.B_PEN_EN
            rate=b_outward_rate(r(row,1),direction,rate,cfg.K.bMin,cfg.B_PEN_K,newRun,cfg.B_PEN_10MS && ~slowCenter);
        end
        inc=rate*(cfg.DT*ticks)*(direction*gradScale)-r(row,8);
        candidate=r(row,1)+inc;
        r(row,8)=(candidate-r(row,1))-inc;
        if candidate>=cfg.DMAX(i) || candidate<=cfg.DMIN(i),r(row,8)=single(0);end
        r(row,1)=min(cfg.DMAX(i),max(cfg.DMIN(i),candidate));
        statusCode=single(375)+sign(r(row,1)-oldCenter);
    end
end
end

function rate=b_outward_rate(center,direction,base,minimum,k,newRun,slow)
% Update the direction test every tick. Never hold a reduced return rate.
coder.inline('always');
persistent saved remaining
if isempty(remaining)
    saved=single(0); remaining=int32(0);
end
rate=base;
if center*direction<=0
    remaining=int32(0);
elseif ~slow || newRun || remaining==0
    rate=max(minimum,base/(single(1)+k*center*center));
    saved=rate;
    remaining=int32(9);
else
    rate=saved;
    remaining=remaining-int32(1);
end
end

function [c,s] = advance_ref(c,s,k,edge,wrap)
% Rotate once per sample. Correct amplitude each block and restart at the
% original 10 s phase wrap (integer cycles), so roundoff cannot accumulate.
if wrap
    c(:)=single(1); s(:)=single(0);
else
    nextC=k.refCos.*c-k.refSin.*s;
    s=k.refSin.*c+k.refCos.*s;
    c=nextC;
    if edge
        gain=single(1.5)-single(0.5).*(c.*c+s.*s);
        c=c.*gain; s=s.*gain;
    end
end
end

function vote=direction_sign(x)
% A zero projection abstains. Positive and negative samples have equal weight.
coder.inline('always');
vote=single(0);
if x>0,vote=single(1);elseif x<0,vote=single(-1);end
end

function g=grad_response(u,gDead,invSpan,useProp)
% Signed normalized gradient in [-1,1]: deadband + linear ramp + saturation.
coder.inline('always');
s=direction_sign(u);
if ~useProp || s==0
    g=s; return
end
au=abs(u);
if au<=gDead
    g=single(0);
else
    g=s*min(single(1),(au-gDead)*invSpan);
end
end

function [good,sigma] = direction_gate(P,a,b,rmin,rminSq,useOpt)
% The original ratio is P/(a*sqrt(b)), with a,b strictly positive.
% In the optimized path compare its square and take the numerator sign.
if useOpt
    lhs=P*P;
    rhs=(a*a)*(b*rminSq);
    good=isfinite(lhs) && isfinite(rhs) && lhs>=rhs;
    sigma=sign(P);
else
    R=P/(a*sqrt(b));
    good=isfinite(R) && abs(R)>=rmin;
    sigma=sign(R);
end
end

function cs = normalize_pll(cs,useOpt)
m=cs(1)^2+cs(2)^2;
if useOpt
    % One Newton correction around m=1; phase rotation preserves unit norm.
    cs=cs*(single(1.5)-single(0.5)*m);
else
    cs=cs/sqrt(m);
end
end

function deg = atan2_approx_deg(y,x)
% Seventh-order minimax approximation on [0,1], in degrees.
% Exact handling of axes and diagonals; reconstruct the full quadrant.
ax=abs(x); ay=abs(y);
if ax==ay
    if ax==0
        deg=single(0); return
    end
    deg=single(45);
else
    swap=ay>ax;
    if swap
        t=ax/ay;
    else
        t=ay/ax;
    end
    t2=t*t;
    deg=t*(single(57.24627)+t2*(single(-18.355669)+ ...
        t2*(single(8.267282)+t2*single(-2.1578846))));
    if swap,deg=single(90)-deg;end
end
if x<0,deg=single(180)-deg;end
if y<0,deg=-deg;end
end

function k = fixed_params(mu,min1,min2,dt,recheck,bMax,bMin,startup,eRef,cycles,rmin,gDead,gSat)
% Fixed for the lifetime of this controller. Preserve single precision.
k.cosMu = cos(mu);
k.sinMu = sin(mu);
k.sinMu10=sin(mu*single(10)); k.cosMu10=cos(mu*single(10));
% Phase increments evaluated in double, rounded once to single.
step = (2*pi/10000)*double(cycles);
k.refCos = single(cos(step));
k.refSin = single(sin(step));
k.min1Sq = min1 .* min1;
k.min2Sq = min2 .* min2;
k.rminSq = rmin .* rmin;
k.startTicks = int32(round(startup / dt));
k.recheckTicks = max(int32(1),int32(round(recheck / dt)));
k.bMin = min(bMax,bMin);
k.eRef = max(eRef,single(1e-12));
k.gradInvSpan = single(1) ./ max(gSat - gDead, single(1e-6));
end

function [c,s] = sdft_step(n,twoPi,useTable)
coder.inline('always');
persistent cache
% Same single precision angles as the direct path. No table in cfg.
if useTable && n>=20 && n<=256
    if coder.target('MATLAB')
        if isempty(cache), cache=step_table(256); end
        c=cache(1,n-19); s=cache(2,n-19);
    else
        tab=coder.const(@step_table,256);
        c=tab(1,n-19); s=tab(2,n-19);
    end
else
    a=twoPi/single(n); c=cos(a); s=sin(a);
end
end

function tab=step_table(nmax)
a=single(2*pi)./single(20:nmax);
tab=[cos(a);sin(a)];
end

function [s,c]=ref_lookup(n,cycles)
persistent cache
% Quarter-wave lookup, indexed from the existing 10000-tick counter.
% Exact integer arithmetic for 0..6 cycles; no oscillator state or division.
% 0 <= n <= 9999; 0 <= cycles <= 6. Product fits in uint16.
k=uint16(n)*uint16(cycles);
if k>=40000, k=k-40000; end
if k>=20000, k=k-20000; end
if k>=10000, k=k-10000; end
negS=k>=5000;
if negS, k=k-5000; end
negC=k>=2500;
if negC, k=5000-k; end
if coder.target('MATLAB')
    if isempty(cache), cache=quarter_table(2500); end
    s=cache(k+1); c=cache(2501-k);
else
    tab=coder.const(@quarter_table,2500);
    s=tab(k+1); c=tab(2501-k);
end
if negS, s=-s; end
if negC~=negS, c=-c; end
end

function tab=quarter_table(quarter)
tab=single(sin((0:quarter)*(2*pi/10000)));
end
