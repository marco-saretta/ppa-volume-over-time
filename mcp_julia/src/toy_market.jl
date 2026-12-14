# toy_market.jl: the market (price-taking) equilibrium on the toy, solved with PATH.
#   1. risk neutral, eq:mk_mcp (28a-28k) of 03_4 (market_rn.jl): V is not pinned, S = E[price of the last hour]
#   2. mean-CVaR (beta 0.5, alpha 2/3), equilibria.jl: V pinned
# Run from the repo root:  julia --project=mcp_julia mcp_julia/src/toy_market.jl
# Targets (2026-11-19): CVaR market V 15, S 40, w_G 258.33, w_L -33.33 from both starts; NBS V 15, S 30.2778.
include(joinpath(@__DIR__, "market_rn.jl"))
include(joinpath(@__DIR__, "equilibria.jl"))

d = toy_data()
println("=== toy market, risk neutral (eq:mk_mcp)")
for V0 in (8.0, 22.0)
    solve_market(build_market(d; V0 = V0), d, "V0 = $V0")
end
println("=== toy market, mean-CVaR")
for V0 in (8.0, 22.0)
    market(d; V0 = V0, S0 = 30.0)
end
println("=== toy NBS as KKT (reference)")
nbs_kkt(d; V0 = 8.0, S0 = 30.0)
