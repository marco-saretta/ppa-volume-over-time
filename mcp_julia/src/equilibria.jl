# equilibria.jl: the equilibrium models of the VOT PPA as MCPs, solved with PATH, built from the same blocks.
# Library file: it defines functions and runs nothing. Use toy_market.jl, toy_offers.jl, run_market.jl, run_offers.jl.
#
#   market   price-taking, mean-CVaR: the seller maximises u^G given S, the load maximises u^L given S and
#            the marginal price rho of the path (belief b); clearing V^G - V^L ⟂ S
#   nbs_kkt  the NBS as a KKT system: volume row (sum of the two marginal rows = W'(V)) ⟂ V, split row ⟂ S
#   offers   alternating offers with breakdown probability p (Binmore, Rubinstein, Wolinsky 1986):
#              G proposes (V_G, S_G) = argmax u^G  s.t.  u^L >= p d^L + (1 - p) u^L(L's proposal)   [kappa_G]
#              L proposes (V_L, S_L) = argmax u^L  s.t.  u^G >= p d^G + (1 - p) u^G(G's proposal)   [kappa_L]
#
# Block of one contract (V, S): the seller's cheapest path for V (dispatch KKT, q box-bounded) and the
# CVaR LP of both parties (KKT). theta-tilde = (1 - beta) pi + theta is a party's risk-adjusted probability.
# Conventions here (not the risk-neutral eq:mk_mcp of 03_4): rho_{t omega} = price of the last hour used
# (EUR/MWh, no pi scaling), earnings scaled by `scale` (1e-3: kEUR) so PATH sees numbers of order 1.
# The data NamedTuple is the one of toy_data.jl / dataset.jl (same fields as the Python DataLoader).
using JuMP, PATHSolver, Printf
include(joinpath(@__DIR__, "toy_data.jl"))   # mean_cvar

# PATH needs a license above 300 variables (public courtesy string, valid to 31 Dec 2035, mcp_julia/LICENSE)
ENV["PATH_LICENSE_STRING"] = "1259252040&Courtesy&&&USR&GEN2035&5_1_2026&1000&PATH&GEN&31_12_2035&0_0_0&6000&0_0"

# ---------------------------------------------------------------- helpers (plain Julia, no model)

"merchant revenue and cost per (week, scenario)"
merchant(d) = ([sum(d.sc_prices[h, t, w] * d.sc_p_G[h, t, w] for h in 1:d.n_H) for t in 1:d.n_T, w in 1:d.n_Omega],
               [sum(d.sc_prices[h, t, w] * d.sc_p_L[h, t, w] for h in 1:d.n_H) for t in 1:d.n_T, w in 1:d.n_Omega])

"smallest V with a feasible path: every hour at its floor"
V_min(d) = max(d.volume_lower, d.n_H * d.quota_lower)

"cheapest-first path at V and the price of the hour being filled (the dispatch LP solution)"
function cheapest_path(d, V)
    H, T, O, lam = d.n_H, d.n_T, d.n_Omega, d.sc_prices
    q = fill(d.quota_lower, H, T, O)
    rho = zeros(T, O)
    for t in 1:T, w in 1:O
        left = V - H * d.quota_lower
        for h in sortperm(lam[:, t, w])
            add = min(d.quota_upper - d.quota_lower, left)
            q[h, t, w] += add
            left -= add
            rho[t, w] = lam[h, t, w]
            left <= 1e-12 && break
        end
    end
    return q, rho
end

"theta, zeta, eta of the CVaR LP at earnings phi (equal probabilities)"
function cvar_tail(phi, alpha, beta)
    O = length(phi)
    k = (1 - alpha) * O                      # number of tail scenarios (may be fractional)
    order = sortperm(phi)
    th = zeros(O)
    mass = k
    for w in order
        take = min(1.0, mass)
        th[w] = beta / k * take
        mass -= take
        mass <= 1e-12 && break
    end
    z = phi[order[ceil(Int, k - 1e-12)]]
    return th, z, max.(z .- phi, 0.0)
end

