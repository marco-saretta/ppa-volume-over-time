# run_offers.jl: the alternating-offers equilibrium (Binmore, Rubinstein, Wolinsky 1986) on a processed scenario
# set, solved with PATH for a sequence of breakdown probabilities p. Each p warm-starts from the previous one.
#
# Run from the repo root:
#   julia --project=mcp_julia mcp_julia/src/run_offers.jl 100_sc_3_weeks_seed42 356.6 40.94 <outdir>
# arguments: data set, start V0, start S0 (use the bilevel solution), output folder
# Expected: V = the bilevel V for every p; S_G > S_NBS > S_L, both -> the bilevel S as p -> 0; kappa 1.
# Results: <outdir>/offers_G_p<p>_*.csv, offers_L_p<p>_*.csv and offers_table.csv
include(joinpath(@__DIR__, "equilibria.jl"))
include(joinpath(@__DIR__, "dataset.jl"))

name, V0, S0, outdir = ARGS[1], parse(Float64, ARGS[2]), parse(Float64, ARGS[3]), ARGS[4]
d = load_dataset(name)
@printf("=== %s: H %d T %d O %d  d_G %.4f  d_L %.4f  start V0 %.4f S0 %.4f\n", name, d.n_H, d.n_T, d.n_Omega, d.d_G, d.d_L, V0, S0)
time_limit = 4 * 3600                       # seconds per PATH solve
mkpath(outdir)
table = joinpath(outdir, "offers_table.csv")
open(io -> println(io, "p,status,secs,V_G,S_G,wG_G,wL_G,V_L,S_L,wG_L,wL_L,kappa_G,kappa_L"), table, "w")
VG0, SG, SL = V0, S0, S0
for p in (0.5, 0.2, 0.05, 0.01, 0.001)
    r = offers(d; p, V0 = VG0, S0G = SG, S0L = SL, time_limit)
    save_result(outdir, "offers_G_p$(p)", r.G)
    save_result(outdir, "offers_L_p$(p)", r.L)
    open(table, "a") do io
        println(io, join(string.([p, r.status, r.secs, r.G.V, r.G.S, r.G.w_G, r.G.w_L,
                                  r.L.V, r.L.S, r.L.w_G, r.L.w_L, r.kappa_G, r.kappa_L]), ","))
    end
    global VG0, SG, SL = r.G.V, r.G.S, r.L.S   # warm start the next p
    flush(stdout)
end
println("written to $outdir")
