# toy_offers.jl: the alternating-offers equilibrium (Binmore, Rubinstein, Wolinsky 1986) on the toy, PATH.
# Run from the repo root:  julia --project=mcp_julia mcp_julia/src/toy_offers.jl
# Targets: V 15 for every p; proposer's surplus W*/(2 - p); S_G and S_L close in on the NBS 30.2778 as p -> 0
# (p 0.5: 32.7778 / 27.7778); kappa = 1.
include(joinpath(@__DIR__, "equilibria.jl"))

d = toy_data()
println("=== toy alternating offers")
SG, SL = 30.0, 30.0
for p in (0.5, 0.2, 0.05, 0.01, 0.001)
    r = offers(d; p = p, V0 = 15.0, S0G = SG, S0L = SL)
    global SG, SL = r.G.S, r.L.S          # warm start the next p
end
println("=== toy NBS as KKT (the p -> 0 limit)")
nbs_kkt(d; V0 = 15.0, S0 = 30.0)