"""Market strike at volume V from the seller's row, sum_w theta-tilde^G_w sum_t (S - rho_tw) = 0:
S = sum_w theta-tilde^G_w sum_t rho_tw / |T|. theta-tilde^G does not depend on S (S shifts every scenario's
earnings by |T| S V), so this is exact at the market V and is used as PATH's starting strike."""
function market_strike(d, V)
    q, rho = cheapest_path(d, V)
    AG, _ = merchant(d)
    C = [sum(d.sc_prices[:, t, w] .* q[:, t, w]) for t in 1:d.n_T, w in 1:d.n_Omega]
    phiG = vec(sum(AG .- C, dims = 1))                 # earnings at S = 0: only the order matters
    th, _, _ = cvar_tail(phiG, d.alpha_G, d.beta_G)
    tt = (1 - d.beta_G) .* d.pi .+ th                  # theta-tilde^G, sums to 1
    return sum(tt[w] * sum(rho[:, w]) for w in 1:d.n_Omega) / d.n_T
end

# ---------------------------------------------------------------- the contract block

"""One contract (V, S): variables and the KKT rows shared by all institutions.
VL = nothing: the load's earnings use the block's V. Otherwise (market, belief b) the load's earnings use its own
volume VL and value the difference VL - V at the marginal price rho."""
function block!(m, d, tag; scale, V0, S0, VL = nothing)
    H, T, O = d.n_H, d.n_T, d.n_Omega
    lam, prob = d.sc_prices, d.pi
    @assert all(prob .≈ 1 / O) "cvar_tail assumes equal probabilities"
    AG, AL = merchant(d)

    q = @variable(m, [1:H, 1:T, 1:O], lower_bound = d.quota_lower, upper_bound = d.quota_upper, base_name = "q_$tag")
    rho = @variable(m, [1:T, 1:O], base_name = "rho_$tag")
    V = @variable(m, lower_bound = V_min(d), upper_bound = d.volume_upper, base_name = "V_$tag")
    S = @variable(m, base_name = "S_$tag")
    zG = @variable(m, base_name = "zeta_G_$tag")
    zL = @variable(m, base_name = "zeta_L_$tag")
    etaG = @variable(m, [1:O], lower_bound = 0, base_name = "eta_G_$tag")
    etaL = @variable(m, [1:O], lower_bound = 0, base_name = "eta_L_$tag")
    thG = @variable(m, [1:O], lower_bound = 0, base_name = "theta_G_$tag")
    thL = @variable(m, [1:O], lower_bound = 0, base_name = "theta_L_$tag")

    C = @expression(m, [t in 1:T, w in 1:O], sum(lam[h, t, w] * q[h, t, w] for h in 1:H))
    phiG = @expression(m, [w in 1:O], scale * sum(AG[t, w] + S * V - C[t, w] for t in 1:T))
    if VL === nothing
        phiL = @expression(m, [w in 1:O], scale * sum(-AL[t, w] - S * V + C[t, w] for t in 1:T))
    else
        phiL = @expression(m, [w in 1:O], scale * sum(-AL[t, w] - S * VL + C[t, w] + rho[t, w] * (VL - V) for t in 1:T))
    end

    # dispatch KKT, the seller's cheapest path for V: q in [floor, cap] ⟂ lambda - rho (box pair), volume ⟂ rho
    @constraint(m, [h in 1:H, t in 1:T, w in 1:O], lam[h, t, w] - rho[t, w] ⟂ q[h, t, w])
    @constraint(m, [t in 1:T, w in 1:O], sum(q[h, t, w] for h in 1:H) - V ⟂ rho[t, w])

    # CVaR KKT of each party: max (1-beta) E phi + beta (zeta - E eta / (1-alpha)), eta >= zeta - phi  [theta]
    for (z, eta, th, phi, a, b) in ((zG, etaG, thG, phiG, d.alpha_G, d.beta_G), (zL, etaL, thL, phiL, d.alpha_L, d.beta_L))
        @constraint(m, sum(th) - b ⟂ z)                                   # zeta free
        @constraint(m, [w in 1:O], b * prob[w] / (1 - a) - th[w] ⟂ eta[w]) # eta >= 0
        @constraint(m, [w in 1:O], eta[w] - z + phi[w] ⟂ th[w])           # theta >= 0
    end
    uG = @expression(m, (1 - d.beta_G) * sum(prob[w] * phiG[w] for w in 1:O)
                        + d.beta_G * (zG - sum(prob[w] * etaG[w] for w in 1:O) / (1 - d.alpha_G)))
    uL = @expression(m, (1 - d.beta_L) * sum(prob[w] * phiL[w] for w in 1:O)
                        + d.beta_L * (zL - sum(prob[w] * etaL[w] for w in 1:O) / (1 - d.alpha_L)))
    # marginal utility of one more MWh per week (scale omitted), the path anticipated through rho
    mG = @expression(m, sum(((1 - d.beta_G) * prob[w] + thG[w]) * sum(S - rho[t, w] for t in 1:T) for w in 1:O))
    mL = @expression(m, sum(((1 - d.beta_L) * prob[w] + thL[w]) * sum(rho[t, w] - S for t in 1:T) for w in 1:O))

    # warm start consistent with V0, S0
    q0, rho0 = cheapest_path(d, V0)
    C0 = [sum(lam[:, t, w] .* q0[:, t, w]) for t in 1:T, w in 1:O]
    pG0 = scale .* vec(sum(AG .+ S0 * V0 .- C0, dims = 1))
    pL0 = scale .* vec(sum(-AL .- S0 * V0 .+ C0, dims = 1))
    tG, zG0, eG0 = cvar_tail(pG0, d.alpha_G, d.beta_G)
    tL, zL0, eL0 = cvar_tail(pL0, d.alpha_L, d.beta_L)
    set_start_value.(q, q0); set_start_value.(rho, rho0); set_start_value(V, V0); set_start_value(S, S0)
    set_start_value(zG, zG0); set_start_value.(etaG, eG0); set_start_value.(thG, tG)
    set_start_value(zL, zL0); set_start_value.(etaL, eL0); set_start_value.(thL, tL)
    return (q = q, rho = rho, V = V, S = S, thG = thG, thL = thL, C = C, uG = uG, uL = uL, mG = mG, mL = mL)
