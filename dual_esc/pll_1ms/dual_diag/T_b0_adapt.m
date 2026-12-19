function [T_hat, beta3_hat, b0_err_deg, J_delta, J_equ, b0hat, T_err_deg] = T_b0_adapt(y, b0, T, beta3)
%#codegen
% 1 ms RCESO 双参数自适应。MODE=2 第3口为 b0 角度，第7口为 b0 状态码。MODE=1 仍用第3口显示 T 状态码。
% 输入1 y 为测量转速。零速或非有限时直通 T，保留 b0 寻优中心并暂停注入。
% 输入2 b0 接固定正标称增益，不得接旧 v 或回接 b0hat。
% 输入3 T 为独立标称机械周期(s)，输入4 beta3 为重复通道增益。
% 输出6 b0hat = b0*(1+delta_b)，包含探索。启动等待及关闭时直通。
% MODE=3 双参数，1 仅周期，2 仅增益，0 直通。
% 双频捕获、单频跟踪，100 ms 滑块，满窗后每 1 ms 更新相量和锁相角。
% 切窗或换速只冻结寻优中心，保留注入和锁相历史。切窗补齐前沿用上次有效代价。
%   输出（全 double，直接匹配 Simulink / ESO2 链路及 Scope 调试）：
%     T_hat     : 自适应修正后的重复周期 T*(1 + delta) (s)
%     beta3_hat : 直通输出 beta3（预留端口兼容）
%     有效角度每毫秒刷新，范围 [-180,180]，360 表示无有效估计。
%     J_delta   : 1x/2x 主要谐波指标 (A1^2 + A2^2)/A0^2（100 ms 平滑，用于监测主谐波抑制）
%     J_equ     : 综合代价 J 的 2.0 s 平滑版本（专供上位机/Scope 可视化查看，不进入控制环）
%
% 算法结构（固定采样周期 dT = 1e-3 s，每 1 ms 实时更新）：
%   1) SDFT + 帕塞瓦尔能量正交分解（单共享环形缓冲 sd_buf(256 single) = 1024 B）：
%      每 1 ms O(1) 提取 1/2 次谐波能量 E12 = 2*(|S1|^2+|S2|^2)/N^2，
%      同步用 O(1) 滑窗方差分解得全频段非谐波能量 Enon = max(Etot - E12, 0)，
%      直接合成无滤波瞬时综合代价 J = (E12 + lam_wb*Enon)/E_ref（零附加平滑滞后），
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
cfg.GAMMA    = single([     0.0005,    0.0500 ]); % T、b0 每秒最大变化率
cfg.B_PEN_EN = true;           % 仅 b0 中心远离初值时减小步长
cfg.B_PEN_K  = single(1.0);    % 衰减分母 1 + K * delta_b^2
cfg.B_GMIN   = single(0.0005); % 最小速率 /s，受 GAMMA(2) 上限约束
cfg.DT       = dT;
cfg.DMIN     = single([     -0.100,    -0.500 ]); % delta 中心下限
cfg.DMAX     = single([      0.100,     5.000 ]); % delta 中心上限
cfg.OUT_MIN  = single([     -0.1225,   -0.525 ]); % 含抖动的总输出下限
cfg.OUT_MAX  = single([      0.1225,    5.025 ]); % 含抖动的总输出上限
% 调整中心或幅度后，建议总限幅给 A1+A2 留足空间，避免削顶引入谐波。
% 总下限须大于 -1。捕获时 A1、A2 都须为正，关闭某路用 MODE。
cfg.N        = int32(10000);      % 固定 100 块，每块 100 拍，不单独修改 N。
cfg.ASSIST = true; % true: 倍频辅助、单频跟踪并周期复核；false: 基频和倍频始终同时注入
cfg.RECHECK_S = single(30); % 各通道单频跟踪秒数，到期恢复倍频至少一个完整解调窗
cfg.SEEK = true; % false 时冻结中心，仍执行注入和锁相
cfg.CYCLES   = single([5, 3]);    % 每窗基频周期数，默认 0.5 / 0.3 Hz
% 门限顺序为 [T b0]。b0 判向不足时仅跟踪模 180 度相位，双频保持，中心暂停。
cfg.MU       = single(0.001);    % 每拍锁相步长 rad，1 ms 时对应 1 rad/s
cfg.MIN1     = single([0.005 0.0025]);    % 归一化基频响应门限
cfg.MIN2     = single([0.003 0.0015]);    % 归一化倍频响应门限
cfg.RMIN     = single([0.5 0.25]);      % 归一化 R 置信门限
cfg.TAN_LOCK = single(0.57735027); % tan(30度)，允许中心更新
cfg.TAN_EXIT = single(1.7320508);  % tan(60度)，关闭倍频注入
cfg.TAN_LOST = single(3.7320508);  % tan(75度)，重新捕获
% 信号有效时，残余角绝对值在 [60,75) 度内保持原注入模式。

