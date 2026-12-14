# market_rn.jl: market (price-taking) equilibrium, risk neutral, eq:mk_mcp (28a-28k) in 03_4, solved with PATH.
# Each @constraint is one line of eq:mk_mcp, written as "function ⟂ variable":
#   free variable      -> the function is zero
#   variable >= 0      -> function >= 0, variable >= 0, product zero
# Multipliers are plain (no pi scaling): rho = pi_omega x the price of the last hour used.
#
# Run from the repo root:  julia --project=mcp_julia mcp_julia/src/market_rn.jl
# or in the REPL:          include("mcp_julia/src/market_rn.jl")
using JuMP, PATHSolver
include(joinpath(@__DIR__, "toy_data.jl"))

function build_market(d; V0 = 15.0, S0 = 30.0)
    m = Model(PATHSolver.Optimizer)
    set_silent(m)
    H, T, O = d.n_H, d.n_T, d.n_Omega
    lam, prob = d.sc_prices, d.pi
    q_lo, q_hi = d.quota_lower, d.quota_upper
    V_lo, V_hi = d.volume_lower, d.volume_upper

    # ---- variables (37 on the toy) ----
    # seller, dispatch
    @variable(m, q[1:H, 1:T, 1:O], start = V0 / H)          # free
    @variable(m, rho[1:T, 1:O])                             # free
    @variable(m, mu_cap[1:H, 1:T, 1:O] >= 0)
    @variable(m, mu_floor[1:H, 1:T, 1:O] >= 0)
    # seller, volume
    @variable(m, V_G, start = V0)                           # free
    @variable(m, sig_cap_G >= 0)
    @variable(m, sig_floor_G >= 0)
    # load
    @variable(m, V_L, start = V0)                           # free
    @variable(m, sig_cap_L >= 0)
    @variable(m, sig_floor_L >= 0)
    # market
    @variable(m, S, start = S0)                             # free

    # ---- rows, eq:mk_mcp ----
    # seller, dispatch
    @constraint(m, stat_q[h = 1:H, t = 1:T, w = 1:O],                                         # 28a
        prob[w] * lam[h, t, w] - rho[t, w] + mu_cap[h, t, w] - mu_floor[h, t, w] ⟂ q[h, t, w])
    @constraint(m, vol[t = 1:T, w = 1:O], sum(q[h, t, w] for h in 1:H) - V_G ⟂ rho[t, w])  # 28b
    @constraint(m, cs_cap[h = 1:H, t = 1:T, w = 1:O], q_hi - q[h, t, w] ⟂ mu_cap[h, t, w])  # 28c
    @constraint(m, cs_floor[h = 1:H, t = 1:T, w = 1:O], q[h, t, w] - q_lo ⟂ mu_floor[h, t, w])  # 28d
    # seller, volume
    @constraint(m, stat_V_G, -T * S + sum(rho) + sig_cap_G - sig_floor_G ⟂ V_G)              # 28e
    @constraint(m, cs_vcap_G, V_hi - V_G ⟂ sig_cap_G)                                        # 28f
    @constraint(m, cs_vfloor_G, V_G - V_lo ⟂ sig_floor_G)                                    # 28g
    # load
    @constraint(m, stat_V_L, T * S - sum(rho) + sig_cap_L - sig_floor_L ⟂ V_L)               # 28h
    @constraint(m, cs_vcap_L, V_hi - V_L ⟂ sig_cap_L)                                        # 28i
    @constraint(m, cs_vfloor_L, V_L - V_lo ⟂ sig_floor_L)                                    # 28j
    # market
    @constraint(m, clear, V_G - V_L ⟂ S)                                                     # 28k
    return m
end

function solve_market(m, d, label)
    optimize!(m)
    H, T, O = d.n_H, d.n_T, d.n_Omega
    lam, prob = d.sc_prices, d.pi
    st = termination_status(m)
    VG, VL, S = value(m[:V_G]), value(m[:V_L]), value(m[:S])
    q, rho = value.(m[:q]), value.(m[:rho])
    # seller's expected surplus with beta = 0: w^G = sum_w pi_w sum_t (S V - sum_h lambda q); w^L = -w^G
    wG = sum(prob[w] * sum(S * VG - sum(lam[h, t, w] * q[h, t, w] for h in 1:H) for t in 1:T) for w in 1:O)
    println("$label: status $st, $(num_variables(m)) variables, V_G $(round(VG, digits = 6)), ",
            "V_L $(round(VL, digits = 6)), S $(round(S, digits = 6)), w_G $(round(wG, digits = 4))")
    println("   rho / pi (price of the last hour used) = ", round.(rho ./ prob', digits = 4))
    return (V_G = VG, V_L = VL, S = S, rho = rho, q = q, w_G = wG)
end

# ---- run on the toy from two starts (only when this file is run as a script) ----
if abspath(PROGRAM_FILE) == @__FILE__
    d = toy_data()
    for V0 in (8.0, 22.0)
        solve_market(build_market(d; V0 = V0), d, "toy market, risk neutral, V0 = $V0")
    end
end