end

function new_model(; time_limit = 1800, output = false)
    m = Model(PATHSolver.Optimizer)
    set_attribute(m, "output", output ? "yes" : "no")
    set_attribute(m, "time_limit", time_limit)
    set_attribute(m, "major_iteration_limit", 2000)
    set_attribute(m, "cumulative_iteration_limit", 1_000_000)
    set_attribute(m, "convergence_tolerance", 1e-9)
    return m
end

solve_status(m) = (st = termination_status(m); st == MOI.LOCALLY_SOLVED ? "ok" : string(st))

"V, S and the exact surpluses w = mean-CVaR - d (recomputed from the path, unscaled)"
function report(d, b, label)
    V, S = value(b.V), value(b.S)
    Cv = value.(b.C)
    AG, AL = merchant(d)
    pG = [sum(AG[t, w] + S * V - Cv[t, w] for t in 1:d.n_T) for w in 1:d.n_Omega]
    pL = [sum(-AL[t, w] - S * V + Cv[t, w] for t in 1:d.n_T) for w in 1:d.n_Omega]
    wG = mean_cvar(pG, d.pi, d.alpha_G, d.beta_G) - d.d_G
    wL = mean_cvar(pL, d.pi, d.alpha_L, d.beta_L) - d.d_L
    @printf("  %-40s V %11.6f  S %10.6f  w_G %12.4f  w_L %12.4f  W %12.4f\n", label, V, S, wG, wL, wG + wL)
    return (V = V, S = S, w_G = wG, w_L = wL, rho = value.(b.rho), C = Cv, theta_G = value.(b.thG), theta_L = value.(b.thL))
end

# ---------------------------------------------------------------- market (price-taking, belief b)
function market(d; V0, S0, scale = 1e-3, time_limit = 1800, output = false)
    m = new_model(; time_limit, output)
    VL = @variable(m, lower_bound = V_min(d), upper_bound = d.volume_upper, base_name = "V_L")
    set_start_value(VL, V0)
    b = block!(m, d, "mk"; scale, V0, S0, VL)
    # seller: S = its risk-adjusted marginal cost of the path
    @constraint(m, -b.mG ⟂ b.V)
    # load (belief b): S = its risk-adjusted marginal value, rho taken as given
    mLb = @expression(m, sum(((1 - d.beta_L) * d.pi[w] + b.thL[w]) * sum(b.rho[t, w] - b.S for t in 1:d.n_T) for w in 1:d.n_Omega))
    @constraint(m, -mLb ⟂ VL)
    # clearing
    @constraint(m, b.V - VL ⟂ b.S)
    t0 = time(); optimize!(m); secs = time() - t0
    r = report(d, b, "market [$(solve_status(m)), $(round(secs, digits = 1)) s]")
    @printf("      V_L %.6f\n", value(VL))
    return merge(r, (status = solve_status(m), secs = secs, V_L = value(VL)))