% 代价函数与调试观测参数（用户自行设定）
LAM_WB     = single(0.1);           % 非谐波水床+噪声惩罚权重 lambda_wb（直接进入代价 J）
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
CM2_LP     = single(10.0e-4);       % J_equ 显示 2.0 s EMA 平滑系数 (1 - exp(-1e-3/2))
% 持久状态
persistent inited tick
% SDFT 共享缓冲与状态 + 帕塞瓦尔 O(1) 滑窗方差累加器
persistent sd_buf sd_n sd_i sd_fill
persistent s1_re s1_im s2_re s2_im
persistent w1_c w1_s w2_c w2_s
persistent bg1_re bg1_im bg2_re bg2_im p1_c p1_s p2_c p2_s bg_k
persistent sum1 sum2 bg_s1 bg_s2
% 可视化显示平滑状态（仅用于 J_delta 和 J_equ 输出，不进入 J 解调）
persistent e12_disp j_equ_lp disp_init
% 换速检测与冻结
persistent T_lp freeze_cnt pll_started j_hold

if isempty(inited)
    inited     = int32(1);
    pll_started = false; j_hold = single(0);
    tick       = int32(0);

    sd_buf     = zeros(1, 256, 'single');
    n0         = int32(round(single(T) / dT));
    if EVAL_N > 0, n0 = EVAL_N; end
    if n0 < N_MIN, n0 = N_MIN; end
    if n0 > N_MAX, n0 = N_MAX; end
    sd_n       = n0;
    sd_i       = int32(1);
    sd_fill    = int32(0);

    s1_re = single(0); s1_im = single(0);
    s2_re = single(0); s2_im = single(0);
    th1   = TWO_PI / single(sd_n);
    w1_c  = cos(th1); w1_s = sin(th1);
    w2_c  = cos(single(2.0) * th1); w2_s = sin(single(2.0) * th1);

    bg1_re = single(0); bg1_im = single(0);
    bg2_re = single(0); bg2_im = single(0);
    p1_c = single(1); p1_s = single(0);
    p2_c = single(1); p2_s = single(0);
    bg_k = int32(0);

    sum1  = single(0); sum2  = single(0);
    bg_s1 = single(0); bg_s2 = single(0);

    e12_disp  = single(0);
    j_equ_lp  = single(0);
    disp_init = int32(0);

    T_lp       = single(T);
    freeze_cnt = int32(0);

end

% ==================== 0. 输入类型统一与换速保护 ====================
y_s = single(y);
y_on = isfinite(y_s) && y_s ~= 0;
if ~isfinite(y_s), y_s = single(0); end
T_s  = single(T);
b3_s = single(beta3);
if T_s < single(0.020), T_s = single(0.020); end
if T_s > single(0.250), T_s = single(0.250); end

tick  = tick + int32(1);

% 换速保护
T_lp = T_lp + single(0.04877) * (T_s - T_lp);
if abs(T_s - T_lp) > single(0.05) * T_lp
    freeze_cnt = int32(1000);
elseif freeze_cnt > int32(0)
    freeze_cnt = freeze_cnt - int32(1);
end

% ==================== 1. 实时 SDFT + 帕塞瓦尔全频段正交分解 ====================
x_old = sd_buf(sd_i);
sd_buf(sd_i) = y_s;
sd_i = sd_i + int32(1);
if sd_i > sd_n
    sd_i = int32(1);
end
if sd_fill < sd_n
    sd_fill = sd_fill + int32(1);
end

% O(1) 滑窗和与平方和（与 SDFT 严格共享同一窗口）
sum1 = sum1 + y_s - x_old;
sum2 = sum2 + y_s * y_s - x_old * x_old;
if sum2 < single(0.0), sum2 = single(0.0); end

% 主路径：O(1) 复数谐振滑动 DFT
dx1_r = s1_re + y_s - x_old;
dx1_i = s1_im;
s1_re = SD_R * (w1_c * dx1_r - w1_s * dx1_i);
s1_im = SD_R * (w1_s * dx1_r + w1_c * dx1_i);

dx2_r = s2_re + y_s - x_old;
dx2_i = s2_im;
s2_re = SD_R * (w2_c * dx2_r - w2_s * dx2_i);
s2_im = SD_R * (w2_s * dx2_r + w2_c * dx2_i);

