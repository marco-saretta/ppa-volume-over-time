# bilevel.jl: the bilevel NBS (single-level form, eq:v2_single in 03_3), solved with Gurobi.
# Mirrors BilevelModel in src/ppa_vot/model/model.py block by block: same variables, bounds, rows,
# objective and solver parameters. Julia uses Gurobi 13.0.3 (Gurobi.jl does not support 14 yet).
#
# Run from the repo root:  julia --project=mcp_julia mcp_julia/src/bilevel.jl
# or in the REPL:          include("mcp_julia/src/bilevel.jl")
using JuMP, Gurobi
include(joinpath(@__DIR__, "toy_data.jl"))

# Gurobi parameters of the 2026-12-02 checks (bilevel_runner.user_cfg)
const SOLVER = (MIPGap = 1e-9, NumericFocus = 0, FeasibilityTol = 1e-6, OptimalityTol = 1e-6,
                Cuts = -1, Presolve = 0, TimeLimit = Inf, Threads = 4)

function build_bilevel(d; solver = SOLVER)
    # ---- configure_model ----
    # direct_model: JuMP talks to Gurobi directly, so we can add the log general constraint
    # with the same C call that gurobipy's addGenConstrLog makes
    m = direct_model(Gurobi.Optimizer())
    for (k, val) in pairs(solver)
        set_attribute(m, String(k), val)
    end
    H, T, O = d.n_H, d.n_T, d.n_Omega
    lam = d.sc_prices

    # ---- add_v ----
    # Bargaining variables, surplus in [epsilon, W_max]
    @variable(m, d.epsilon <= w_G <= d.W_max)
    @variable(m, d.epsilon <= w_L <= d.W_max)
    if d.objective == "nbs"
        @variable(m, log(d.epsilon) <= ln_w_G <= log(d.W_max))
        @variable(m, log(d.epsilon) <= ln_w_L <= log(d.W_max))
    end
    @variable(m, u_G)                       # mean-CVaR utility
    @variable(m, u_L)
    @variable(m, phi_G[1:O])                # net earnings
    @variable(m, phi_L[1:O])

    # Contract variables
    @variable(m, d.volume_lower <= V <= d.volume_upper)
    @variable(m, aux_sv)                    # z = S V
    @variable(m, d.quota_lower <= q[1:H, 1:T, 1:O] <= d.quota_upper)

    # Duals of the lower level, bounded by the week's prices
    lam_min = [minimum(lam[:, t, w]) for t in 1:T, w in 1:O]
    lam_max = [maximum(lam[:, t, w]) for t in 1:T, w in 1:O]
    @variable(m, lam_min[t, w] <= rho[t = 1:T, w = 1:O] <= lam_max[t, w])
    @variable(m, 0 <= mu_u[h = 1:H, t = 1:T, w = 1:O] <= lam_max[t, w] - lam_min[t, w])  # cap
    @variable(m, 0 <= mu_l[h = 1:H, t = 1:T, w = 1:O] <= lam_max[t, w] - lam_min[t, w])  # floor

    # Binary expansion of V: V = delta_V sum_k 2^k z_k, xi_k = rho z_k
    if d.binary
        n_K = ceil(Int, log2(d.volume_upper / d.delta_V + 1))
        weights = [d.delta_V * 2.0^k for k in 0:n_K-1]
        @variable(m, z[1:n_K], Bin)
        @variable(m, xi[1:n_K, 1:T, 1:O])
    end

    # Risk aversion variables (CVaR)
    @variable(m, zeta_G)
    @variable(m, zeta_L)
    @variable(m, eta_G[1:O] >= 0)
    @variable(m, eta_L[1:O] >= 0)

    # ---- add_cons ----
    # Surpluses
    @constraint(m, w_G == u_G - d.d_G)
    @constraint(m, w_L == u_L - d.d_L)

    # Surplus log equivalence (NBS objective only): Gurobi general constraint ln_w = log(w)
    if d.objective == "nbs"
        grb = backend(m)
        for (w, lnw, name) in ((w_G, ln_w_G, "log_G"), (w_L, ln_w_L, "log_L"))
            ret = Gurobi.GRBaddgenconstrLog(grb, name, Gurobi.c_column(grb, index(w)),
                                            Gurobi.c_column(grb, index(lnw)), "")
            ret == 0 || error("GRBaddgenconstrLog failed with code $ret")
        end
    end

    # Utilities
    @constraint(m, u_G == (1 - d.beta_G) * sum(d.pi[w] * phi_G[w] for w in 1:O)
        + d.beta_G * (zeta_G - 1 / (1 - d.alpha_G) * sum(d.pi[w] * eta_G[w] for w in 1:O)))
    @constraint(m, u_L == (1 - d.beta_L) * sum(d.pi[w] * phi_L[w] for w in 1:O)
        + d.beta_L * (zeta_L - 1 / (1 - d.alpha_L) * sum(d.pi[w] * eta_L[w] for w in 1:O)))
    # CVaR: shortfall below zeta, one row per scenario
    @constraint(m, [w = 1:O], eta_G[w] >= zeta_G - phi_G[w])
    @constraint(m, [w = 1:O], eta_L[w] >= zeta_L - phi_L[w])

    # Net earnings: merchant revenue and cost, and PPA energy valued at the spot price
    spot_G = [sum(lam[h, t, w] * d.sc_p_G[h, t, w] for h in 1:H, t in 1:T) for w in 1:O]
    spot_L = [sum(lam[h, t, w] * d.sc_p_L[h, t, w] for h in 1:H, t in 1:T) for w in 1:O]
    lam_q = [@expression(m, sum(lam[h, t, w] * q[h, t, w] for h in 1:H, t in 1:T)) for w in 1:O]
    @constraint(m, [w = 1:O], phi_G[w] == d.n_T * aux_sv + spot_G[w] - lam_q[w])
    @constraint(m, [w = 1:O], phi_L[w] == -d.n_T * aux_sv - spot_L[w] + lam_q[w])

    # Weekly volume
    @constraint(m, [t = 1:T, w = 1:O], sum(q[h, t, w] for h in 1:H) == V)

    # Strike bounds times V: S_lo V <= z <= S_hi V
    @constraint(m, aux_sv >= d.strike_lower * V)
    @constraint(m, aux_sv <= d.strike_upper * V)

    # Dual feasibility
    @constraint(m, [h = 1:H, t = 1:T, w = 1:O], lam[h, t, w] - rho[t, w] + mu_u[h, t, w] - mu_l[h, t, w] == 0)

    # Strong duality: rho V linearised (binary) or left bilinear (nonconvex MIQCP)
    if d.binary
        @constraint(m, V == sum(weights[k] * z[k] for k in 1:n_K))
        @constraint(m, [k = 1:n_K, t = 1:T, w = 1:O], xi[k, t, w] >= lam_min[t, w] * z[k])
        @constraint(m, [k = 1:n_K, t = 1:T, w = 1:O], xi[k, t, w] <= lam_max[t, w] * z[k])
        @constraint(m, [k = 1:n_K, t = 1:T, w = 1:O], xi[k, t, w] >= rho[t, w] - lam_max[t, w] * (1 - z[k]))
        @constraint(m, [k = 1:n_K, t = 1:T, w = 1:O], xi[k, t, w] <= rho[t, w] - lam_min[t, w] * (1 - z[k]))
        rho_V = [@expression(m, sum(weights[k] * xi[k, t, w] for k in 1:n_K)) for t in 1:T, w in 1:O]
    else
        rho_V = [@expression(m, rho[t, w] * V) for t in 1:T, w in 1:O]
    end
    @constraint(m, [t = 1:T, w = 1:O],
        sum(lam[h, t, w] * q[h, t, w] for h in 1:H)
        == rho_V[t, w] - d.quota_upper * sum(mu_u[h, t, w] for h in 1:H)
                       + d.quota_lower * sum(mu_l[h, t, w] for h in 1:H))

    # ---- add_objective ----
    if d.objective == "nbs"
        @objective(m, Max, d.tau_G * ln_w_G + (1 - d.tau_G) * ln_w_L)
    else
        # joint surplus: the strike is a transfer, so the NBS volume maximises W
        @objective(m, Max, w_G + w_L)
    end

    # ---- add_start ----
    if d.guess
        Vs = d.guess_volume
        if d.binary
            n = round(Int, Vs / d.delta_V)
            Vs = n * d.delta_V
            for k in 1:n_K
                set_start_value(z[k], (n >> (k - 1)) & 1)
            end
        end
        set_start_value(V, Vs)
        d.guess_strike === nothing || set_start_value(aux_sv, d.guess_strike * Vs)
    end
    return m