end

# ---------------------------------------------------------------- NBS as a KKT system
function nbs_kkt(d; V0, S0, scale = 1e-3, time_limit = 1800, output = false)
    m = new_model(; time_limit, output)
    b = block!(m, d, "nb"; scale, V0, S0)
    @constraint(m, -(b.mG + b.mL) ⟂ b.V)                               # volume: W'(V) = 0
    wG = @expression(m, b.uG - scale * d.d_G)
    wL = @expression(m, b.uL - scale * d.d_L)
    @constraint(m, (1 - d.tau_G) * wG - d.tau_G * wL ⟂ b.S)            # strike: w_G = tau W
    t0 = time(); optimize!(m); secs = time() - t0
    r = report(d, b, "NBS-KKT tau $(d.tau_G) [$(solve_status(m)), $(round(secs, digits = 1)) s]")
    return merge(r, (status = solve_status(m), secs = secs))
end

# ---------------------------------------------------------------- alternating offers
function offers(d; p, V0, S0G, S0L, scale = 1e-3, time_limit = 1800, output = false)
    m = new_model(; time_limit, output)
    g = block!(m, d, "pG"; scale, V0, S0 = S0G)    # G's proposal
    l = block!(m, d, "pL"; scale, V0, S0 = S0L)    # L's proposal
    kG = @variable(m, lower_bound = 0, base_name = "kappa_G"); set_start_value(kG, 1.0)
    kL = @variable(m, lower_bound = 0, base_name = "kappa_L"); set_start_value(kL, 1.0)
    T = d.n_T
    # G: max u^G(V_G, S_G) s.t. u^L(V_G, S_G) >= p d^L + (1 - p) u^L(V_L, S_L)   [kappa_G]
    @constraint(m, T * g.V * (kG - 1) ⟂ g.S)                          # d/dS: |T| V (1 - kappa_G) = 0
    @constraint(m, -(g.mG + kG * g.mL) ⟂ g.V)                          # d/dV
    @constraint(m, g.uL - (p * scale * d.d_L + (1 - p) * l.uL) ⟂ kG)   # L accepts
    # L: max u^L(V_L, S_L) s.t. u^G(V_L, S_L) >= p d^G + (1 - p) u^G(V_G, S_G)   [kappa_L]
    @constraint(m, T * l.V * (1 - kL) ⟂ l.S)
    @constraint(m, -(l.mL + kL * l.mG) ⟂ l.V)
    @constraint(m, l.uG - (p * scale * d.d_G + (1 - p) * g.uG) ⟂ kL)   # G accepts
    t0 = time(); optimize!(m); secs = time() - t0
    st = "$(solve_status(m)), $(round(secs, digits = 1)) s"
    rg = report(d, g, "offers p = $p, G proposes [$st]")
    rl = report(d, l, "offers p = $p, L proposes")
    @printf("      kappa_G %.6f  kappa_L %.6f\n", value(kG), value(kL))
    return (G = rg, L = rl, kappa_G = value(kG), kappa_L = value(kL), status = solve_status(m), secs = secs)
end

# ---------------------------------------------------------------- write results (plain CSV)
function save_result(dir, tag, r)
    mkpath(dir)
    open(joinpath(dir, "$(tag)_summary.csv"), "w") do io
        println(io, "V,S,w_G,w_L,W")
        println(io, join(repr.([r.V, r.S, r.w_G, r.w_L, r.w_G + r.w_L]), ","))
    end
    for (k, X) in (("rho", r.rho), ("cost", r.C))
        open(joinpath(dir, "$(tag)_$(k).csv"), "w") do io
            for i in axes(X, 1)
                println(io, join(repr.(X[i, :]), ","))
            end
        end
    end
end