% 后台精确重同步累加器（每 sd_n 拍同步复位，彻底消除 single 漂移）
bg1_re = bg1_re + y_s * p1_c;
bg1_im = bg1_im + y_s * p1_s;
bg2_re = bg2_re + y_s * p2_c;
bg2_im = bg2_im + y_s * p2_s;
bg_s1  = bg_s1  + y_s;
bg_s2  = bg_s2  + y_s * y_s;

np1_c = p1_c * w1_c + p1_s * w1_s;
np1_s = p1_s * w1_c - p1_c * w1_s;
p1_c  = np1_c; p1_s = np1_s;

np2_c = p2_c * w2_c + p2_s * w2_s;
np2_s = p2_s * w2_c - p2_c * w2_s;
p2_c  = np2_c; p2_s = np2_s;

bg_k = bg_k + int32(1);

if bg_k >= sd_n
    % 精确刷新主谐振器与帕塞瓦尔累加器
    s1_re = bg1_re; s1_im = bg1_im;
    s2_re = bg2_re; s2_im = bg2_im;
    sum1  = bg_s1;  sum2  = bg_s2;
    bg1_re = single(0); bg1_im = single(0);
    bg2_re = single(0); bg2_im = single(0);
    bg_s1  = single(0); bg_s2  = single(0);
    p1_c = single(1); p1_s = single(0);
    p2_c = single(1); p2_s = single(0);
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
        sd_buf(:) = single(0);
        sd_i      = int32(1);
        sd_fill   = int32(0);
        s1_re = single(0); s1_im = single(0);
        s2_re = single(0); s2_im = single(0);
        sum1  = single(0); sum2  = single(0);
        th1   = TWO_PI / single(sd_n);
        w1_c  = cos(th1); w1_s = sin(th1);
        w2_c  = cos(single(2.0) * th1); w2_s = sin(single(2.0) * th1);
    end
end

% 严格帕塞瓦尔能量分解：Etot = E12 + Enon（无滤波瞬时值，同源同量纲）
inv_n    = single(1.0) / single(sd_n);
y_avg   = sum1 * inv_n;
etot_raw = sum2 * inv_n - y_avg * y_avg;
if etot_raw < single(0.0), etot_raw = single(0.0); end

e12_raw  = single(2.0) * (s1_re * s1_re + s1_im * s1_im + s2_re * s2_re + s2_im * s2_im) * (inv_n * inv_n);
enon_raw = etot_raw - e12_raw;
if enon_raw < single(0.0), enon_raw = single(0.0); end

% 无滤波帕塞瓦尔综合代价 J（直接用于 delta 通道解调，零平滑滞后）
e_ref_use = E_REF;
if e_ref_use < single(1e-12), e_ref_use = single(1e-12); end
J_raw = (e12_raw + LAM_WB * enon_raw) / e_ref_use;

% 可视化观测平滑分支（仅生成 J_delta 与 J_equ 输出，不进入控制解调）
if sd_fill >= sd_n
    if disp_init == int32(0)
        e12_disp  = e12_raw;
        j_equ_lp  = J_raw;
        disp_init = int32(1);
    else
        e12_disp = e12_disp + CA2_LP * (e12_raw - e12_disp); % 100 ms 平滑（供 J_delta 主指标显示）
        j_equ_lp = j_equ_lp + CM2_LP * (J_raw   - j_equ_lp); % 2.0 s 平滑（供 J_equ 可视化查看）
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
    valid_cost = sd_fill >= sd_n && isfinite(J_raw) && J_raw >= single(0);
    if ~y_on || ~isfinite(T) || T < 0.02 || T > 0.25
        pll_started = false;
        j_hold = single(0);
        if ~y_on, runmode = int32(-1); end
    elseif tick > int32(round(ED_T0 / dT))
        if valid_cost
            j_hold = J_raw;
            pll_started = true;
        end
        if pll_started, runmode = MODE; end
    end
    cfg.SEEK = cfg.SEEK && valid_cost && freeze_cnt == 0;
    [T_hat,b0hat,b0_err_deg,T_err_deg] = dual_pll(j_hold,T,b0,runmode,cfg);
    if MODE==1 || MODE==2
        startup=0.0;
        if ~y_on
            startup=361;
        elseif ~isfinite(T) || T < 0.02 || T > 0.25
            startup=362;
        elseif tick <= int32(round(ED_T0 / dT))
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
beta3_hat = double(b3_s);
J_delta   = double(J_d);
J_equ     = double(j_equ_lp);
end

