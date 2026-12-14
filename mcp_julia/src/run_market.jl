# run_market.jl: the market equilibrium (mean-CVaR, price-taking) on a processed scenario set, solved with PATH.
# Also solves the NBS as a KKT system on the same data, as the reference (same V, the split strike).
#
# Run from the repo root:
#   julia --project=mcp_julia mcp_julia/src/run_market.jl 100_sc_3_weeks_seed42 356.6 40.94 <outdir>
# arguments: data set, start V0, start S0 (use the bilevel solution: PATH from a cold start can be slow), output folder
# Parameters: config/simulations/default.yaml (dataset.jl defaults). Results: <outdir>/market_*.csv, nbs_kkt_*.csv
include(joinpath(@__DIR__, "equilibria.jl"))
include(joinpath(@__DIR__, "dataset.jl"))

name, V0, S0, outdir = ARGS[1], parse(Float64, ARGS[2]), parse(Float64, ARGS[3]), ARGS[4]
d = load_dataset(name)
@printf("=== %s: H %d T %d O %d  d_G %.4f  d_L %.4f  start V0 %.4f S0 %.4f\n", name, d.n_H, d.n_T, d.n_Omega, d.d_G, d.d_L, V0, S0)
time_limit = 4 * 3600                       # seconds per PATH solve
rk = nbs_kkt(d; V0, S0, time_limit)
save_result(outdir, "nbs_kkt", rk)
rm_ = market(d; V0, S0 = market_strike(d, V0), time_limit)   # closed-form start strike
save_result(outdir, "market", rm_)
println("written to $outdir")