end

function solve_bilevel(m, label)
    optimize!(m)
    st = termination_status(m)
    if result_count(m) == 0
        println("$label: status $st, no solution")
        return nothing
    end
    Vv = value(m[:V])
    S = value(m[:aux_sv]) / max(Vv, 1e-12)
    wG, wL = value(m[:w_G]), value(m[:w_L])
    gap = relative_gap(m)
    println("$label: status $st, $(round(solve_time(m), digits = 2)) s, gap $(round(gap, sigdigits = 2)), ",
            "V $(round(Vv, digits = 6)), S $(round(S, digits = 6)), ",
            "w_G $(round(wG, digits = 4)), w_L $(round(wL, digits = 4)), W $(round(wG + wL, digits = 4))")
    return (V = Vv, S = S, w_G = wG, w_L = wL)
end

# ---- run on the toy (only when this file is run as a script, not when another file includes it) ----
if abspath(PROGRAM_FILE) == @__FILE__
    d = toy_data()
    println("Gurobi ", Gurobi._GUROBI_VERSION, " | toy: d_G = $(d.d_G), d_L = $(d.d_L), W_max = $(d.W_max)")
    solve_bilevel(build_bilevel(d), "toy bilinear nbs")
    solve_bilevel(build_bilevel(merge(d, (binary = true,))), "toy binary nbs")
end