function [Tcmd,bCmd,bErr,tErr] = dual_pll(J,Tnom,b0,mode,cfg)
% Direct block SDFT, phase tracking every valid millisecond.
persistent z n last timer
if isempty(n)
    timer=zeros(2,1,'int32');
    z=zeros(2,8,'single'); n=int32(0); last=int32(0);
end
j=single(J); t=single(Tnom); m=int32(0);
if mode==1 || mode==2 || mode==3, m=int32(mode); end
if mode==-1, z(1,1)=single(0); end % Reset only the T center on invalid speed.
if ~isfinite(j) || j<0 || ~isfinite(t) || t<single(.02) || t>single(.25)
    m=int32(0);
end
reset=(last~=m || m==0);
if reset
    timer(:)=int32(0);
    z(:,2:8)=single(0); z(:,3)=single(1); n=int32(0);
    if m==1 || m==3, z(1,2)=single(1); end
    if m==2 || m==3, z(2,2)=single(1); end
    last=m;
end
cmd=z(:,1); phaseDeg=single([360 360]);
if m>0
    phi=single(n)*single(2*pi/10000);
    ref=zeros(8,1,'single');
    for i=1:2
        off=(i-1)*4;
        p=cfg.CYCLES(i)*phi; s=sin(p); c=cos(p);
        ref(off+1:off+4)=[s;c;single(2)*s*c;c*c-s*s];
        if z(i,2)==0, continue; end
        v=z(i,1)+cfg.A1(i)*s;
        % Positive timer counts 1X-only ticks. Negative timer fills a fresh 2X window.
        if ~cfg.ASSIST
            timer(i)=int32(0);
        elseif timer(i)>=max(int32(1),int32(round(cfg.RECHECK_S/cfg.DT)))
            timer(i)=-cfg.N;
        end
        if ~cfg.ASSIST || z(i,2)~=2 || timer(i)<0
            v=v+cfg.A2(i)*ref(off+3);
        end
        cmd(i)=min(cfg.OUT_MAX(i),max(cfg.OUT_MIN(i),v));
    end
    [fit,ready,edge]=block_sdft(j,ref,reset);
    if m==1,phaseDeg(2)=single(365);elseif m==2,phaseDeg(1)=single(365);end
    if ready
        for i=1:2
            if z(i,2)==0, continue; end
            k=2+(i-1)*4;
            tracking=z(i,2)==2;
            checking=timer(i)<0;
            localCfg=cfg;
            localCfg.SEEK=cfg.SEEK && ~checking;
            if ~checking || tracking
                [z(i,:),phaseDeg(i),statusCode]=pll_tick(z(i,:),fit(k:k+3),fit(1),edge,localCfg,i);
            else
                phaseDeg(i)=single(360);
                statusCode=single(379);
            end
            if checking
                statusCode=single(379);
                timer(i)=timer(i)+int32(1);
                if timer(i)==0
                    % Reacquire from fresh 1X/2X data; discard old quadrant only.
                    z(i,2)=single(3); z(i,5:7)=single(0);
                end
            elseif cfg.ASSIST && tracking && z(i,2)==2
                timer(i)=timer(i)+int32(1);
            else
                timer(i)=int32(0);
            end
            if m==1
                phaseDeg(2)=statusCode;
            elseif m==2
                phaseDeg(1)=statusCode;
            end
        end
    end
    n=n+int32(1);
    if n==cfg.N,n=int32(0);end
end
bErr=double(phaseDeg(2)); tErr=double(phaseDeg(1));
Tcmd=double(t*(single(1)+cmd(1)));
bCmd=double(b0)*double(single(1)+cmd(2));
end

function [fit,ready,edge]=block_sdft(j,ref,reset)
% Direct J and J*reference sums. 100 complete blocks, 100 ticks each.
% Intra-block interpolation expires a fraction of the oldest block.
persistent hist col tick filled cur total rebuilt
if isempty(col)
    hist=zeros(9,100,'single'); col=int32(1); tick=int32(0); filled=int32(0);
    cur=zeros(9,1,'single'); total=cur; rebuilt=cur;
end
if reset
    col=int32(1); tick=int32(0); filled=int32(0);
    cur(:)=single(0); total(:)=single(0); rebuilt(:)=single(0);
end
cur=cur+[j;j*ref];
tick=tick+int32(1);
edge=tick==100;
if edge
    hist(:,col)=cur;
    col=col+int32(1); if col>100,col=int32(1);end
    if filled<100,filled=filled+int32(1);end
    total=rebuilt+cur;
    cur(:)=single(0); rebuilt(:)=single(0); tick=int32(0);
    sums=total;
