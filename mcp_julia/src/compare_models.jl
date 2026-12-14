# compare_models.jl: the three models on the same data, side by side.
#   1. bilevel NBS (Nash bargaining solution; cooperative, axiomatic)       Gurobi (toy) or your main.py run (data)
#      2. NBS written as a KKT system (same point, PATH)                     check that PATH reproduces 1
#   3. competitive (price-taking) market equilibrium                       PATH: claim same V, different S
#   4. alternating-offers bargaining with breakdown probability p          PATH: claim same V, S -> NBS as p -> 0
#      (Rubinstein 1982; Binmore, Rubinstein and Wolinsky 1986)
#
# Run from the repo root:
#   julia --project=mcp_julia mcp_julia/src/compare_models.jl toy
#   julia --project=mcp_julia mcp_julia/src/compare_models.jl 100_sc_3_weeks_seed42 outputs/2026-12-14/19-38-49
# With a data set, the bilevel row is read from your main.py run (<run>/scalars.json, S_nbs = exact split strike),
# and the PATH models start from that V and S. The table is also written to <run>/julia_models.csv (data)
# or printed only (toy).
include(joinpath(@__DIR__, "bilevel.jl"))
include(joinpath(@__DIR__, "equilibria.jl"))
include(joinpath(@__DIR__, "dataset.jl"))

"number after \"key\": in a flat JSON file (scalars.json of the user's exporter)"
json_number(txt, key) = parse(Float64, match(Regex("\"$key\":\\s*([-+0-9.eE]+)"), txt).captures[1])

which = ARGS[1]
rows = Tuple[]   # (model, who decides V and S, V, S, w_G, w_L)

if which == "toy"
    d = toy_data()
    # bilevel with the joint objective: exact V*, then the split row gives the exact NBS strike
    m = build_bilevel(merge(d, (objective = "joint",)))
    set_silent(m)
    optimize!(m)
    V, z, wG, wL = value(m[:V]), value(m[:aux_sv]), value(m[:w_G]), value(m[:w_L])
    W = wG + wL
    S = (z + (d.tau_G * W - wG) / d.n_T) / V
    push!(rows, ("bilevel NBS (Gurobi)", "arbitrator: max Nash product", V, S, d.tau_G * W, (1 - d.tau_G) * W))
    out = nothing
else
    run = ARGS[2]
    d = load_dataset(which)
    txt = read(joinpath(run, "scalars.json"), String)
    V, S = json_number(txt, "V"), json_number(txt, "S_nbs")
    wG, wL = json_number(txt, "w_G"), json_number(txt, "w_L")
    W = wG + wL
    push!(rows, ("bilevel NBS (main.py)", "arbitrator: max Nash product", V, S, d.tau_G * W, (1 - d.tau_G) * W))
    out = joinpath(run, "julia_models.csv")
end
V0, S0 = rows[1][3], rows[1][4]
println("=== $which: start of the PATH models V0 $(round(V0, digits = 4)), S0 $(round(S0, digits = 4))")

r = nbs_kkt(d; V0, S0)
push!(rows, ("NBS as KKT (PATH)", "same as above", r.V, r.S, r.w_G, r.w_L))
S0_mk = market_strike(d, V0)               # closed-form market strike at V0 (see equilibria.jl)
println("market start: S0 = $(round(S0_mk, digits = 4)) (seller's risk-adjusted marginal cost at V0)")
r = market(d; V0, S0 = S0_mk)
push!(rows, ("market equilibrium", "price takers, S clears V", r.V, r.S, r.w_G, r.w_L))
SG, SL = S0, S0
for p in (0.5, 0.1, 0.01, 0.001)
    ro = offers(d; p, V0, S0G = SG, S0L = SL)
    push!(rows, ("offers p=$p, G proposes", "G proposes, L accepts", ro.G.V, ro.G.S, ro.G.w_G, ro.G.w_L))
    push!(rows, ("offers p=$p, L proposes", "L proposes, G accepts", ro.L.V, ro.L.S, ro.L.w_G, ro.L.w_L))
    global SG, SL = ro.G.S, ro.L.S
end

println()
@printf("%-26s %-30s %12s %11s %13s %13s %13s\n", "model", "who sets V and S", "V", "S", "w_G", "w_L", "W")
for (name, who, V, S, wG, wL) in rows
    @printf("%-26s %-30s %12.6f %11.6f %13.4f %13.4f %13.4f\n", name, who, V, S, wG, wL, wG + wL)
end
if out !== nothing
    open(out, "w") do io
        println(io, "model,who,V,S,w_G,w_L,W")
        for (name, who, V, S, wG, wL) in rows
            println(io, join(["\"$name\"", "\"$who\"", repr(V), repr(S), repr(wG), repr(wL), repr(wG + wL)], ","))
        end
    end
    println("written to $out")
end