else
    sums=cur;
    if filled>=99
        slot=col+tick; if slot>100,slot=slot-int32(100);end
        rebuilt=rebuilt+hist(:,slot);
        if filled==100
            % k new samples replace k/100 of the original oldest block.
            fraction=single(tick)*single(.01);
            sums=total+cur-fraction*hist(:,col);
        end
    end
end
ready=filled==100;
fit=sums*single(.0002);
fit(1)=sums(1)*single(.0001);
end

function [r,deg,statusCode]=pll_tick(r,v,dc,edge,cfg,i)
% r: center, mode, C, S, reference sign, consecutive direction, good ticks, rounding residual
deg=single(360); dcOK=isfinite(dc) && dc>single(1e-10);
v=v/max(dc,single(1e-10));
X=v(1); Y=v(2); U=v(3); V=v(4);
a=X*X+Y*Y; b=U*U+V*V;
C=r(3); S=r(4); u=X*C-Y*S; q=X*S+Y*C;
good=dcOK && all(isfinite(v)) && a>cfg.MIN1(i)^2;
statusCode=single(366);
if dcOK && all(isfinite(v)),statusCode=single(367);end
fundOK=good;
dual=r(2)~=2;
confirmed=true;
if dual || ~cfg.ASSIST
    if good,statusCode=single(368);end
    good=good && b>cfg.MIN2(i)^2;
    if good
        statusCode=single(369);
        R=((X*X-Y*Y)*U+single(2)*X*Y*V)/(a*sqrt(b));
        good=isfinite(R) && abs(R)>=cfg.RMIN(i);
        if good
            if ~dual && sign(R)~=r(5)
                dual=true; r(2)=single(3); r(6:7)=single(0);
            end
            r(5)=sign(R);
        end
    end
end
if ~good
    r(2)=single(3);r(5:7)=single(0);
    if i~=2 || ~fundOK,return;end
    % Fundamental alone gives phase modulo 180 deg only. Stay in dual mode.
    confirmed=false;
    sigma=single(1);
    if u<0,sigma=single(-1);end
else
    sigma=r(5);
end
if good,statusCode=single(370);end
w=sigma*u;
deg=atan2(sigma*q,w)*single(180/pi);
if dual
    % b0: require a stable 2X sign for 50 ms before dropping 2X.
    if i==2 && confirmed
        if r(6)~=sigma,r(6)=sigma;r(7)=single(0);end
        r(7)=min(single(50),r(7)+single(1));
        confirmed=r(7)>=single(50);
        if ~confirmed,statusCode=single(377);end
    end
    if confirmed && w>0 && abs(q)<cfg.TAN_EXIT*w
        r(2)=single(2);r(6:7)=single(0);
    end
elseif w<=0 || abs(q)>=cfg.TAN_LOST*w
    statusCode=single(378);
    r(2)=single(3);r(5:7)=single(0);return
end
% Eq.70: rotate every valid tick, including capture, without a phase dead band.
d=-sigma*sign(q);
if d~=0
    r(3)=cos(cfg.MU)*C-d*sin(cfg.MU)*S;
    r(4)=cos(cfg.MU)*S+d*sin(cfg.MU)*C;
end
if edge,r(3:4)=r(3:4)/sqrt(r(3)^2+r(4)^2);end
% Require 200 valid ticks, then integrate every millisecond.
if dual,return;end
statusCode=single(371);
if ~cfg.SEEK,statusCode=single(372);end
if ~cfg.SEEK || w<=0 || abs(q)>=cfg.TAN_LOCK*w
    r(6:7)=single(0);
else
    if sign(u)~=r(6),r(6)=sign(u);r(7)=single(0);end
    r(7)=min(single(200),r(7)+single(1));
    if r(7)>=200
        oldCenter=r(1);
        % Compensated single-precision addition, discard residual at limits.
        rate=cfg.GAMMA(i);
        direction=-r(6);
        if i==2 && cfg.B_PEN_EN && r(1)*direction>0
            rate=max(min(rate,cfg.B_GMIN),rate/(single(1)+cfg.B_PEN_K*r(1)*r(1)));
        end
        inc=rate*cfg.DT*direction-r(8);
        candidate=r(1)+inc;
        r(8)=(candidate-r(1))-inc;
        if candidate>=cfg.DMAX(i) || candidate<=cfg.DMIN(i),r(8)=single(0);end
        r(1)=min(cfg.DMAX(i),max(cfg.DMIN(i),candidate));
        statusCode=single(375)+sign(r(1)-oldCenter);
    end
end
end
